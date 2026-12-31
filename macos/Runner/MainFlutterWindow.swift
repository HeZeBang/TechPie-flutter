import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private let deadlineReminderBridge = DeadlineReminderBridge()
  private var windowChromeChannel: FlutterMethodChannel?
  private var playerChannel: FlutterMethodChannel?
  private var playerActive = false
  private var playerOwnsFullscreen = false
  private var transitioning = false
  private var windowObservers: [NSObjectProtocol] = []
  private let mainWindowFrameKey = "TechPie.MainWindow.v1"
  private let fullscreenPreference = "techpie.window.fullscreen.v1"

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    self.styleMask.insert(.fullSizeContentView)
    self.titleVisibility = .hidden
    self.titlebarAppearsTransparent = true
    self.isMovableByWindowBackground = false
    self.minSize = NSSize(width: 520, height: 600)
    restoreWindowFrame()

    let chromeChannel = FlutterMethodChannel(
      name: "techpie/window_chrome",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    chromeChannel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      switch call.method {
      case "windowState":
        result(self.windowState)
      case "startDrag":
        if let event = NSApp.currentEvent {
          self.performDrag(with: event)
        }
        result(nil)
      case "toggleZoom":
        self.performZoom(nil)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.windowChromeChannel = chromeChannel
    let player = FlutterMethodChannel(
      name: "techpie/player_fullscreen",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    player.setMethodCallHandler { [weak self] call, result in
      guard let self, call.method == "enter" || call.method == "exit" else {
        result(FlutterMethodNotImplemented)
        return
      }
      self.playerActive = call.method == "enter"
      self.syncPlayerFullscreen()
      result(nil)
    }
    playerChannel = player
    observeWindowState()

    RegisterGeneratedPlugins(registry: flutterViewController)
    MacosNativeControlsPlugin.register(
      with: flutterViewController.registrar(forPlugin: "MacosNativeControlsPlugin")
    )
    if let appDelegate = NSApp.delegate as? AppDelegate {
      let messenger = flutterViewController.engine.binaryMessenger
      appDelegate.deadlineWidgetBridge.configure(messenger: messenger)
      appDelegate.homeWidgetsBridge.configure(messenger: messenger)
      appDelegate.configureEcardDeepLink(messenger: messenger)
      appDelegate.spotlightBridge.configure(messenger: messenger)
      appDelegate.classReminderBridge.configure(messenger: messenger)
      appDelegate.libraryReminderBridge.configure(messenger: messenger)
    }
    deadlineReminderBridge.configure(messenger: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()

    if UserDefaults.standard.bool(forKey: fullscreenPreference) {
      DispatchQueue.main.async { [weak self] in
        guard let self, !self.styleMask.contains(.fullScreen) else { return }
        self.toggleFullScreen(nil)
      }
    }
  }

  // AppKit animates transitions. Coalesce requests during the animation and
  // leave an already fullscreen window alone when playback ends.
  private func syncPlayerFullscreen() {
    guard !transitioning else { return }
    if playerActive && !styleMask.contains(.fullScreen) {
      playerOwnsFullscreen = true
      transitioning = true
      toggleFullScreen(nil)
    } else if !playerActive && playerOwnsFullscreen && styleMask.contains(.fullScreen) {
      transitioning = true
      toggleFullScreen(nil)
    }
  }

  private var windowState: [String: Bool] {
    ["isKey": isKeyWindow, "isVisible": occlusionState.contains(.visible)]
  }

  private func restoreWindowFrame() {
    let didRestore = setFrameUsingName(mainWindowFrameKey)
    let visibleOnAnyScreen = NSScreen.screens.contains {
      $0.visibleFrame.intersects(self.frame.insetBy(dx: 48, dy: 48))
    }
    if !didRestore || !visibleOnAnyScreen {
      let visibleSize = (screen ?? NSScreen.main)?.visibleFrame.size
      let preferred = NSSize(
        width: min(1080, visibleSize?.width ?? 1080),
        height: min(720, visibleSize?.height ?? 720)
      )
      setContentSize(preferred)
      center()
    }
    setFrameAutosaveName(mainWindowFrameKey)
  }

  private func observeWindowState() {
    let center = NotificationCenter.default
    for name in [
      NSWindow.didBecomeKeyNotification,
      NSWindow.didResignKeyNotification,
      NSWindow.didChangeOcclusionStateNotification,
      NSWindow.didMiniaturizeNotification,
      NSWindow.didDeminiaturizeNotification,
    ] {
      windowObservers.append(center.addObserver(forName: name, object: self, queue: .main) {
        [weak self] _ in
        guard let self else { return }
        self.windowChromeChannel?.invokeMethod("windowStateChanged", arguments: self.windowState)
      })
    }
    for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
      windowObservers.append(center.addObserver(forName: name, object: self, queue: .main) {
        [weak self] notification in
        guard let self else { return }
        let entered = notification.name == NSWindow.didEnterFullScreenNotification
        let requested = self.transitioning
        self.transitioning = false
        if !self.playerOwnsFullscreen {
          UserDefaults.standard.set(entered, forKey: self.fullscreenPreference)
        }
        if !entered {
          self.playerOwnsFullscreen = false
          if !requested && self.playerActive {
            self.playerActive = false
            self.playerChannel?.invokeMethod("exited", arguments: nil)
          }
        }
        DispatchQueue.main.async { [weak self] in self?.syncPlayerFullscreen() }
      })
    }
  }

  deinit {
    for observer in windowObservers {
      NotificationCenter.default.removeObserver(observer)
    }
  }
}
