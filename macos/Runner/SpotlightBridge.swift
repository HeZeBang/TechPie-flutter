import Cocoa
import CoreSpotlight
import FlutterMacOS
import UniformTypeIdentifiers

/// Mirrors TechPie's desktop command palette into macOS Spotlight via
/// CoreSpotlight and routes Spotlight item activations back to Flutter.
final class SpotlightBridge {
  static let channelName = "techpie/spotlight"
  static let domainIdentifier = "club.geekpie.techpie.commands"
  static let deadlinesDomainIdentifier = "club.geekpie.techpie.deadlines"
  static let commandActivityType = "club.geekpie.techpie.command"
  private static let indexedIdsDefaultsKey = "techpie.spotlight.indexed_command_ids"
  private static let indexedDeadlineIdsDefaultsKey = "techpie.spotlight.indexed_deadline_ids"

  private var channel: FlutterMethodChannel?
  private var pendingCommandId: String?
  private var currentActivity: NSUserActivity?
  private var pendingIndexOps: [(@escaping () -> Void) -> Void] = []
  private var isRunningIndexOp = false

  private func enqueueIndexOp(_ op: @escaping (@escaping () -> Void) -> Void) {
    DispatchQueue.main.async {
      self.pendingIndexOps.append(op)
      if !self.isRunningIndexOp {
        self.runNextIndexOp()
      }
    }
  }

  private func runNextIndexOp() {
    dispatchPrecondition(condition: .onQueue(.main))
    guard !pendingIndexOps.isEmpty else {
      isRunningIndexOp = false
      return
    }
    isRunningIndexOp = true
    let nextOp = pendingIndexOps.removeFirst()
    nextOp { [weak self] in
      DispatchQueue.main.async {
        self?.runNextIndexOp()
      }
    }
  }

  func configure(messenger: FlutterBinaryMessenger) {
    guard channel == nil else { return }
    let methodChannel = FlutterMethodChannel(
      name: Self.channelName,
      binaryMessenger: messenger
    )
    methodChannel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(nil)
        return
      }
      switch call.method {
      case "syncItems":
        guard let rawItems = call.arguments as? [[String: Any]] else {
          result(
            FlutterError(
              code: "INVALID_ARGS",
              message: "Expected a list of Spotlight command maps.",
              details: nil
            )
          )
          return
        }
        self.syncItems(
          rawItems,
          domain: Self.domainIdentifier,
          defaultsKey: Self.indexedIdsDefaultsKey,
          result: result
        )
      case "syncDeadlines":
        guard let rawItems = call.arguments as? [[String: Any]] else {
          result(
            FlutterError(
              code: "INVALID_ARGS",
              message: "Expected a list of Spotlight deadline maps.",
              details: nil
            )
          )
          return
        }
        self.syncItems(
          rawItems,
          domain: Self.deadlinesDomainIdentifier,
          defaultsKey: Self.indexedDeadlineIdsDefaultsKey,
          result: result
        )
      case "donateUsage":
        guard let rawItem = call.arguments as? [String: Any] else {
          result(
            FlutterError(
              code: "INVALID_ARGS",
              message: "Expected a Spotlight command map.",
              details: nil
            )
          )
          return
        }
        self.donateUsage(rawItem, result: result)
      case "clearItems":
        self.clearDomain(
          Self.domainIdentifier,
          defaultsKey: Self.indexedIdsDefaultsKey,
          result: result
        )
      case "clearDeadlines":
        self.clearDomain(
          Self.deadlinesDomainIdentifier,
          defaultsKey: Self.indexedDeadlineIdsDefaultsKey,
          result: result
        )
      case "consumePendingCommand":
        result(self.pendingCommandId)
      case "acknowledgePendingCommand":
        self.pendingCommandId = nil
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    channel = methodChannel
  }

  /// Handles Spotlight activation via `NSUserActivity`. Returns `true` when
  /// the activity is a TechPie Spotlight command item.
  func handleUserActivity(_ userActivity: NSUserActivity) -> Bool {
    guard
      userActivity.activityType == CSSearchableItemActionType
        || userActivity.activityType == Self.commandActivityType
    else {
      return false
    }
    guard
      let rawId = userActivity.userInfo?[CSSearchableItemActivityIdentifier] as? String
    else {
      return false
    }
    let commandId = rawId.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !commandId.isEmpty else { return false }
    pendingCommandId = commandId
    channel?.invokeMethod("openCommand", arguments: commandId)
    return true
  }

  private func buildSearchableItem(
    from map: [String: Any],
    domain: String = SpotlightBridge.domainIdentifier,
    lastUsedDate: Date? = nil
  ) -> (item: CSSearchableItem, title: String, id: String)? {
    guard
      let id = (map["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
      !id.isEmpty,
      let title = (map["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
      !title.isEmpty
    else {
      return nil
    }
    let subtitle = (map["subtitle"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let group = (map["group"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let rawAliases = map["aliases"] as? [String] ?? []
    let rawKeywords = map["keywords"] as? [String] ?? []
    let rankingHint = (map["rankingHint"] as? NSNumber)?.intValue ?? 50
    let dueAtSeconds = (map["dueAt"] as? NSNumber)?.doubleValue
    let expiresAtSeconds = (map["expiresAt"] as? NSNumber)?.doubleValue

    let attributes = CSSearchableItemAttributeSet(contentType: .text)
    attributes.identifier = id
    attributes.title = title
    attributes.displayName = title
    attributes.containerDisplayName = "TechPie"
    attributes.creator = "TechPie"
    attributes.rankingHint = NSNumber(value: max(0, min(100, rankingHint)))
    if let dueAtSeconds, dueAtSeconds.isFinite {
      attributes.dueDate = Date(timeIntervalSince1970: dueAtSeconds)
    }
    if let lastUsedDate {
      attributes.lastUsedDate = lastUsedDate
      attributes.contentModificationDate = lastUsedDate
    }

    if !group.isEmpty && !subtitle.isEmpty {
      attributes.contentDescription = "\(group) · \(subtitle)"
    } else if !subtitle.isEmpty {
      attributes.contentDescription = subtitle
    } else if !group.isEmpty {
      attributes.contentDescription = group
    }

    // Keep alternateNames tight (title + explicit short aliases) so Spotlight
    // ranks exact alias hits cleanly without diluting term weight.
    let alternateNames = deduplicated([title] + rawAliases)
    attributes.alternateNames = alternateNames

    let keywords = deduplicated([title, group, "TechPie"] + rawAliases + rawKeywords)
    attributes.keywords = keywords
    attributes.textContent = deduplicated([title, group, subtitle] + rawAliases + rawKeywords)
      .joined(separator: " ")

    let item = CSSearchableItem(
      uniqueIdentifier: id,
      domainIdentifier: domain,
      attributeSet: attributes
    )
    if let expiresAtSeconds, expiresAtSeconds.isFinite {
      item.expirationDate = Date(timeIntervalSince1970: expiresAtSeconds)
    } else {
      item.expirationDate = .distantFuture
    }
    return (item, title, id)
  }

  private func deduplicated(_ values: [String]) -> [String] {
    var seen = Set<String>()
    var out: [String] = []
    for candidate in values {
      let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { continue }
      let lowered = trimmed.lowercased()
      if seen.insert(lowered).inserted {
        out.append(trimmed)
      }
    }
    return out
  }

  private func syncItems(
    _ rawItems: [[String: Any]],
    domain: String,
    defaultsKey: String,
    result: @escaping FlutterResult
  ) {
    enqueueIndexOp { done in
      guard CSSearchableIndex.isIndexingAvailable() else {
        result(false)
        done()
        return
      }
      let built = rawItems.compactMap { self.buildSearchableItem(from: $0, domain: domain) }
      let searchableItems = built.map(\.item)
      let currentIds = Set(built.map(\.id))
      let index = CSSearchableIndex.default()

      guard !searchableItems.isEmpty else {
        index.deleteSearchableItems(withDomainIdentifiers: [domain]) { deleteError in
          DispatchQueue.main.async {
            if let deleteError {
              NSLog(
                "[TechPie Spotlight] deleteSearchableItems(domain: %@) error: %@",
                domain,
                deleteError.localizedDescription
              )
              result(false)
            } else {
              UserDefaults.standard.removeObject(forKey: defaultsKey)
              result(true)
            }
            done()
          }
        }
        return
      }

      let previousIds = Set(
        UserDefaults.standard.stringArray(forKey: defaultsKey) ?? []
      )
      let removedIds = Array(previousIds.subtracting(currentIds))
      let retainedIds = previousIds.subtracting(Set(removedIds))

      let finishUpsert: () -> Void = {
        // Upsert directly without wiping the domain so Spotlight preserves
        // learned engagement/selection history for existing items.
        index.indexSearchableItems(searchableItems) { indexError in
          DispatchQueue.main.async {
            if let indexError {
              NSLog("[TechPie Spotlight] indexSearchableItems error: %@", indexError.localizedDescription)
              // Record retained + attempted IDs so a subsequent shrink still
              // cleans up any partially indexed entries, while returning false
              // so Dart retries this payload.
              UserDefaults.standard.set(Array(retainedIds.union(currentIds)), forKey: defaultsKey)
              result(false)
            } else {
              UserDefaults.standard.set(Array(currentIds), forKey: defaultsKey)
              result(true)
            }
            done()
          }
        }
      }

      if removedIds.isEmpty {
        finishUpsert()
      } else {
        index.deleteSearchableItems(withIdentifiers: removedIds) { deleteError in
          DispatchQueue.main.async {
            if let deleteError {
              NSLog(
                "[TechPie Spotlight] deleteSearchableItems(removed) error: %@",
                deleteError.localizedDescription
              )
              result(false)
              done()
              return
            }
            UserDefaults.standard.set(Array(retainedIds), forKey: defaultsKey)
            finishUpsert()
          }
        }
      }
    }
  }

  private func donateUsage(_ rawItem: [String: Any], result: @escaping FlutterResult) {
    enqueueIndexOp { done in
      let now = Date()
      guard let built = self.buildSearchableItem(from: rawItem, lastUsedDate: now) else {
        result(false)
        done()
        return
      }

      // Donate an NSUserActivity linked to the CoreSpotlight item so Spotlight
      // learns command recency and frequency.
      let activity = NSUserActivity(activityType: Self.commandActivityType)
      activity.title = built.title
      activity.isEligibleForSearch = true
      activity.userInfo = [CSSearchableItemActivityIdentifier: built.id]
      if let attrs = built.item.attributeSet.copy() as? CSSearchableItemAttributeSet {
        attrs.relatedUniqueIdentifier = built.id
        activity.contentAttributeSet = attrs
      }
      self.currentActivity = activity
      activity.becomeCurrent()

      guard CSSearchableIndex.isIndexingAvailable() else {
        result(false)
        done()
        return
      }
      CSSearchableIndex.default().indexSearchableItems([built.item]) { error in
        DispatchQueue.main.async {
          if let error {
            NSLog("[TechPie Spotlight] donateUsage index error: %@", error.localizedDescription)
            result(false)
          } else {
            var trackedIds = Set(
              UserDefaults.standard.stringArray(forKey: Self.indexedIdsDefaultsKey) ?? []
            )
            trackedIds.insert(built.id)
            UserDefaults.standard.set(Array(trackedIds), forKey: Self.indexedIdsDefaultsKey)
            result(true)
          }
          done()
        }
      }
    }
  }

  private func clearDomain(
    _ domain: String,
    defaultsKey: String,
    result: @escaping FlutterResult
  ) {
    enqueueIndexOp { done in
      guard CSSearchableIndex.isIndexingAvailable() else {
        result(false)
        done()
        return
      }
      CSSearchableIndex.default().deleteSearchableItems(
        withDomainIdentifiers: [domain]
      ) { error in
        DispatchQueue.main.async {
          if let error {
            NSLog("[TechPie Spotlight] clearDomain(%@) error: %@", domain, error.localizedDescription)
            result(false)
          } else {
            UserDefaults.standard.removeObject(forKey: defaultsKey)
            result(true)
          }
          done()
        }
      }
    }
  }
}
