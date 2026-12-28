import AVFoundation
import AVKit
import Flutter
import UIKit

/// fvp renders a Flutter texture, which AVKit cannot present directly. Borrow
/// the player's loopback relay for the lifetime of native PiP only. No campus
/// cookies, signed links or copies of recordings cross this channel.
@MainActor
final class ElrcPictureInPicture: NSObject {
  private let channel: FlutterMethodChannel
  private weak var host: FlutterViewController?
  private var controller: AVPictureInPictureController?
  private var layer: AVPlayerLayer?
  private var preparation: Task<Void, Never>?
  private var timeout: DispatchWorkItem?
  private var timeObserver: Any?
  private var pendingStart: FlutterResult?
  private var pendingStop: FlutterResult?
  private var previousAudio: (AVAudioSession.Category, AVAudioSession.Mode,
                              AVAudioSession.CategoryOptions)?
  private var active = false
  private var restoring = false
  private var playing = false
  private var speed: Float = 1

  init(messenger: FlutterBinaryMessenger, host: FlutterViewController) {
    self.host = host
    channel = FlutterMethodChannel(name: "techpie/player_pip", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(false); return }
      switch call.method {
      case "supported":
        result(AVPictureInPictureController.isPictureInPictureSupported())
      case "enter":
        self.enter(call.arguments as? [String: Any] ?? [:], result)
      case "seek":
        guard self.active, !self.restoring, let player = self.layer?.player,
              let ms = (call.arguments as? NSNumber)?.int64Value, ms >= 0 else {
          result(false)
          return
        }
        // Both the video and the selected audio belong to the same AVPlayerItem.
        let time = CMTime(value: ms, timescale: 1000)
        Task { @MainActor [weak self] in
          guard let self, self.active, self.layer?.player === player else {
            result(false)
            return
          }
          let moved = await player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
          guard moved, self.active, self.layer?.player === player else {
            result(false)
            return
          }
          self.reportProgress()
          result(true)
        }
      case "exit":
        if let controller = self.controller, controller.isPictureInPictureActive {
          self.restoring = true
          self.pendingStop?(false)
          self.pendingStop = result
          controller.stopPictureInPicture()
        } else {
          self.finish()
          result(true)
        }
      case "dispose":
        self.finish(notify: false)
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func relay(_ value: Any?) -> URL? {
    guard let text = value as? String, let url = URL(string: text),
          url.scheme == "http", url.host == "127.0.0.1", let port = url.port, port > 0,
          url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
          url.pathComponents.count == 3, Int(url.lastPathComponent) != nil else { return nil }
    return url
  }

  private struct Playback: Sendable {
    let position: Int64
    let playing: Bool
    let speed: Float
    let volume: Float
  }

  // Ask only after the media is ready. Elapsed wall time does not account
  // for buffering, seeks, or a pause while the second player was loading.
  private func takePlayback(_ handoff: NSNumber) async -> Playback? {
    await withCheckedContinuation { continuation in
      channel.invokeMethod("prepare", arguments: handoff) { reply in
        guard let state = reply as? [String: Any],
              let position = state["position"] as? NSNumber,
              let playing = state["playing"] as? Bool,
              let speed = state["speed"] as? NSNumber,
              let volume = state["volume"] as? NSNumber else {
          continuation.resume(returning: nil)
          return
        }
        continuation.resume(returning: Playback(
          position: position.int64Value, playing: playing,
          speed: speed.floatValue, volume: volume.floatValue
        ))
      }
    }
  }

  private func enter(_ args: [String: Any], _ result: @escaping FlutterResult) {
    guard AVPictureInPictureController.isPictureInPictureSupported(),
          pendingStart == nil, !active, let view = host?.view, view.window != nil,
          let handoff = args["handoff"] as? NSNumber,
          let source = relay(args["source"]) else { result(false); return }
    let audio = relay(args["audioSource"])
    if args["audioSource"] != nil &&
        (audio == nil || audio?.deletingLastPathComponent() != source.deletingLastPathComponent()) {
      result(false)
      return
    }
    pendingStart = result
    restoring = false
    let timeout = DispatchWorkItem { [weak self] in
      if self?.pendingStart != nil { self?.finish() }
    }
    self.timeout = timeout
    DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: timeout)

    preparation = Task { [weak self] in
      guard let self else { return }
      do {
        let item = try await self.item(video: source, audio: audio)
        try Task.checkCancellation()
        let session = AVAudioSession.sharedInstance()
        self.previousAudio = (session.category, session.mode, session.categoryOptions)
        try session.setCategory(.playback, mode: .moviePlayback)
        try session.setActive(true)
        let player = AVPlayer(playerItem: item)
        player.volume = 0
        let layer = AVPlayerLayer(player: player)
        self.layer = layer
        var frame = view.bounds
        if let rect = args["rect"] as? [NSNumber], rect.count == 4 {
          let values = rect.map { CGFloat($0.doubleValue) }
          let visible = CGRect(x: values[0], y: values[1], width: values[2],
                               height: values[3]).intersection(view.bounds)
          if !visible.isEmpty { frame = visible }
        }
        layer.frame = frame
        layer.videoGravity = .resizeAspect
        guard let controller = AVPictureInPictureController(playerLayer: layer) else {
          self.finish()
          return
        }
        self.controller = controller
        controller.delegate = self
        while item.status == .unknown { try await Task.sleep(nanoseconds: 80_000_000) }
        try Task.checkCancellation()
        guard item.status == .readyToPlay else { self.finish(); return }
        let playback = await self.takePlayback(handoff)
        try Task.checkCancellation()
        guard let playback else { self.finish(); return }
        self.playing = playback.playing
        self.speed = playback.speed
        player.volume = playback.volume
        if #available(iOS 16, *) { player.defaultRate = self.speed }
        view.layer.addSublayer(layer)
        let target = CMTime(value: playback.position, timescale: 1000)
        let sought = await player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        try Task.checkCancellation()
        guard sought else { self.finish(); return }
        while !controller.isPictureInPicturePossible {
          try await Task.sleep(nanoseconds: 80_000_000)
        }
        controller.startPictureInPicture()
      } catch {
        if !Task.isCancelled { self.finish() }
      }
    }
  }

  private func item(video: URL, audio: URL?) async throws -> AVPlayerItem {
    guard let audio else { return AVPlayerItem(url: video) }
    // Use one AVPlayer timeline even for a screen recording with no sound.
    let composition = AVMutableComposition()
    let tracks: [(URL, AVMediaType)] = [(video, .video), (audio, .audio)]
    for (url, type) in tracks {
      let asset = AVURLAsset(url: url)
      guard let track = try await asset.loadTracks(withMediaType: type).first,
            let output = composition.addMutableTrack(
              withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid
            ) else { throw URLError(.cannotDecodeContentData) }
      let range = try await track.load(.timeRange)
      try output.insertTimeRange(range, of: track, at: .zero)
      if type == .video { output.preferredTransform = try await track.load(.preferredTransform) }
    }
    return AVPlayerItem(asset: composition)
  }

  func pictureInPictureControllerDidStartPictureInPicture(_ pip: AVPictureInPictureController) {
    guard controller === pip, let player = layer?.player else { return }
    timeout?.cancel()
    active = true
    // The source layer was sized before the transition (possibly fullscreen).
    // Keep it attached for AVKit, but let Flutter draw the inline placeholder
    // and the rest of the page even if the user rotates the device.
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layer?.opacity = 0
    CATransaction.commit()
    channel.invokeMethod("changed", arguments: true)
    pendingStart?(true)
    pendingStart = nil
    timeObserver = player.addPeriodicTimeObserver(
      forInterval: CMTime(seconds: 0.5, preferredTimescale: 1000), queue: .main
    ) { [weak self] _ in
      DispatchQueue.main.async { self?.reportProgress() }
    }
    if playing { player.playImmediately(atRate: speed) }
  }

  func pictureInPictureController(_ pip: AVPictureInPictureController,
                                 failedToStartPictureInPictureWithError error: Error) {
    if controller === pip { finish() }
  }

  func pictureInPictureController(
    _ pip: AVPictureInPictureController,
    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler:
      @escaping (Bool) -> Void
  ) {
    restoring = controller === pip && host?.viewIfLoaded?.window != nil
    completionHandler(restoring)
  }

  func pictureInPictureControllerDidStopPictureInPicture(_ pip: AVPictureInPictureController) {
    if controller === pip { finish() }
  }

  private func reportProgress(paused: Bool = false) {
    guard active, let player = layer?.player else { return }
    let position = player.currentTime().seconds
    guard position.isFinite else { return }
    channel.invokeMethod("progress", arguments: [
      "position": Int64(max(0, position) * 1000),
      "playing": !paused && player.timeControlStatus != .paused,
    ])
  }

  private func finish(notify: Bool = true) {
    timeout?.cancel()
    timeout = nil
    preparation?.cancel()
    preparation = nil
    let wasActive = active
    if notify && active { reportProgress(paused: !restoring) }
    active = false
    controller?.delegate = nil
    if controller?.isPictureInPictureActive == true { controller?.stopPictureInPicture() }
    controller = nil
    if let observer = timeObserver { layer?.player?.removeTimeObserver(observer) }
    timeObserver = nil
    layer?.player?.pause()
    layer?.player?.replaceCurrentItem(with: nil)
    layer?.removeFromSuperlayer()
    layer = nil
    if let previous = previousAudio {
      let session = AVAudioSession.sharedInstance()
      if !restoring && UIApplication.shared.applicationState == .background {
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
      }
      try? session.setCategory(previous.0, mode: previous.1, options: previous.2)
      previousAudio = nil
    }
    if notify && wasActive { channel.invokeMethod("changed", arguments: false) }
    pendingStart?(false)
    pendingStart = nil
    pendingStop?(true)
    pendingStop = nil
  }
}

// New SDKs support isolated protocol conformances. Keep older Xcode builds
// compatible with the deployment targets supported by the main app.
#if compiler(>=6.2)
extension ElrcPictureInPicture: @MainActor AVPictureInPictureControllerDelegate {}
#else
extension ElrcPictureInPicture: AVPictureInPictureControllerDelegate {}
#endif
