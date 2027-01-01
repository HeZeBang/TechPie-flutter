import AVFoundation
import AppIntents
import Flutter
import MediaPlayer
import UIKit
import UserNotifications
import WidgetKit

/// Native material behind the chapter rail on iOS versions before Liquid Glass.
private final class ElrcTimelineBlurFactory: NSObject, FlutterPlatformViewFactory {
  func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?)
    -> FlutterPlatformView
  {
    let material = ElrcTimelineBlur(effect: UIBlurEffect(style: .systemThinMaterialDark))
    material.frame = frame
    material.clipsToBounds = true
    material.isUserInteractionEnabled = false
    return material
  }
}

private final class ElrcTimelineBlur: UIVisualEffectView, FlutterPlatformView {
  override func layoutSubviews() {
    super.layoutSubviews()
    layer.cornerRadius = bounds.height / 2
  }

  func view() -> UIView { self }
}

/// A geometry request selects an initial viewing direction. Keep both
/// landscape orientations available and re-evaluate only on a physical turn.
private final class ElrcPlayerRotation: NSObject {
  private weak var host: FlutterViewController?
  private var previous: UIDeviceOrientation?
  private var observing = false
  private var pending: DispatchWorkItem?

  func request(_ target: String, host: FlutterViewController) {
    stop()
    self.host = host
    let device = UIDevice.current
    device.beginGeneratingDeviceOrientationNotifications()
    observing = true
    previous = physicalOrientation
    NotificationCenter.default.addObserver(
      self, selector: #selector(deviceTurned(_:)),
      name: UIDevice.orientationDidChangeNotification, object: device
    )
    if target == "portrait" {
      rotate(to: .portrait)
    } else {
      switch previous {
      case .landscapeRight: rotate(to: .landscapeLeft)
      case .landscapeLeft: rotate(to: .landscapeRight)
      default: rotate(to: .landscape)
      }
    }
  }

  private var physicalOrientation: UIDeviceOrientation? {
    let value = UIDevice.current.orientation
    switch value {
    case .portrait, .landscapeLeft, .landscapeRight: return value
    default: return nil
    }
  }

  @objc private func deviceTurned(_ notification: Notification) {
    guard let current = physicalOrientation, current != previous else { return }
    let initial = previous == nil
    previous = current
    // The first reading after face-up/unknown is a baseline, not a turn.
    guard !initial else { return }
    pending?.cancel()
    let work = DispatchWorkItem { [weak self] in
      guard let self, self.observing, self.physicalOrientation == current,
        self.host?.presentedViewController == nil,
        UIApplication.shared.applicationState == .active
      else { return }
      switch current {
      case .portrait: self.rotate(to: .portrait)
      case .landscapeLeft: self.rotate(to: .landscapeRight)
      case .landscapeRight: self.rotate(to: .landscapeLeft)
      default: break
      }
    }
    pending = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
  }

  private func rotate(to mask: UIInterfaceOrientationMask) {
    guard let host, let scene = host.viewIfLoaded?.window?.windowScene else { return }
    if #available(iOS 16.0, *) {
      host.setNeedsUpdateOfSupportedInterfaceOrientations()
      scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in
        // The system can decline a request during a scene transition.
        // The actual viewport remains the source of truth for Flutter.
      }
    } else {
      UIViewController.attemptRotationToDeviceOrientation()
    }
  }

  func stop() {
    pending?.cancel()
    pending = nil
    guard observing else { return }
    observing = false
    NotificationCenter.default.removeObserver(
      self, name: UIDevice.orientationDidChangeNotification, object: nil
    )
    UIDevice.current.endGeneratingDeviceOrientationNotifications()
    previous = nil
    host = nil
  }

  deinit { stop() }
}

/// The Flutter HUD mirrors the standard media slider during a vertical pan.
/// Attach it only while adjusting so hardware volume keys keep their system HUD,
/// and wait briefly on cold mount so MPVolumeSlider finishes its async XPC bind.
private final class ElrcMediaVolume {
  private var view: MPVolumeView?
  private var ready = false
  private var pendingTarget: Double?
  private var pendingResults: [(Double?) -> Void] = []
  private var settleWork: DispatchWorkItem?
  private var removal: DispatchWorkItem?

  func currentVolume() -> Double {
    if ready, let view, let slider = findSlider(in: view), slider.isEnabled {
      return Double(slider.value)
    }
    return Double(AVAudioSession.sharedInstance().outputVolume)
  }

  func adjust(_ volume: Double, in host: UIView, completion: @escaping (Double?) -> Void) {
    guard volume.isFinite, host.window != nil else {
      completion(nil)
      return
    }
    let clamped = max(0.0, min(1.0, volume))
    let control: MPVolumeView
    if let view, view.superview === host {
      control = view
    } else {
      detach()
      control = MPVolumeView(frame: CGRect(x: -1000, y: -1000, width: 200, height: 44))
      control.alpha = 0.01
      control.isUserInteractionEnabled = false
      control.accessibilityElementsHidden = true
      host.addSubview(control)
      control.layoutIfNeeded()
      view = control
      ready = false
    }
    scheduleRemoval()
    if ready {
      guard let slider = findSlider(in: control), slider.isEnabled else {
        completion(nil)
        return
      }
      slider.setValue(Float(clamped), animated: false)
      slider.sendActions(for: .valueChanged)
      completion(clamped)
      return
    }
    pendingTarget = clamped
    pendingResults.append(completion)
    if settleWork == nil {
      scheduleSettle(attempt: 0, delay: 0.04)
    }
  }

  private func scheduleSettle(attempt: Int, delay: TimeInterval) {
    settleWork?.cancel()
    let work = DispatchWorkItem { [weak self] in
      guard let self else { return }
      self.settleWork = nil
      guard let control = self.view, control.window != nil else {
        self.flushPending(with: nil)
        return
      }
      if let slider = self.findSlider(in: control), slider.isEnabled {
        self.ready = true
        let target = self.pendingTarget
        self.pendingTarget = nil
        if let target {
          slider.setValue(Float(target), animated: false)
          slider.sendActions(for: .valueChanged)
        }
        self.flushPending(with: target)
      } else if attempt < 2 {
        self.scheduleSettle(attempt: attempt + 1, delay: 0.03)
      } else {
        self.pendingTarget = nil
        self.flushPending(with: nil)
      }
    }
    settleWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
  }

  private func scheduleRemoval() {
    removal?.cancel()
    let cleanup = DispatchWorkItem { [weak self] in self?.detach() }
    removal = cleanup
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: cleanup)
  }

  private func findSlider(in root: UIView) -> UISlider? {
    for subview in root.subviews {
      if let slider = subview as? UISlider { return slider }
      if let nested = findSlider(in: subview) { return nested }
    }
    return nil
  }

  private func flushPending(with value: Double?) {
    let callbacks = pendingResults
    pendingResults.removeAll()
    for callback in callbacks {
      callback(value)
    }
  }

  func detach() {
    removal?.cancel()
    removal = nil
    settleWork?.cancel()
    settleWork = nil
    if ready, let view, let slider = findSlider(in: view) {
      slider.sendActions(for: .touchUpInside)
    }
    ready = false
    pendingTarget = nil
    flushPending(with: nil)
    view?.removeFromSuperview()
    view = nil
  }
}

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
    if #available(iOS 14.0, *) {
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
        let settingsURL: String
        if #available(iOS 16.0, *) {
          settingsURL = UIApplication.openNotificationSettingsURLString
        } else {
          settingsURL = UIApplication.openSettingsURLString
        }
        guard let url = URL(string: settingsURL) else {
          result(false)
          return
        }
        UIApplication.shared.open(url) { result($0) }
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
@objc class AppDelegate: FlutterAppDelegate {
  private var ecardDeepLinkChannel: FlutterMethodChannel?
  private var platformChannel: FlutterMethodChannel?
  private var playerFullscreenChannel: FlutterMethodChannel?
  private var recordingPip: ElrcPictureInPicture?
  private var pendingEcardRoute: String?
  private var ecardFeedback: EcardFeedback?
  private var ecardBindTunnel: EcardBindTunnelPlugin?
  private var watchBridge: WatchConnectivityBridge?
  private var flutterConfigured = false
  private let deadlineWidgetBridge = DeadlineWidgetBridge()
  private let homeWidgetsBridge = HomeWidgetsBridge()
  private let deadlineReminderBridge = DeadlineReminderBridge()
  private let classReminderBridge = ClassReminderBridge()
  private let libraryReminderBridge = ClassReminderBridge(
    channelName: "techpie/library_reminders",
    prefix: "techpie.library_reminder.",
    maxItems: 16
  )

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    if let url = launchOptions?[.url] as? URL {
      _ = captureEcardPayURL(url, notifyFlutter: false)
      _ = deadlineWidgetBridge.capture(url)
      _ = homeWidgetsBridge.capture(url)
    }

    let launched = super.application(application, didFinishLaunchingWithOptions: launchOptions)
    if let shortcut = launchOptions?[.shortcutItem] as? UIApplicationShortcutItem,
      handleEcardQuickAction(shortcut, notifyFlutter: false)
    {
      // Already queued for Flutter; prevent UIKit from delivering the action twice.
      return false
    }
    return launched
  }

  func configureFlutter(with window: UIWindow?) -> Bool {
    if flutterConfigured {
      return true
    }

    guard let window,
      let flutterViewController = window.rootViewController as? FlutterViewController
    else {
      assertionFailure("Failed to find the scene's FlutterViewController")
      return false
    }

    self.window = window
    window.tintColor = UIColor { trait in
      trait.userInterfaceStyle == .dark
        ? UIColor(red: 0xE0 / 255.0, green: 0x31 / 255.0, blue: 0x40 / 255.0, alpha: 1.0)
        : UIColor(red: 0xA3 / 255.0, green: 0x0B / 255.0, blue: 0x19 / 255.0, alpha: 1.0)
    }
    GeneratedPluginRegistrant.register(with: flutterViewController)

    guard
      let registrar = flutterViewController.registrar(
        forPlugin: "TechPiePlatformPlugins"
      )
    else {
      assertionFailure("Failed to create registrar for TechPiePlatformPlugins")
      return false
    }

    IcsFilePresenterPlugin.register(with: registrar)
    registrar.register(ElrcTimelineBlurFactory(), withId: "techpie/elrc_timeline_blur")
    recordingPip = ElrcPictureInPicture(
      messenger: registrar.messenger(), host: flutterViewController
    )
    ecardFeedback = EcardFeedback(registrar: registrar)
    ecardBindTunnel = EcardBindTunnelPlugin(messenger: registrar.messenger())
    watchBridge = WatchConnectivityBridge(registrar: registrar)
    deadlineWidgetBridge.configure(messenger: registrar.messenger())
    homeWidgetsBridge.configure(messenger: registrar.messenger())
    deadlineReminderBridge.configure(messenger: registrar.messenger())
    classReminderBridge.configure(messenger: registrar.messenger())
    libraryReminderBridge.configure(messenger: registrar.messenger())

    let platformChannel = FlutterMethodChannel(
      name: "techpie/platform", binaryMessenger: registrar.messenger()
    )
    platformChannel.setMethodCallHandler { [weak flutterViewController] call, result in
      switch call.method {
      case "getUserAgentInfo":
        result([
          "device": UIDevice.current.model,
          "system": UIDevice.current.systemName,
          "systemVersion": UIDevice.current.systemVersion,
          "scale": window.screen.scale,
        ])
      case "shareFile":
        guard let args = call.arguments as? [String: Any],
          let scope = args["scope"] as? String,
          let filename = args["filename"] as? String,
          scope.range(of: #"^[a-z0-9_-]{1,32}$"#, options: .regularExpression) != nil,
          !filename.isEmpty,
          filename != ".",
          filename != "..",
          !filename.contains("/"),
          !filename.contains("\\"),
          !filename.contains(".."),
          let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        else {
          result(FlutterError(code: "invalid_file", message: "Invalid campus file arguments.", details: nil))
          return
        }
        let root = cache.appendingPathComponent("campus_files")
          .appendingPathComponent(scope)
          .resolvingSymlinksInPath()
        let file = root.appendingPathComponent(filename).resolvingSymlinksInPath()
        guard file.path.hasPrefix(root.path + "/"),
          FileManager.default.fileExists(atPath: file.path)
        else {
          result(FlutterError(code: "missing_file", message: "Campus file is unavailable.", details: nil))
          return
        }
        guard let rootViewController = flutterViewController else {
          result(FlutterError(code: "unavailable", message: "Presenter unavailable.", details: nil))
          return
        }
        var presenter: UIViewController = rootViewController
        while let next = presenter.presentedViewController {
          presenter = next
        }
        if presenter.isBeingDismissed || presenter.isBeingPresented {
          result(FlutterError(code: "busy", message: "Another presentation is in progress.", details: nil))
          return
        }
        let share = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        share.popoverPresentationController?.sourceView = presenter.view
        let bounds = presenter.view.bounds
        share.popoverPresentationController?.sourceRect = CGRect(
          x: bounds.midX, y: bounds.midY, width: 1, height: 1
        )
        presenter.present(share, animated: true) { result(nil) }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.platformChannel = platformChannel

    let mediaVolume = ElrcMediaVolume()
    let rotation = ElrcPlayerRotation()
    let playerFullscreenChannel = FlutterMethodChannel(
      name: "techpie/player_fullscreen",
      binaryMessenger: registrar.messenger()
    )
    playerFullscreenChannel.setMethodCallHandler {
      [weak flutterViewController] call, result in
      switch call.method {
      case "mediaVolume":
        result(mediaVolume.currentVolume())
      case "setMediaVolume":
        guard let target = call.arguments as? NSNumber, let host = flutterViewController?.view
        else {
          result(FlutterError(code: "media_volume", message: "Media volume unavailable", details: nil))
          return
        }
        mediaVolume.adjust(target.doubleValue, in: host) { actual in
          guard let actual else {
            result(FlutterError(code: "media_volume", message: "Media volume unavailable", details: nil))
            return
          }
          result(actual)
        }
      case "endMediaVolume":
        mediaVolume.detach()
        result(nil)
      case "stopRotation":
        rotation.stop()
        result(nil)
      case "setOrientation":
        guard let target = call.arguments as? String,
          target == "landscape" || target == "portrait"
        else {
          result(
            FlutterError(
              code: "bad_args",
              message: "Expected landscape or portrait.",
              details: nil
            )
          )
          return
        }
        guard let flutterViewController else {
          result(FlutterError(code: "no_view", message: "Player scene unavailable", details: nil))
          return
        }
        rotation.request(target, host: flutterViewController)
        if #available(iOS 16.0, *) {
          result(true)
        } else {
          // Flutter temporarily selects the requested mask on iOS 15.
          result(false)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.playerFullscreenChannel = playerFullscreenChannel

    let deepLinkChannel = FlutterMethodChannel(
      name: "techpie/ecard_deep_link",
      binaryMessenger: registrar.messenger()
    )
    deepLinkChannel.setMethodCallHandler { [weak self] call, result in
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
        if #available(iOS 14.0, *) {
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
    ecardDeepLinkChannel = deepLinkChannel

    if #available(iOS 16.0, *) {
      EcardAppShortcuts.updateAppShortcutParameters()
    }

    flutterConfigured = true
    return true
  }

  override func application(
    _ application: UIApplication,
    performActionFor shortcutItem: UIApplicationShortcutItem,
    completionHandler: @escaping (Bool) -> Void
  ) {
    if handleEcardQuickAction(shortcutItem, notifyFlutter: true) {
      completionHandler(true)
    } else {
      super.application(
        application, performActionFor: shortcutItem, completionHandler: completionHandler
      )
    }
  }

  override func application(
    _ app: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    if deadlineWidgetBridge.capture(url)
      || homeWidgetsBridge.capture(url)
      || captureEcardPayURL(url, notifyFlutter: true)
    {
      return true
    }
    return super.application(app, open: url, options: options)
  }

  private func captureEcardPayURL(_ url: URL, notifyFlutter: Bool) -> Bool {
    guard
      url.scheme?.lowercased() == "techpie",
      url.host?.lowercased() == "ecard",
      url.path.lowercased() == "/pay"
    else {
      return false
    }
    openEcardPayCode(notifyFlutter: notifyFlutter)
    return true
  }

  private func handleEcardQuickAction(
    _ shortcutItem: UIApplicationShortcutItem, notifyFlutter: Bool
  ) -> Bool {
    guard shortcutItem.type == "techpie.ecard.pay" else { return false }
    openEcardPayCode(notifyFlutter: notifyFlutter)
    return true
  }

  func openEcardPayCode(notifyFlutter: Bool = true) {
    pendingEcardRoute = "pay"
    if notifyFlutter {
      ecardDeepLinkChannel?.invokeMethod("openPayCode", arguments: nil)
    }
  }
}
