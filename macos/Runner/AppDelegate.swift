import Cocoa
import DeadlineWidgetSupport
import FlutterMacOS
import UserNotifications
import WidgetKit

final class ClassReminderBridge {
  private static let prefix = "techpie.class_reminder."
  private var channel: FlutterMethodChannel?

  func configure(messenger: FlutterBinaryMessenger) {
    let ch = FlutterMethodChannel(name: "techpie/class_reminders", binaryMessenger: messenger)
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
    case "cancelAll":
      clearAll(center: center) {
        DispatchQueue.main.async { result(true) }
      }
    case "schedule":
      let raw = (call.arguments as? [String: Any])?["items"] as? [[String: Any]] ?? []
      clearAll(center: center) {
        let now = Date()
        for item in raw.prefix(48) {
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
          let comps = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute, .second],
            from: fireDate
          )
          let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
          let request = UNNotificationRequest(
            identifier: Self.prefix + id,
            content: content,
            trigger: trigger
          )
          center.add(request, withCompletionHandler: nil)
        }
        DispatchQueue.main.async { result(true) }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func clearAll(center: UNUserNotificationCenter, completion: @escaping () -> Void) {
    center.getPendingNotificationRequests { pending in
      let pendingIds = pending.map(\.identifier).filter { $0.hasPrefix(Self.prefix) }
      if !pendingIds.isEmpty {
        center.removePendingNotificationRequests(withIdentifiers: pendingIds)
      }
      center.getDeliveredNotifications { delivered in
        let deliveredIds = delivered.map { $0.request.identifier }.filter { $0.hasPrefix(Self.prefix) }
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
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
