import 'package:flutter/material.dart';
import 'package:fvp/fvp.dart' show FVPControllerExtensions;
import 'package:video_player/video_player.dart';

import '../services/elrc_client.dart';
import '../services/elrc_settings.dart';
import 'elrc_player_timeline.dart';

typedef CameraSelection = ({List<int> indices, String layout, String audio});

Future<CameraSelection?> showElrcCameras(
  BuildContext context,
  List<ElrcSource> sources,
  List<int> visible,
  ElrcSettings settings,
  bool singleOnly,
) {
  final indices = visible.toList();
  var layout = switch (indices.length) {
    1 => 'single',
    2 => 'dual',
    _ => settings.layout == 'grid' ? 'grid' : 'focus'
  };
  var audio = settings.audio;
  final layouts = {
    'single': '仅主画面',
    if (!singleOnly) 'dual': '双画面',
    if (!singleOnly && sources.length >= 3) ...{'focus': '主画面 + 预览', 'grid': '同步平铺'},
  };
  void chooseLayout(String choice) {
    layout = choice;
    final n = choice == 'single'
        ? 1
        : choice == 'dual'
            ? 2
            : 3;
    for (var i = 0; i < sources.length && indices.length < n; i++) {
      if (!indices.contains(i)) indices.add(i);
    }
    if (indices.length > n) indices.removeRange(n, indices.length);
  }

  return showModalBottomSheet<CameraSelection>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .9),
    builder: (context) => StatefulBuilder(
      builder: (context, update) {
        Widget title(String label) => Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 6),
              child: Text(label, style: Theme.of(context).textTheme.titleMedium),
            );
        Widget cameraChoice(int slot, int index) => ChoiceChip(
              label: Text(sources[index].label),
              selected: indices[slot] == index,
              onSelected: (_) => update(() {
                final previous = indices.indexOf(index);
                if (previous >= 0) indices[previous] = indices[slot];
                indices[slot] = index;
              }),
            );
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
            children: [
              if (!singleOnly) ...[
                title('画面布局'),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final entry in layouts.entries)
                      ChoiceChip(
                        label: Text(entry.value),
                        selected: layout == entry.key,
                        onSelected: (_) => update(() => chooseLayout(entry.key)),
                      ),
                  ],
                ),
              ],
              for (int slot = 0; slot < indices.length; slot++) ...[
                title(slot == 0 ? '主画面' : '画面 ${slot + 1}'),
                Wrap(
                  spacing: 8,
                  children: [
                    for (var i = 0; i < sources.length; i++) cameraChoice(slot, i),
                  ],
                ),
              ],
              title('音源'),
              Wrap(
                spacing: 8,
                children: [
                  for (final label in {'', ...sources.map((s) => s.label)})
                    ChoiceChip(
                      label: Text(label.isEmpty ? '自动' : label),
                      selected: label == audio,
                      onSelected: (_) => update(() => audio = label),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () => Navigator.pop<CameraSelection>(
                  context,
                  (indices: indices, layout: layout, audio: audio),
                ),
                child: const Text('应用'),
              ),
            ],
          ),
        );
      },
    ),
  );
}

Future<void> showElrcDetails(
  BuildContext context,
  List<ElrcSource> sources,
  int main,
  int audio,
  VideoPlayerController? Function(int) read,
) async {
  var selected = main;
  await showDialog<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) {
        final controller = read(selected);
        final snapshot = <String, String>{};
        // Only display the fields below. Container metadata may include private URLs.
        if (controller != null && controller.value.isInitialized) {
          try {
            final info = controller.getMediaInfo();
            final stream = info?.video?.firstOrNull;
            final video = stream?.codec;
            final sound = info?.audio?.firstOrNull?.codec;
            if (video != null) {
              if (video.codec.isNotEmpty) snapshot['视频编码'] = video.codec;
              if (video.frameRate > 0) snapshot['帧率'] = '${video.frameRate.toStringAsFixed(2)} fps';
              if (video.bitRate > 0) snapshot['视频码率'] = '${(video.bitRate / 1000).round()} kbps';
              if (stream!.frames > 0) snapshot['总帧数'] = '${stream.frames}';
            }
            if (sound != null) {
              if (sound.codec.isNotEmpty) snapshot['音频编码'] = sound.codec;
              if (sound.sampleRate > 0) snapshot['采样率'] = '${sound.sampleRate} Hz';
              if (sound.channels > 0) snapshot['声道'] = '${sound.channels}';
              if (sound.bitRate > 0) snapshot['音频码率'] = '${(sound.bitRate / 1000).round()} kbps';
            }
          } catch (_) {
            // Some platforms expose only VideoPlayerValue.
          }
        }
        Widget details(VideoPlayerValue? value) {
          final status = value == null
              ? '未启用或尚未就绪'
              : value.hasError
                  ? '加载失败'
                  : value.isCompleted
                      ? '播放完毕'
                      : value.isBuffering
                          ? '缓冲中'
                          : value.isPlaying
                              ? '播放中'
                              : '已暂停';
          final ahead = value?.buffered
              .where((r) => r.start <= value.position && r.end >= value.position)
              .firstOrNull;
          final fields = <String, String>{
            '主画面': sources[main].label,
            '当前音源': sources[audio].label,
            '状态': status,
            if (value != null && value.isInitialized) ...{
              '播放进度': '${playerTime(value.position)} / ${playerTime(value.duration)}',
              '播放速度': prettyRate(value.playbackSpeed),
              '分辨率': '${value.size.width.round()} × ${value.size.height.round()}',
              if (ahead != null)
                '已缓冲':
                    '${((ahead.end - value.position).inMilliseconds / 1000).toStringAsFixed(1)} 秒',
              ...snapshot,
            },
          };
          return Column(
            children: [
              for (final entry in fields.entries)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(entry.key, style: Theme.of(context).textTheme.bodySmall),
                      ),
                      Flexible(flex: 2, child: Text(entry.value, textAlign: TextAlign.end)),
                    ],
                  ),
                ),
            ],
          );
        }

        return AlertDialog(
          title: const Text('视频详情'),
          content: SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (sources.length > 1)
                    Wrap(
                      spacing: 6,
                      children: [
                        for (int i = 0; i < sources.length; i++)
                          ChoiceChip(
                            label: Text(sources[i].label),
                            selected: selected == i,
                            onSelected: (_) => update(() => selected = i),
                          ),
                      ],
                    ),
                  const SizedBox(height: 10),
                  if (controller == null)
                    details(null)
                  else
                    ValueListenableBuilder<VideoPlayerValue>(
                      valueListenable: controller,
                      builder: (context, value, _) => details(value),
                    ),
                ],
              ),
            ),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('关闭'))],
        );
      },
    ),
  );
}

class ElrcSkipButton extends StatelessWidget {
  const ElrcSkipButton({
    super.key,
    required this.seconds,
    required this.forward,
    required this.action,
  });
  final int seconds;
  final bool forward;
  final VoidCallback action;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: '${forward ? '前进' : '后退'} $seconds 秒',
        onPressed: action,
        visualDensity: VisualDensity.compact,
        icon: SizedBox.square(
          dimension: 26,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Transform.flip(flipX: forward, child: const Icon(Icons.replay, size: 26)),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: SizedBox(
                  width: 14,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      '$seconds',
                      style: const TextStyle(
                        fontSize: 10,
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
}

class ElrcVolumeControl extends StatelessWidget {
  const ElrcVolumeControl({super.key, required this.volume, required this.change});
  final double volume;
  final ValueChanged<double> change;

  @override
  Widget build(BuildContext context) => Semantics(
        label: '音量',
        value: '${(volume * 100).round()}%',
        increasedValue: '${((volume + .05).clamp(0, 1) * 100).round()}%',
        decreasedValue: '${((volume - .05).clamp(0, 1) * 100).round()}%',
        excludeSemantics: true,
        onIncrease: () => change(volume + .05),
        onDecrease: () => change(volume - .05),
        child: LayoutBuilder(
          builder: (context, box) {
            void adjust(Offset point) => change((point.dx / box.maxWidth).clamp(0.0, 1.0));
            return MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) => adjust(d.localPosition),
                onHorizontalDragUpdate: (d) => adjust(d.localPosition),
                child: SizedBox(
                  height: 36,
                  child: Center(
                    child: LinearProgressIndicator(
                      value: volume,
                      color: Colors.white,
                      backgroundColor: Colors.white30,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      );
}
