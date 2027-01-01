import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../components/components.dart';
import '../services/elrc_settings.dart';
import '../theme/theme.dart';
import '../utils/haptics.dart';
import '../utils/platform.dart';
import 'elrc_desktop_popover.dart';

Future<void> showElrcSpeed(
  BuildContext context,
  ElrcSettings settings, {
  BuildContext? anchorContext,
}) {
  if (isDesktop()) {
    return showElrcAnchoredPopover<void>(
      context: context,
      anchorContext: anchorContext,
      width: 288,
      barrierLabel: '关闭播放倍速',
      builder: (_, __) => _DesktopSpeedPopover(settings),
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    showDragHandle: true,
    isScrollControlled: true,
    constraints: const BoxConstraints(maxWidth: 560),
    sheetAnimationStyle:
        MediaQuery.disableAnimationsOf(context) ? AnimationStyle.noAnimation : null,
    builder: (_) => _SpeedSheet(settings),
  );
}

class _DesktopSpeedPopover extends StatelessWidget {
  const _DesktopSpeedPopover(this.settings);
  final ElrcSettings settings;

  static const _figures = TextStyle(fontFeatures: TpTypography.tabularFigures);
  static const _presets = <double>[.75, 1, 1.25, 1.5, 2, 2.5, 3];

  String _format(double rate) => '${rate.toStringAsFixed(rate % 1 == 0 ? 1 : 2)}×';

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final current = settings.speed;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '播放倍速',
                    style: Theme.of(context)
                        .textTheme
                        .titleSmall
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                Text(
                  _format(current),
                  style: _figures.copyWith(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: colors.brandInk,
                  ),
                ),
              ],
            ),
            const SizedBox(height: TpTokens.space2),
            Row(
              spacing: TpTokens.space1,
              children: [
                TpIconButton(
                  tooltip: '减速 0.05×',
                  size: 32,
                  iconSize: 16,
                  icon: TpIcons.minus,
                  onPressed: current <= 0.5
                      ? null
                      : () => settings.speed = (current - 0.05).clamp(0.5, 3.0),
                ),
                Expanded(
                  child: TpSlider(
                    value: current,
                    min: 0.5,
                    max: 3.0,
                    divisions: 50,
                    semanticLabel: '播放倍速',
                    onChanged: (value) => settings.speed = value,
                  ),
                ),
                TpIconButton(
                  tooltip: '加速 0.05×',
                  size: 32,
                  iconSize: 16,
                  icon: TpIcons.add,
                  onPressed: current >= 3.0
                      ? null
                      : () => settings.speed = (current + 0.05).clamp(0.5, 3.0),
                ),
              ],
            ),
            const SizedBox(height: TpTokens.space2),
            Wrap(
              spacing: TpTokens.space1,
              runSpacing: TpTokens.space1,
              children: [
                for (final rate in _presets)
                  Semantics(
                    selected: (current - rate).abs() < 0.001,
                    child: SizedBox(
                      width: 60,
                      child: TextButton(
                        onPressed: () => settings.speed = rate,
                        style: TextButton.styleFrom(
                          minimumSize: const Size(0, 32),
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          backgroundColor: (current - rate).abs() < 0.001
                              ? colors.brand
                              : colors.surfaceSubtle,
                          foregroundColor: (current - rate).abs() < 0.001
                              ? colors.onBrand
                              : colors.textSecondary,
                        ),
                        child: Text(
                          '${rate == rate.roundToDouble() ? rate.toInt() : rate}×',
                          style: _figures.copyWith(fontSize: 12.5),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _SpeedSheet extends StatefulWidget {
  const _SpeedSheet(this.settings);
  final ElrcSettings settings;

  @override
  State<_SpeedSheet> createState() => _SpeedSheetState();
}

class _SpeedSheetState extends State<_SpeedSheet> {
  static const _spacing = 12.0;
  static const _figures = TextStyle(fontFeatures: TpTypography.tabularFigures);
  late int tick = (widget.settings.speed * 20).round();
  double position = 0;
  bool dragging = false;
  bool focused = false;

  String label(int value) => '${(value / 20).toStringAsFixed(2)}×';

  void select(int target, {bool preview = false}) {
    final next = target.clamp(10, 60);
    final settings = widget.settings;
    if (preview && settings.gestures && settings.haptics) {
      // Fast drags can cross a major mark between pointer samples.
      final direction = (next - tick).sign;
      for (var i = tick; i != next; i += direction) {
        if ((i + direction) % 5 == 0) unawaited(AppHaptics.play(AppHaptics.selection));
      }
    }
    setState(() {
      tick = next;
      dragging = preview;
    });
    if (!preview) settings.speed = next / 20;
  }

  Widget ruler(BuildContext context) {
    final colors = context.tpColors;
    final scaler = MediaQuery.textScalerOf(context);
    final spacing = _spacing * (scaler.scale(12) / 18).clamp(1, 3);
    return Semantics(
      label: '播放倍速',
      slider: true,
      value: label(tick),
      excludeSemantics: true,
      onIncrease: tick == 60 ? null : () => select(tick + 1),
      increasedValue: tick == 60 ? null : label(tick + 1),
      onDecrease: tick == 10 ? null : () => select(tick - 1),
      decreasedValue: tick == 10 ? null : label(tick - 1),
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () => select(tick - 1),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () => select(tick + 1),
        },
        child: Focus(
          onFocusChange: (value) => setState(() => focused = value),
          child: MouseRegion(
            cursor: SystemMouseCursors.resizeLeftRight,
            child: LayoutBuilder(
              builder: (context, box) {
                final center = box.maxWidth / 2;
                return GestureDetector(
                  key: const ValueKey('elrc-speed-ruler'),
                  behavior: HitTestBehavior.opaque,
                  dragStartBehavior: DragStartBehavior.down,
                  onHorizontalDragStart: (_) => position = tick.toDouble(),
                  onHorizontalDragUpdate: (event) {
                    position = (position - event.delta.dx / spacing).clamp(10.0, 60.0);
                    select(position.round(), preview: true);
                  },
                  onHorizontalDragEnd: (_) => select(tick),
                  onHorizontalDragCancel: () {
                    if (dragging) select((widget.settings.speed * 20).round());
                  },
                  onTapUp: (event) =>
                      select(tick + ((event.localPosition.dx - center) / spacing).round()),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.surfaceSubtle,
                      borderRadius: BorderRadius.circular(TpTokens.radiusM),
                      border: focused ? Border.all(color: colors.brand) : null,
                    ),
                    child: SizedBox(
                      height: 56 + scaler.scale(18),
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(end: tick.toDouble()),
                        curve: Curves.easeOut,
                        duration: dragging || MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 180),
                        builder: (_, current, __) => Stack(
                          children: [
                            for (var i = 10; i <= 60; i++)
                              if (((i - current) * spacing).abs() <= center + 3 * spacing)
                                Positioned(
                                  left: center + (i - current - 3) * spacing,
                                  width: 6 * spacing,
                                  bottom: 10,
                                  child: Column(
                                    children: [
                                      if (i % 10 == 0)
                                        Text(
                                          (i / 20).toStringAsFixed(1),
                                          style: _figures.copyWith(
                                            color: colors.textSecondary,
                                            fontSize: 12,
                                          ),
                                        ),
                                      Container(
                                        width: i % 5 == 0 ? 2 : 1,
                                        height: i % 10 == 0
                                            ? 30
                                            : i % 5 == 0
                                                ? 22
                                                : 12,
                                        color: i % 5 == 0 ? colors.textSecondary : colors.textMuted,
                                      ),
                                    ],
                                  ),
                                ),
                            Positioned(
                              left: center - 1.5,
                              bottom: 6,
                              child: Container(width: 3, height: 38, color: colors.brand),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('播放倍速', style: Theme.of(context).textTheme.titleLarge),
                ExcludeSemantics(
                  child: Text(
                    label(tick),
                    style: _figures.copyWith(
                      fontSize: 32,
                      fontWeight: FontWeight.bold,
                      color: colors.brandInk,
                    ),
                  ),
                ),
              ],
            ),
            Text('左右滑动刻度尺，或点击常用档位', style: TpTypography.itemMeta(colors)),
            const SizedBox(height: 12),
            ruler(context),
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final rate in const <double>[.75, 1, 1.25, 1.5, 2, 2.5])
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: Semantics(
                        selected: rate == tick / 20,
                        child: TextButton(
                          onPressed: () => select((rate * 20).round()),
                          style: TextButton.styleFrom(
                            minimumSize: const Size(48, 36),
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            foregroundColor:
                                rate == tick / 20 ? colors.onBrand : colors.textSecondary,
                            backgroundColor:
                                rate == tick / 20 ? colors.brand : colors.surfaceSubtle,
                          ),
                          child: Text('$rate×', style: _figures),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(onPressed: () => Navigator.pop(context), child: const Text('完成')),
            ),
          ],
        ),
      ),
    );
  }
}
