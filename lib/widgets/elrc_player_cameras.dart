import 'dart:async';

import 'package:flutter/material.dart';
import 'package:fvp/fvp.dart';
import 'package:video_player/video_player.dart';

import '../services/elrc_client.dart';

/// Preview controllers never own the recording clock or write learning history.
/// One failed preview is kept as a retryable tile without interrupting the main view.
class ElrcPreviewBank {
  ElrcPreviewBank(this.sources, this.onChanged);

  final List<ElrcSource> sources;
  final VoidCallback onChanged;
  final _slots = <int, _Slot>{};
  bool _disposed = false;
  VideoPlayerController? _primary;
  int _primaryIndex = 0;
  int _audio = 0;
  double _volume = 1;
  bool _running = true;

  VideoPlayerController? operator [](int i) => _slots[i]?.ready == true ? _slots[i]!.video : null;
  bool failed(int i) => _slots[i]?.failed == true;
  int get audio => this[_audio] != null ? _audio : _primaryIndex;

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
  }) {
    if (_disposed) return;
    _primary = primary;
    _primaryIndex = index;
    _audio = audioIndex;
    _volume = volume;
    _running = running;
    final wanted = {...visible, audioIndex}..remove(index);
    for (final i in _slots.keys.toList()) {
      if (!wanted.contains(i)) _remove(i);
    }
    for (final i in wanted) {
      if (!_slots.containsKey(i)) unawaited(_open(i));
    }
    sync(force: true);
  }

  void retry(int i) {
    if (!_disposed && failed(i)) {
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
      if (_slots[i] != slot || slot.failed) return;
      slot.ready = true;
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
    slot.close();
    sync(force: true);
    onChanged();
  }

  void _remove(int index) => _slots.remove(index)?.close();

  /// A controller can be buffering when a second seek arrives. Coalesce rather
  /// than interleave commands so its final frame always follows the newest seek.
  void sync({bool force = false}) {
    final primary = _primary;
    if (_disposed || primary == null || !primary.value.isInitialized) return;
    final muted = audio != _primaryIndex || !_running;
    final target = muted ? 0.0 : _volume;
    if (primary.value.volume != target) {
      unawaited(primary.setVolume(target).catchError((Object _) {}));
    }
    for (final entry in _slots.entries.toList()) {
      final slot = entry.value;
      if (!slot.ready) continue;
      slot.force |= force;
      slot.dirty = true;
      if (!slot.busy) unawaited(_syncOne(entry.key, slot));
    }
  }

  Future<void> _syncOne(int index, _Slot slot) async {
    final video = slot.video;
    bool current() => !_disposed && slot.ready && _slots[index] == slot && _primary != null;
    slot.busy = true;
    try {
      while (current() && slot.dirty) {
        slot.dirty = false;
        final force = slot.force;
        slot.force = false;
        final source = _primary!.value;
        final target =
            source.position > video.value.duration ? video.value.duration : source.position;
        final play =
            _running && source.isPlaying && !source.isBuffering && target < video.value.duration;
        if (!play && video.value.isPlaying) await video.pause();
        if (!current()) return;
        final volume = _running && index == audio ? _volume : 0.0;
        if (video.value.volume != volume) await video.setVolume(volume);
        if (!current()) return;
        final drift = (video.value.position - target).inMilliseconds.abs();
        if (video.value.isCompleted && target < video.value.duration) {
          // MDK must be reopened before seeking away from a stopped end frame.
          _remove(index);
          unawaited(_open(index));
          onChanged();
          return;
        }
        if ((force && drift > 20) || drift > (play ? 450 : 120)) await video.seekTo(target);
        if (!current()) return;
        if (video.value.playbackSpeed != source.playbackSpeed) {
          await video.setPlaybackSpeed(source.playbackSpeed);
        }
        if (!current()) return;
        if (play && !video.value.isPlaying) await video.play();
      }
    } catch (_) {
      _fail(index, slot);
    } finally {
      slot.busy = false;
    }
  }

  void clear() {
    _primary = null;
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
  bool busy = false;
  bool dirty = false;
  bool force = false;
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
  });

  final List<int> indices;
  final String Function(int) label;
  final VideoPlayerController? Function(int) controller;
  final bool Function(int) error;
  final ValueChanged<int> retry;
  final ValueChanged<int> select;
  final bool grid;
  final bool cover;
  final double mainRatio;
  final double topRatio;
  final void Function(double, double) saveRatio;
  final bool resizable;
  final bool locked;

  @override
  State<ElrcCameraGrid> createState() => _ElrcCameraGridState();
}

class _ElrcCameraGridState extends State<ElrcCameraGrid> {
  double? _main;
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
            icon: const Icon(Icons.refresh, color: Colors.white),
          ),
        );
      }
      return const Center(
        child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2)),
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
    return Stack(
      fit: StackFit.expand,
      children: [
        frame,
        Positioned(
          left: 6,
          top: 6,
          right: 6,
          child: Align(
            alignment: Alignment.topLeft,
            child: Material(
              color: Colors.black54,
              borderRadius: BorderRadius.circular(8),
              child: InkWell(
                onTap: !preview || widget.locked ? null : () => widget.select(index),
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                  child: Text(
                    '${preview ? '切为主画面 · ' : ''}${widget.label(index)}',
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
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
              decoration:
                  BoxDecoration(color: Colors.white30, borderRadius: BorderRadius.circular(3)),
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
    if (widget.grid) {
      return Row(
        children: [
          for (final id in ids)
            Expanded(child: Padding(padding: const EdgeInsets.all(1), child: _feed(id))),
        ],
      );
    }
    final adjustable = widget.resizable && !widget.locked;
    final left = ((_main ?? widget.mainRatio) * 1000).round().clamp(1, 999);
    final top = ((_top ?? widget.topRatio) * 1000).round().clamp(1, 999);
    return LayoutBuilder(
      builder: (context, box) {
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
