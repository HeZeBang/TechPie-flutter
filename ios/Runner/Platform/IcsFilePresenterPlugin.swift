import CoreLocation
import EventKit
import Flutter
import UIKit

final class IcsFilePresenterPlugin: NSObject, FlutterPlugin {
  private static let channelName = "techpie/calendar_importer"
  private let eventStore = EKEventStore()

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: channelName,
      binaryMessenger: registrar.messenger()
    )
    let instance = IcsFilePresenterPlugin()
    registrar.addMethodCallDelegate(instance, channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "importCalendarEvents":
      guard
        let arguments = call.arguments as? [String: Any],
        let rawEvents = arguments["events"] as? [[String: Any]],
        let calendarName = arguments["calendarName"] as? String,
        !calendarName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      else {
        result(
          FlutterError(
            code: "bad_args",
            message: "Missing events or calendarName for calendar import.",
            details: nil
          )
        )
        return
      }

      requestCalendarAccess { [weak self] accessResult in
        DispatchQueue.main.async {
          switch accessResult {
          case .success:
            guard let self else {
              result(
                FlutterError(
                  code: "plugin_deallocated",
                  message: "Calendar importer was released before completion.",
                  details: nil
                )
              )
              return
            }

            do {
              let calendar = try self.resolveCalendar(named: calendarName)
              let importedCount = try self.importEvents(rawEvents, into: calendar)
              result(importedCount)
            } catch {
              result(
                FlutterError(
                  code: "import_failed",
                  message: error.localizedDescription,
                  details: nil
                )
              )
            }
          case .failure(let error):
            result(
              FlutterError(
                code: "calendar_access_denied",
                message: error.localizedDescription,
                details: nil
              )
            )
          }
        }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func requestCalendarAccess(
    completion: @escaping (Result<Void, Error>) -> Void
  ) {
    if #available(iOS 17.0, *) {
      eventStore.requestFullAccessToEvents { granted, error in
        if let error {
          completion(.failure(error))
          return
        }
        if granted {
          completion(.success(()))
        } else {
          completion(
            .failure(
              NSError(
                domain: "TechPieCalendarImporter",
                code: 1,
                userInfo: [
                  NSLocalizedDescriptionKey: "未获得日历访问权限。"
                ]
              )
            )
          )
        }
      }
      return
    }

    eventStore.requestAccess(to: .event) { granted, error in
      if let error {
        completion(.failure(error))
        return
      }
      if granted {
        completion(.success(()))
      } else {
        completion(
          .failure(
            NSError(
              domain: "TechPieCalendarImporter",
              code: 1,
              userInfo: [
                NSLocalizedDescriptionKey: "未获得日历访问权限。"
              ]
            )
          )
        )
      }
    }
  }

  private func resolveCalendar(named calendarName: String) throws -> EKCalendar {
    if let existing = eventStore.calendars(for: .event).first(where: {
      $0.title == calendarName && $0.allowsContentModifications
    }) {
      return existing
    }

    let calendar = EKCalendar(for: .event, eventStore: eventStore)
    calendar.title = calendarName

    if let source = preferredSource() {
      calendar.source = source
    } else {
      throw NSError(
        domain: "TechPieCalendarImporter",
        code: 2,
        userInfo: [
          NSLocalizedDescriptionKey: "无法创建目标日历，请先在系统日历中添加可写账号。"
        ]
      )
    }

    try eventStore.saveCalendar(calendar, commit: true)
    return calendar
  }

  private func preferredSource() -> EKSource? {
    if let defaultSource = eventStore.defaultCalendarForNewEvents?.source {
      return defaultSource
    }

    let sources = eventStore.sources
    return sources.first(where: { $0.sourceType == .calDAV }) ??
      sources.first(where: { $0.sourceType == .local }) ??
      sources.first
  }

  private struct CalendarEventDetails: Hashable {
    let title: String
    let start: Date
    let end: Date
    let location: String
    let notes: String

    init(title: String, start: Date, end: Date, location: String, notes: String) {
      self.title = title
      self.start = start
      self.end = end
      self.location = location
      self.notes = notes
    }

    init(event: EKEvent) {
      self.init(
        title: event.title ?? "", start: event.startDate, end: event.endDate,
        location: event.location ?? "", notes: event.notes ?? ""
      )
    }
  }

  private struct CalendarImportEvent {
    let url: URL
    let fields: CalendarEventDetails
    let structuredLocation: EKStructuredLocation?

    init?(_ raw: [String: Any]) {
      guard
        let uid = raw["id"] as? String, uid.hasSuffix("@techpie"),
        let title = raw["title"] as? String, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        let startMillis = raw["startMillis"] as? NSNumber,
        let endMillis = raw["endMillis"] as? NSNumber,
        endMillis.doubleValue > startMillis.doubleValue
      else { return nil }

      var link = URLComponents()
      link.scheme = "techpie"
      link.host = "schedule"
      link.queryItems = [URLQueryItem(name: "event", value: uid)]
      guard let url = link.url else { return nil }
      self.url = url
      fields = CalendarEventDetails(
        title: title,
        start: Date(timeIntervalSince1970: startMillis.doubleValue / 1000),
        end: Date(timeIntervalSince1970: endMillis.doubleValue / 1000),
        location: raw["location"] as? String ?? "",
        notes: raw["notes"] as? String ?? ""
      )
      if
        let locationTitle = raw["structuredLocationTitle"] as? String,
        let latitude = raw["structuredLocationLatitude"] as? NSNumber,
        let longitude = raw["structuredLocationLongitude"] as? NSNumber
      {
        let location = EKStructuredLocation(title: locationTitle)
        location.geoLocation = CLLocation(latitude: latitude.doubleValue, longitude: longitude.doubleValue)
        structuredLocation = location
      } else {
        structuredLocation = nil
      }
    }
  }

  private func importEvents(
    _ rawEvents: [[String: Any]],
    into calendar: EKCalendar
  ) throws -> Int {
    let incoming = rawEvents.compactMap(CalendarImportEvent.init)
    guard !incoming.isEmpty else { return 0 }

    let urls = Set(incoming.map(\.url))
    let days = Set(incoming.map { Calendar.current.startOfDay(for: $0.fields.start) })
    var existing = [URL: EKEvent]()
    var legacy = [CalendarEventDetails: Int]()
    for day in days {
      guard let end = Calendar.current.date(byAdding: .day, value: 1, to: day) else { continue }
      let predicate = eventStore.predicateForEvents(withStart: day, end: end, calendars: [calendar])
      for event in eventStore.events(matching: predicate) where event.startDate >= day && event.startDate < end {
        if let url = event.url, urls.contains(url) {
          existing[url] = event
        } else if !event.isAllDay && !event.hasRecurrenceRules {
          legacy[CalendarEventDetails(event: event), default: 0] += 1
        }
      }
    }

    // Event identifiers locate events moved to another date outside the query above.
    // Check the calendar and URL since EventKit identifiers can change when syncing.
    let indexKey = "techpie.calendar_events." + calendar.calendarIdentifier
    var indexedIds = UserDefaults.standard.dictionary(forKey: indexKey) as? [String: String] ?? [:]
    var handled = Set<URL>()
    var changed = [EKEvent]()
    for item in incoming where handled.insert(item.url).inserted {
      let marker = item.url.absoluteString
      let indexed = indexedIds[marker].flatMap { eventStore.event(withIdentifier: $0) }
      let saved = existing[item.url] ?? indexed.flatMap {
        $0.calendar.calendarIdentifier == calendar.calendarIdentifier && $0.url == item.url ? $0 : nil
      }
      let fields = item.fields
      if let saved, CalendarEventDetails(event: saved) == fields {
        indexedIds[marker] = saved.eventIdentifier
        continue
      }
      if saved == nil, let count = legacy[fields], count > 0 {
        // Older imports have no stable ID. Count exact matches without editing them.
        legacy[fields] = count - 1
        continue
      }

      let event = saved ?? EKEvent(eventStore: eventStore)
      event.calendar = calendar
      event.url = item.url
      event.title = fields.title
      event.startDate = fields.start
      event.endDate = fields.end
      event.timeZone = TimeZone(identifier: "Asia/Shanghai")
      event.location = fields.location
      event.notes = fields.notes
      event.structuredLocation = item.structuredLocation
      try eventStore.save(event, span: .thisEvent, commit: false)
      changed.append(event)
    }
    if !changed.isEmpty {
      try eventStore.commit()
      for event in changed {
        if let marker = event.url?.absoluteString {
          indexedIds[marker] = event.eventIdentifier
        }
      }
    }
    UserDefaults.standard.set(indexedIds, forKey: indexKey)
    return handled.count
  }
}
