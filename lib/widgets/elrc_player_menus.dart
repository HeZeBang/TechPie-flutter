import 'package:flutter/material.dart';
import 'package:fvp/fvp.dart' show FVPControllerExtensions;
import 'package:video_player/video_player.dart';

import '../services/elrc_client.dart';
import '../services/elrc_settings.dart';
import '../theme/theme.dart';
import '../utils/platform.dart';
import 'design_system/design_system.dart';
import 'elrc_desktop_popover.dart';
import 'elrc_player_timeline.dart';

export 'elrc_speed_sheet.dart' show showElrcSpeed;

typedef CameraSelection = ({List<int> indices, String layout, String audio});

Future<CameraSelection?> showElrcCameras(
  BuildContext context,
  List<ElrcSource> sources,
  List<int> visible,
  ElrcSettings settings, {
  BuildContext? anchorContext,
  ValueChanged<CameraSelection>? onChanged,
}) {
  // Keep the complete order while previewing smaller layouts, so switching
  // back before applying restores the user's camera combinations.
  final order = {...visible, for (var i = 0; i < sources.length; i++) i}.toList();
  var layout = visible.length <= 1
      ? 'single'
      : settings.layout == 'grid'
          ? 'grid'
          : 'focus';
  var dual = visible.length == 2;
  int getCount() => layout == 'single'
      ? 1
      : (sources.length == 2 || (layout == 'focus' && dual))
          ? 2
          : 3;
  var audio = sources.any((source) => source.label == settings.audio) ? settings.audio : '';
  const layouts = {
    'single': '仅主画面',
    'focus': '主画面 + 预览',
    'grid': '同步平铺',
  };

  CameraSelection currentSelection() => (
        indices: order.take(getCount()).toList(),
        layout: layout == 'focus' && getCount() == 2 ? 'dual' : layout,
        audio: audio,
      );

  Widget buildContent(
    BuildContext context,
    StateSetter update, {
    required bool compact,
    required VoidCallback close,
  }) {
    final colors = context.tpColors;
    final live = compact && onChanged != null;
    void applyLive() {
      if (live) onChanged(currentSelection());
    }

    Widget pill(String label, bool selected, VoidCallback onPressed) => Semantics(
          selected: selected,
          child: TextButton(
            onPressed: onPressed,
            style: TextButton.styleFrom(
              minimumSize: Size(compact ? 40 : 48, compact ? 32 : 36),
              padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12),
              backgroundColor: selected ? colors.brand : colors.surfaceSubtle,
              foregroundColor: selected ? colors.onBrand : colors.textSecondary,
            ),
            child: Text(label, style: TextStyle(fontSize: compact ? 12.5 : 14)),
          ),
        );
    Widget title(String label) => Padding(
          padding: EdgeInsets.only(top: compact ? 10 : 12, bottom: compact ? 5 : 6),
          child: Text(
            label,
            style: compact
                ? TpTypography.badge(colors.textSecondary).copyWith(fontSize: 12)
                : Theme.of(context).textTheme.titleMedium,
          ),
        );
    Widget cameraChoice(int slot, int index) => pill(
          sources[index].label,
          order[slot] == index,
          () {
            update(() {
              final previous = order.indexOf(index);
              order[previous] = order[slot];
              order[slot] = index;
            });
            applyLive();
          },
        );
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (compact)
          Row(
            children: [
              Expanded(
                child: Text(
                  '机位与音源',
                  style: Theme.of(context)
                      .textTheme
                      .titleSmall
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              if (live)
                TextButton(
                  onPressed: close,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(44, 30),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: const Text('完成'),
                ),
            ],
          ),
        if (sources.length >= 2) ...[
          title('画面布局'),
          LayoutBuilder(
            builder: (context, box) {
              final stacked =
                  !compact && box.maxWidth < MediaQuery.textScalerOf(context).scale(13) * 21;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final entry in layouts.entries)
                    SizedBox(
                      width: stacked ? box.maxWidth : (box.maxWidth - 16) / 3,
                      child: _LayoutButton(
                        layout: entry.key,
                        label: entry.value,
                        selected: layout == entry.key,
                        dual: sources.length == 2 || (entry.key == 'focus' && dual),
                        onTap: () {
                          update(() => layout = entry.key);
                          applyLive();
                        },
                      ),
                    ),
                ],
              );
            },
          ),
          if (layout == 'focus' && sources.length > 2) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                pill('双画面', dual, () {
                  update(() => dual = true);
                  applyLive();
                }),
                pill('三画面', !dual, () {
                  update(() => dual = false);
                  applyLive();
                }),
              ],
            ),
          ],
        ],
        for (int slot = 0; slot < getCount(); slot++) ...[
          title(slot == 0 ? '主画面' : '画面 ${slot + 1}'),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (var i = 0; i < sources.length; i++) cameraChoice(slot, i),
            ],
          ),
        ],
        title('音源'),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            for (final label in {'', ...sources.map((s) => s.label)})
              pill(
                label.isEmpty ? '自动' : label,
                label == audio,
                () {
                  update(() => audio = label);
                  applyLive();
                },
              ),
          ],
        ),
        if (!live) ...[
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () => Navigator.pop<CameraSelection>(context, currentSelection()),
            child: const Text('应用'),
          ),
        ],
      ],
    );
    return body;
  }

  if (isDesktop()) {
    return showElrcAnchoredPopover<CameraSelection>(
      context: context,
      anchorContext: anchorContext,
      width: 340,
      maxHeight: 520,
      barrierLabel: '关闭机位与音源',
      builder: (popoverContext, close) => StatefulBuilder(
        builder: (context, update) => buildContent(
          context,
          update,
          compact: true,
          close: close,
        ),
      ),
    );
  }

  return showModalBottomSheet<CameraSelection>(
    context: context,
    showDragHandle: true,
    sheetAnimationStyle:
        MediaQuery.disableAnimationsOf(context) ? AnimationStyle.noAnimation : null,
    useSafeArea: true,
    isScrollControlled: true,
    constraints: BoxConstraints(maxWidth: 600, maxHeight: MediaQuery.sizeOf(context).height * .9),
    builder: (context) => StatefulBuilder(
      builder: (context, update) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
          child: buildContent(
            context,
            update,
            compact: false,
            close: () => Navigator.pop(context),
          ),
        ),
      ),
    ),
  );
}

class _LayoutButton extends StatelessWidget {
  const _LayoutButton({
    required this.layout,
    required this.label,
    required this.selected,
    required this.dual,
    required this.onTap,
  });
  final String layout;
  final String label;
  final bool selected;
  final bool dual;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final ink = selected ? colors.brandInk : colors.textSecondary;
    Widget pane({int flex = 1, bool main = false}) => Expanded(
          flex: flex,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(TpTokens.radiusBar),
              color: main ? ink : ink.withValues(alpha: .55),
            ),
          ),
        );
    return Semantics(
      selected: selected,
      button: true,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: TpCard(
        onTap: onTap,
        enablePressScale: !MediaQuery.disableAnimationsOf(context),
        color: selected ? colors.brandSoft : colors.surfaceSubtle,
        borderColor: selected ? colors.brandInk : colors.border,
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
        child: Column(
          children: [
            SizedBox(
              width: 60,
              height: 32,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 3,
                children: [
                  pane(flex: layout == 'focus' ? 2 : 1, main: true),
                  if (layout == 'focus')
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 3,
                        children: [pane(), if (!dual) pane()],
                      ),
                    ),
                  if (layout == 'grid') ...[pane(), if (!dual) pane()],
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                color: ink,
                fontWeight: selected ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ],
        ),
      ),
    );
  }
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
                      Flexible(
                        flex: 2,
                        child: Text(
                          entry.value,
                          textAlign: TextAlign.end,
                          style: const TextStyle(fontFeatures: TpTypography.tabularFigures),
                        ),
                      ),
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
        visualDensity: VisualDensity.standard,
        style: IconButton.styleFrom(
          padding: EdgeInsets.zero,
          minimumSize: const Size.square(32),
          maximumSize: const Size.square(32),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        icon: SizedBox.square(
          dimension: 24,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Transform.flip(flipX: forward, child: const Icon(TpIcons.reset, size: 24)),
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: SizedBox(
                  width: 13,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      '$seconds',
                      style: const TextStyle(
                        fontSize: 9.5,
                        fontFeatures: TpTypography.tabularFigures,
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
                  height: 32,
                  child: Center(
                    child: LinearProgressIndicator(
                      value: volume,
                      color: Colors.white,
                      backgroundColor: Colors.white30,
                      borderRadius: BorderRadius.circular(TpTokens.radiusBar),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      );
}
