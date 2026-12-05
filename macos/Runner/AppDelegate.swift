import Cocoa
import DeadlineWidgetSupport
import FlutterMacOS
import UserNotifications
import WidgetKit

final class LocalReminderNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
  static let shared = LocalReminderNotificationDelegate()

  static func installIfUnset() {
    let center = UNUserNotificationCenter.current()
    if center.delegate == nil {
      center.delegate = shared
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    let id = notification.request.identifier
    guard id.hasPrefix("techpie.class_reminder.") || id.hasPrefix("techpie.library_reminder.") else {
      completionHandler([])
      return
    }
    if #available(macOS 11.0, *) {
      completionHandler([.banner, .sound, .list])
    } else {
      completionHandler([.alert, .sound])
    }
  }
}

final class ClassReminderBridge {
  private let prefix: String
  private let channelName: String
  private let maxItems: Int
  private var channel: FlutterMethodChannel?

  init(
    channelName: String = "techpie/class_reminders",
    prefix: String = "techpie.class_reminder.",
    maxItems: Int = 48
  ) {
    self.channelName = channelName
    self.prefix = prefix
    self.maxItems = maxItems
  }

  func configure(messenger: FlutterBinaryMessenger) {
    LocalReminderNotificationDelegate.installIfUnset()
    let ch = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    ch.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
    channel = ch
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let center = UNUserNotificationCenter.current()
    switch call.method {
    case "requestPermission":
      center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
        DispatchQueue.main.async { result(granted) }
      }
    case "permissionGranted":
      center.getNotificationSettings { settings in
        let status = settings.authorizationStatus
        DispatchQueue.main.async { result(status == .authorized || status == .provisional) }
      }
    case "openNotificationSettings":
      DispatchQueue.main.async {
        let pane: String
        if #available(macOS 13.0, *) {
          pane = "com.apple.Notifications-Settings.extension"
        } else {
          pane = "com.apple.preference.notifications"
        }
        guard let url = URL(string: "x-apple.systempreferences:\(pane)") else {
          result(false)
          return
        }
        result(NSWorkspace.shared.open(url))
      }
    case "cancelAll":
      clearAll(center: center) {
        DispatchQueue.main.async { result(true) }
      }
    case "cancel":
      guard let id = (call.arguments as? [String: Any])?["id"] as? String, !id.isEmpty else {
        result(false)
        return
      }
      clearAll(center: center, matchingId: id) {
        DispatchQueue.main.async { result(true) }
      }
    case "preview":
      let details = (call.arguments as? [String: Any]) ?? [:]
      center.getNotificationSettings { settings in
        let allowed = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
        guard allowed else {
          DispatchQueue.main.async { result(false) }
          return
        }
        let content = UNMutableNotificationContent()
        content.title = (details["title"] as? String) ?? ""
        content.body = (details["body"] as? String) ?? ""
        content.sound = .default
        let request = UNNotificationRequest(
          identifier: self.prefix + "test", content: content,
          trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        )
        center.add(request) { error in
          DispatchQueue.main.async { result(error == nil) }
        }
      }
    case "schedule":
      let raw = (call.arguments as? [String: Any])?["items"] as? [[String: Any]] ?? []
      clearAll(center: center) {
        let now = Date()
        let group = DispatchGroup()
        for item in raw.prefix(self.maxItems) {
          guard let id = item["id"] as? String, !id.isEmpty,
            let fireAtMs = item["fireAt"] as? NSNumber,
            let title = item["title"] as? String, !title.isEmpty
          else { continue }
          let fireDate = Date(timeIntervalSince1970: fireAtMs.doubleValue / 1000.0)
          guard fireDate > now else { continue }
          let content = UNMutableNotificationContent()
          content.title = String(title.prefix(120))
          content.body = String(((item["body"] as? String) ?? "").prefix(300))
          content.sound = .default
          let calendar = Calendar.current
          let comps = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second, .timeZone],
            from: fireDate
          )
          let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
          let request = UNNotificationRequest(
            identifier: self.prefix + id,
            content: content,
            trigger: trigger
          )
          group.enter()
          center.add(request) { _ in
            group.leave()
          }
        }
        group.notify(queue: .main) { result(true) }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func clearAll(
    center: UNUserNotificationCenter,
    matchingId: String? = nil,
    completion: @escaping () -> Void
  ) {
    func matches(_ identifier: String) -> Bool {
      guard let matchingId else { return identifier.hasPrefix(prefix) }
      let base = prefix + matchingId
      return identifier == base || identifier.hasPrefix(base + ":")
    }
    center.getPendingNotificationRequests { pending in
      let pendingIds = pending.map(\.identifier).filter(matches)
      if !pendingIds.isEmpty {
        center.removePendingNotificationRequests(withIdentifiers: pendingIds)
      }
      center.getDeliveredNotifications { delivered in
        let deliveredIds = delivered.map { $0.request.identifier }.filter(matches)
        if !deliveredIds.isEmpty {
          center.removeDeliveredNotifications(withIdentifiers: deliveredIds)
        }
        completion()
      }
    }
  }
}

@main
class AppDelegate: FlutterAppDelegate {
  let deadlineWidgetBridge = DeadlineWidgetBridge()
  let homeWidgetsBridge = HomeWidgetsBridge()
  let spotlightBridge = SpotlightBridge()
  let classReminderBridge = ClassReminderBridge()
  let libraryReminderBridge = ClassReminderBridge(
    channelName: "techpie/library_reminders",
    prefix: "techpie.library_reminder.",
    maxItems: 16
  )
  private var ecardDeepLinkChannel: FlutterMethodChannel?
  private var pendingEcardRoute: String?

  func configureEcardDeepLink(messenger: FlutterBinaryMessenger) {
    guard ecardDeepLinkChannel == nil else { return }
    let channel = FlutterMethodChannel(
      name: "techpie/ecard_deep_link",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(nil)
        return
      }
      switch call.method {
      case "consumePendingRoute":
        result(self.pendingEcardRoute)
      case "acknowledgePendingRoute":
        self.pendingEcardRoute = nil
        result(nil)
      case "widgetAvailability":
        if #available(macOS 11.0, *) {
          WidgetCenter.shared.reloadTimelines(ofKind: "EcardPayWidget")
          result("manual")
        } else {
          result("unsupported")
        }
      case "requestPinWidget":
        result(false)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    ecardDeepLinkChannel = channel
  }

  override func application(_ application: NSApplication, open urls: [URL]) {
    var handled = false
    for url in urls {
      if deadlineWidgetBridge.capture(url)
        || homeWidgetsBridge.capture(url)
        || captureEcardPayURL(url, notifyFlutter: true)
      {
        handled = true
      }
    }
    if handled {
      if #available(macOS 14.0, *) {
        application.activate()
      } else {
        application.activate(ignoringOtherApps: true)
      }
      mainFlutterWindow?.makeKeyAndOrderFront(nil)
    } else {
      super.application(application, open: urls)
    }
  }

  private func captureEcardPayURL(_ url: URL, notifyFlutter: Bool) -> Bool {
    let scheme = TechPieWidgetURL.scheme()
    guard url.scheme?.lowercased() == scheme.lowercased(),
      url.host?.lowercased() == "ecard",
      url.path.lowercased() == "/pay"
    else { return false }
    pendingEcardRoute = "pay"
    if notifyFlutter {
      ecardDeepLinkChannel?.invokeMethod("openPayCode", arguments: nil)
    }
    return true
  }

  override func application(
    _ application: NSApplication,
    continue userActivity: NSUserActivity,
    restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void
  ) -> Bool {
    if spotlightBridge.handleUserActivity(userActivity) {
      if #available(macOS 14.0, *) {
        application.activate()
      } else {
        application.activate(ignoringOtherApps: true)
      }
      mainFlutterWindow?.makeKeyAndOrderFront(nil)
      return true
    }
    return super.application(
      application,
      continue: userActivity,
      restorationHandler: restorationHandler
    )
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return false
  }

  override func applicationShouldHandleReopen(
    _ sender: NSApplication, hasVisibleWindows flag: Bool
  ) -> Bool {
    if !flag {
      mainFlutterWindow?.makeKeyAndOrderFront(nil)
    }
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
