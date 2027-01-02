import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:fvp/fvp.dart';
import 'package:video_player/video_player.dart';

import '../components/tp_circular_progress.dart';
import '../services/elrc_client.dart';
import '../theme/theme.dart';

/// Preview controllers never own the recording clock or write learning history.
/// One failed preview is kept as a retryable tile without interrupting the main view.
class ElrcPreviewBank {
  ElrcPreviewBank(this.sources, this.onChanged, {this.hasAudio = _hasAudio});

  final List<ElrcSource> sources;
  final VoidCallback onChanged;
  final bool Function(VideoPlayerController) hasAudio;
  final _slots = <int, _Slot>{};
  final _silent = <int>{};
  final _failedAudio = <int>{};
  List<int> _priority = const [];
  Set<int> _visible = const {};
  bool _disposed = false;
  VideoPlayerController? _primary;
  int _primaryIndex = 0;
  int _audio = 0;
  double _volume = 1;
  bool _running = true;
  bool _syncing = false;
  bool _dirty = false;
  bool _force = false;
  int _revision = 0;

  VideoPlayerController? operator [](int i) => _slots[i]?.ready == true ? _slots[i]!.video : null;
  bool failed(int i) => _slots[i]?.failed == true;
  int get audio => _audio;

  static bool _hasAudio(VideoPlayerController video) {
    try {
      final info = video.getMediaInfo();
      // An unavailable track list (web or non-MDK backend) is inconclusive.
      if (info == null || info.video?.isNotEmpty != true) return true;
      if (info.audio?.isNotEmpty != true) return false;
      if (video.getActiveAudioTracks()?.isEmpty == true) video.setAudioTracks([0]);
    } catch (_) {
      // The platform can still play audio without exposing metadata.
    }
    return true;
  }

  /// Keep startup/seek snappy while giving weak networks and fast playback
  /// enough headroom. Safe on non-MDK backends and test mocks.
  static void applyBufferRange(
    VideoPlayerController controller, {
    int minMs = 1000,
    int maxMs = 15000,
  }) {
    try {
      controller.setBufferRange(min: minMs, max: maxMs);
    } catch (_) {
      // Non-MDK backends and test mocks do not implement buffer tuning.
    }
  }

  static VideoPlayerController create(Uri source) => VideoPlayerController.networkUrl(
        source,
        // The owner handles lifecycle so PiP isn't paused by the system transition.
        videoPlayerOptions: VideoPlayerOptions(allowBackgroundPlayback: true),
      );

  void configure({
    required VideoPlayerController primary,
    required int index,
    required Iterable<int> visible,
    required int audioIndex,
    required double volume,
    required bool running,
    Iterable<int> fallback = const [],
    bool restoreAudio = false,
  }) {
    if (_disposed) return;
    final changed = _primary != primary;
    if (changed) {
      clear();
      if (!hasAudio(primary)) _silent.add(index);
    }
    _primary = primary;
    _primaryIndex = index;
    _visible = visible.toSet();
    _priority = {audioIndex, index, ...visible, ...fallback}.toList();
    _volume = volume;
    final resume = !_running && running;
    _running = running;
    _route(restore: restoreAudio || resume);
    sync(force: changed || resume);
  }

  // Only open a hidden fallback when every higher-priority audio source is
  // unavailable. Keep the current working sound until its replacement is ready.
  void _route({bool restore = false}) {
    final primary = _primary;
    if (_disposed || primary == null) return;
    final candidates = _priority.where((i) => !_silent.contains(i) && !_failedAudio.contains(i));
    final wanted = {..._visible, if (candidates.isNotEmpty) candidates.first}
      ..remove(_primaryIndex);
    _audio = candidates.firstWhere(
      (i) => i == _primaryIndex || this[i] != null,
      orElse: () => _primaryIndex,
    );
    if (_audio != _primaryIndex) wanted.add(_audio);
    for (final i in _slots.keys.toList()) {
      if (!wanted.contains(i)) _remove(i);
    }
    for (final i in wanted) {
      if (!_slots.containsKey(i)) unawaited(_open(i));
    }
    final controllers = <int, VideoPlayerController>{
      _primaryIndex: primary,
      for (final entry in _slots.entries)
        if (entry.value.ready) entry.key: entry.value.video,
    };
    final audible = controllers.remove(_audio);
    void apply(VideoPlayerController video, double target) {
      if (restore || video.value.volume != target) {
        unawaited(video.setVolume(target).catchError((Object _) {}));
      }
    }

    // Mute the old route before enabling another, even while seeks are pending.
    for (final other in controllers.values) {
      apply(other, 0);
    }
    if (audible != null) apply(audible, _running && !_silent.contains(_audio) ? _volume : 0);
  }

  void retry(int i) {
    if (!_disposed && failed(i)) {
      _failedAudio.remove(i);
      _remove(i);
      unawaited(_open(i));
      onChanged();
    }
  }

  Future<void> _open(int i) async {
    final video = create(sources[i].uri);
    final slot = _slots[i] = _Slot(video);
    video.addListener(() {
      if (video.value.hasError) _fail(i, slot);
    });
    try {
      await video.setVolume(0);
      if (_slots[i] != slot) return;
      await slot.creation.run(video.initialize).timeout(const Duration(seconds: 30));
      if (_disposed || _slots[i] != slot || slot.failed) return;
      applyBufferRange(video, minMs: 1000, maxMs: 3500);
      if (!hasAudio(video)) _silent.add(i);
      slot.ready = true;
      _route();
      sync(force: true);
      onChanged();
    } catch (_) {
      _fail(i, slot);
    }
  }

  void _fail(int i, _Slot slot) {
    if (_disposed || _slots[i] != slot || slot.failed) return;
    slot.failed = true;
    slot.ready = false;
    _failedAudio.add(i);
    slot.close();
    _route();
    sync(force: true);
    onChanged();
  }

  void _remove(int index) => _slots.remove(index)?.close();

  // Share a single seek queue across previews. A newer discontinuity invalidates
  // the rest of a pass. Ordinary playback ticks only request a fresh drift check.
  void sync({bool force = false}) {
    if (_disposed || _primary?.value.isInitialized != true) return;
    _dirty = true;
    _force |= force;
    if (force) _revision++;
    if (!_syncing) unawaited(_drain());
  }

  Future<void> _drain() async {
    _syncing = true;
    try {
      while (_dirty && !_disposed && _primary != null) {
        _dirty = false;
        final force = _force;
        _force = false;
        final revision = _revision;
        for (final entry in _slots.entries.toList()) {
          if (revision != _revision) break;
          if (!entry.value.ready || _slots[entry.key] != entry.value) continue;
          try {
            await _syncOne(entry.key, entry.value, revision, force);
          } catch (_) {
            _fail(entry.key, entry.value);
          }
        }
      }
    } finally {
      _syncing = false;
    }
  }

  Future<void> _syncOne(int index, _Slot slot, int revision, bool force) async {
    final video = slot.video;
    bool current() => revision == _revision && slot.ready && _slots[index] == slot;
    final source = _primary!.value;
    final target = source.position > video.value.duration ? video.value.duration : source.position;
    final play =
        _running && source.isPlaying && !source.isBuffering && target < video.value.duration;
    if (!play && video.value.isPlaying) await video.pause();
    if (!current()) return;
    if (video.value.isCompleted && target < video.value.duration) {
      // MDK must be reopened before seeking away from a stopped end frame.
      _remove(index);
      _route();
      onChanged();
      return;
    }
    final drift = (video.value.position - target).inMilliseconds.abs();
    if ((force && drift > 20) || drift > (play ? 450 : 120)) {
      await video.seekTo(target);
      if (!current()) return;
    }
    if (video.value.playbackSpeed != source.playbackSpeed) {
      await video.setPlaybackSpeed(source.playbackSpeed);
    }
    if (current() && play && !video.value.isPlaying && _primary!.value.isPlaying && _running) {
      await video.play();
    }
  }

  /// Stop the auxiliary audio too, even when its camera is not on screen.
  /// Invalidate any in-flight sync before it can resume a paused preview.
  Future<void> pauseForHandoff() async {
    _running = false;
    _revision++;
    await Future.wait([
      for (final slot in _slots.values)
        if (slot.ready && slot.video.value.isPlaying) slot.video.pause(),
    ]);
  }

  void clear() {
    _revision++;
    _dirty = _force = false;
    _primary = null;
    _silent.clear();
    _failedAudio.clear();
    for (final index in _slots.keys.toList()) {
      _remove(index);
    }
  }

  void dispose() {
    _disposed = true;
    clear();
  }
}

class _Slot {
  _Slot(this.video);
  final VideoPlayerController video;
  final creation = FvpCreateCancellation();
  bool ready = false;
  bool failed = false;
  bool closed = false;

  void close() {
    if (closed) return;
    closed = true;
    creation.cancel();
    unawaited(video.dispose().catchError((Object _) {}));
  }
}

class ElrcCameraGrid extends StatefulWidget {
  const ElrcCameraGrid({
    super.key,
    required this.indices,
    required this.label,
    required this.controller,
    required this.error,
    required this.retry,
    required this.select,
    required this.grid,
    required this.cover,
    required this.mainRatio,
    required this.topRatio,
    required this.saveRatio,
    required this.resizable,
    required this.locked,
    this.zoomable = false,
    this.gridDirection = Axis.horizontal,
    this.showLabels = true,
    this.topControlsExtent = 0,
  });

  final List<int> indices;
  final String Function(int) label;
  final VideoPlayerController? Function(int) controller;
  final bool Function(int) error;
  final ValueChanged<int> retry;
  final ValueChanged<int> select;
  final bool grid;
  final Axis gridDirection;
  final bool showLabels;
  final double topControlsExtent;
  final bool cover;
  final double mainRatio;
  final double topRatio;
  final void Function(double, double) saveRatio;
  final bool resizable;
  final bool locked;
  final bool zoomable;

  @override
  State<ElrcCameraGrid> createState() => _ElrcCameraGridState();
}

class _ElrcCameraGridState extends State<ElrcCameraGrid> {
  int? _zoom;
  double? _main;

  @override
  void didUpdateWidget(ElrcCameraGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.zoomable || !widget.indices.contains(_zoom) || widget.indices.length < 2) {
      _zoom = null;
    }
  }

  double? _top;

  Widget _feed(int index) {
    final controller = widget.controller(index);
    final preview = index != widget.indices.first;
    if (controller == null) {
      if (widget.error(index)) {
        return Center(
          child: IconButton(
            onPressed: widget.locked ? null : () => widget.retry(index),
            tooltip: '重新加载${widget.label(index)}',
            icon: const Icon(TpIcons.refresh, color: Colors.white),
          ),
        );
      }
      return const Center(
        child: TpCircularProgress(size: 22, strokeWidth: 2, color: Colors.white),
      );
    }
    final frame = FittedBox(
      fit: widget.cover ? BoxFit.cover : BoxFit.contain,
      clipBehavior: Clip.hardEdge,
      child: SizedBox(
        width: 360 * controller.value.aspectRatio,
        height: 360,
        child: VideoPlayer(controller, key: ObjectKey(controller)),
      ),
    );
    if (widget.indices.length == 1) return frame;
    final expanded = _zoom == index;
    final first = widget.indices.first == index;
    final touchesLeft = expanded || first || (widget.grid && widget.gridDirection == Axis.vertical);
    final touchesTop = expanded ||
        first ||
        (widget.grid ? widget.gridDirection == Axis.horizontal : widget.indices[1] == index);
    // Each tile has its own letterboxing. Only an outer edge also intersects
    // a display cutout; applying SafeArea to every tile shifts interior labels.
    return LayoutBuilder(
      builder: (context, box) {
        final size = box.biggest;
        final safe = MediaQuery.paddingOf(context);
        final content = applyBoxFit(
          widget.cover ? BoxFit.cover : BoxFit.contain,
          Size(360 * controller.value.aspectRatio, 360),
          size,
        ).destination;
        final left = math.max((size.width - content.width) / 2, touchesLeft ? safe.left : 0.0);
        final top = math.max(
          (size.height - content.height) / 2,
          touchesTop ? safe.top + widget.topControlsExtent : 0.0,
        );
        final radius = BorderRadius.circular(TpTokens.radiusXs);
        final String text;
        final VoidCallback? action;
        if (widget.zoomable) {
          text = expanded ? '恢复多画面' : widget.label(index);
          action = () => setState(() => _zoom = expanded ? null : index);
        } else {
          text = '${preview ? '切为主画面 · ' : ''}${widget.label(index)}';
          action = preview ? () => widget.select(index) : null;
        }
        final label = Material(
          color: Colors.black54,
          borderRadius: radius,
          child: InkWell(
            onTap: widget.locked ? null : action,
            borderRadius: radius,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 7, vertical: widget.zoomable ? 9 : 5),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.zoomable) ...[
                    Icon(
                      expanded ? TpIcons.zoomOut : TpIcons.zoomIn,
                      size: 16,
                      color: Colors.white,
                    ),
                    const SizedBox(width: 4),
                  ],
                  Flexible(
                    child: Text(
                      text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: Colors.white,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        return Stack(
          fit: StackFit.expand,
          children: [
            frame,
            if (widget.showLabels && size.width > left + 36 && size.height > top + 18)
              Positioned(
                left: left + 6,
                top: top + 6,
                right: (size.width - content.width) / 2 + 6,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: KeyedSubtree(
                    key: ValueKey('elrc-feed-label-$index'),
                    child: widget.zoomable
                        ? Tooltip(message: expanded ? text : '放大$text', child: label)
                        : label,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _divider(bool vertical, double extent) {
    final width = vertical ? 10.0 : double.infinity;
    final height = vertical ? double.infinity : 10.0;
    void drag(DragUpdateDetails details) {
      final ratio = (details.primaryDelta ?? 0) / extent;
      setState(() {
        if (vertical) {
          _main = ((_main ?? widget.mainRatio) + ratio).clamp(.30, .85);
        } else {
          _top = ((_top ?? widget.topRatio) + ratio).clamp(.20, .80);
        }
      });
    }

    void commit(DragEndDetails _) {
      widget.saveRatio(_main ?? widget.mainRatio, _top ?? widget.topRatio);
      setState(() => _main = _top = null);
    }

    return MouseRegion(
      cursor: vertical ? SystemMouseCursors.resizeColumn : SystemMouseCursors.resizeRow,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: vertical ? drag : null,
        onVerticalDragUpdate: vertical ? null : drag,
        onHorizontalDragEnd: vertical ? commit : null,
        onVerticalDragEnd: vertical ? null : commit,
        onDoubleTap: () => widget.saveRatio(2 / 3, .5),
        child: SizedBox(
          width: width,
          height: height,
          child: Center(
            child: Container(
              width: vertical ? 3 : 36,
              height: vertical ? 36 : 3,
              decoration: BoxDecoration(
                color: Colors.white30,
                borderRadius: BorderRadius.circular(TpTokens.radiusBar),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ids = widget.indices;
    if (ids.length == 1) return _feed(ids.first);
    if (_zoom case final index?) return _feed(index);
    if (widget.grid) {
      return Flex(
        direction: widget.gridDirection,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final id in ids) ...[
            if (id != ids.first) const SizedBox.square(dimension: 2),
            Expanded(child: _feed(id)),
          ],
        ],
      );
    }
    final adjustable = widget.resizable && !widget.locked;
    final left = ((_main ?? widget.mainRatio) * 1000).round().clamp(1, 999);
    final top = ((_top ?? widget.topRatio) * 1000).round().clamp(1, 999);
    return LayoutBuilder(
      builder: (context, box) {
        // On a tall phone keep the three videos together. The same fullscreen
        // route can have a short video area when the study panel is open.
        if (ids.length == 3 &&
            widget.gridDirection == Axis.vertical &&
            box.maxHeight > box.maxWidth) {
          final aspect = widget.controller(ids.first)?.value.aspectRatio ?? 16 / 9;
          return SafeArea(
            child: Center(
              child: AspectRatio(
                aspectRatio: aspect * 2 / 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(flex: 2, child: _feed(ids.first)),
                    const SizedBox(height: 2),
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: _feed(ids[1])),
                          const SizedBox(width: 2),
                          Expanded(child: _feed(ids[2])),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(flex: left, child: _feed(ids[0])),
            if (adjustable) _divider(true, box.maxWidth) else const SizedBox(width: 2),
            Expanded(
              flex: 1000 - left,
              child: ids.length == 2
                  ? _feed(ids[1])
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(flex: top, child: _feed(ids[1])),
                        if (adjustable)
                          _divider(false, box.maxHeight)
                        else
                          const SizedBox(height: 2),
                        Expanded(flex: 1000 - top, child: _feed(ids[2])),
                      ],
                    ),
            ),
          ],
        );
      },
    );
  }
}
