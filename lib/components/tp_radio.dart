import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
import '../utils/motion.dart';
import 'tp_divider.dart';
import 'tp_hover.dart';
import 'tp_ripple.dart';

/// Telegram 12.4+ radio button: a 2 dp ring that animates into a brand ring
/// with an expanding center dot over [TgMotion.short] plus a tactile spring
/// bounce on press.
class TpRadio extends StatefulWidget {
  const TpRadio({
    super.key,
    required this.value,
    this.onChanged,
    this.enabled = true,
    this.showHover = true,
    this.size = 20,
    this.semanticLabel,
  });

  final bool value;

  /// Called with `true` when the user selects this radio. The group owns the
  /// exclusive selection state.
  final ValueChanged<bool>? onChanged;

  final bool enabled;

  /// Set false when embedded inside a row that already paints its own hover
  /// surface (e.g. [TpRadioGroup]).
  final bool showHover;

  final double size;
  final String? semanticLabel;

  @override
  State<TpRadio> createState() => _TpRadioState();
}

class _TpRadioState extends State<TpRadio> with TickerProviderStateMixin {
  late final AnimationController _progress = AnimationController(
    vsync: this,
    duration: TgMotion.short,
    value: widget.value ? 1 : 0,
  );
  late final AnimationController _scale = AnimationController(
    vsync: this,
    duration: TgMotion.fast,
    lowerBound: 0.90,
    upperBound: 1.0,
    value: 1,
  );

  bool get _reduceMotion =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  bool get _interactive => widget.enabled && widget.onChanged != null;

  @override
  void didUpdateWidget(covariant TpRadio oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) {
      final double target = widget.value ? 1 : 0;
      if (_reduceMotion) {
        _progress.value = target;
      } else {
        unawaited(
          _progress.animateTo(target, curve: TgMotion.easeOutQuint),
        );
      }
    }
  }

  @override
  void dispose() {
    _progress.dispose();
    _scale.dispose();
    super.dispose();
  }

  void _pressDown(PointerDownEvent event) {
    if (!_interactive || _reduceMotion) return;
    if (event.kind == PointerDeviceKind.mouse &&
        event.buttons != kPrimaryMouseButton) {
      return;
    }
    unawaited(
      _scale.animateTo(
        0.95,
        duration: const Duration(milliseconds: 90),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  void _pressUp([PointerEvent? _]) {
    if (_reduceMotion) {
      _scale.value = 1;
      return;
    }
    unawaited(
      _scale.animateTo(1, duration: TgMotion.fast, curve: TgMotion.easeOutQuint),
    );
  }

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;

    final Widget indicator = Padding(
      padding: const EdgeInsets.all(6),
      child: Opacity(
        opacity: widget.enabled ? 1 : 0.45,
        child: AnimatedBuilder(
          animation: Listenable.merge(<Listenable>[_progress, _scale]),
          builder: (BuildContext context, Widget? _) {
            final Widget painted = CustomPaint(
              size: Size.square(widget.size),
              painter: _TpRadioPainter(
                progress: _progress.value,
                activeColor: colors.brand,
                restColor: colors.textMuted,
              ),
            );
            final double s = _scale.value;
            return (s - 1).abs() > 1e-4
                ? Transform.scale(scale: s, child: painted)
                : painted;
          },
        ),
      ),
    );

    final Widget body = widget.showHover
        ? TpHover(
            enabled: widget.enabled,
            overlayBehind: true,
            color: colors.textPrimary,
            alpha: 0.08,
            borderRadius: BorderRadius.circular(widget.size * 0.5 + 6),
            child: indicator,
          )
        : indicator;

    return Semantics(
      container: true,
      inMutuallyExclusiveGroup: true,
      checked: widget.value,
      enabled: widget.enabled,
      label: widget.semanticLabel,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _interactive ? _pressDown : null,
        onPointerUp: _interactive ? _pressUp : null,
        onPointerCancel: _interactive ? _pressUp : null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: _interactive && !widget.value
              ? () => widget.onChanged!(true)
              : null,
          child: body,
        ),
      ),
    );
  }
}

class _TpRadioPainter extends CustomPainter {
  const _TpRadioPainter({
    required this.progress,
    required this.activeColor,
    required this.restColor,
  });

  final double progress;
  final Color activeColor;
  final Color restColor;

  @override
  void paint(Canvas canvas, Size size) {
    final double t = progress.clamp(0.0, 1.0);
    final Offset center = size.center(Offset.zero);
    final double ringRadius = size.width / 2 - 1;

    canvas.drawCircle(
      center,
      ringRadius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = Color.lerp(restColor, activeColor, t)!,
    );

    final double dotRadius = (ringRadius - 3) * t;
    if (dotRadius > 0) {
      canvas.drawCircle(center, dotRadius, Paint()..color = activeColor);
    }
  }

  @override
  bool shouldRepaint(covariant _TpRadioPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.activeColor != activeColor ||
      oldDelegate.restColor != restColor;
}

@immutable
class TpRadioOption<T> {
  const TpRadioOption({
    required this.value,
    required this.label,
    this.subtitle,
    this.enabled = true,
  });

  final T value;
  final String label;
  final String? subtitle;
  final bool enabled;
}

/// Exclusive radio list: one row per option, the radio leads, and the whole
/// row shares a single [TpRipple] surface without double-hover stacking.
class TpRadioGroup<T> extends StatelessWidget {
  const TpRadioGroup({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
    this.title,
    this.semanticLabel,
  });

  final List<TpRadioOption<T>> options;
  final T value;
  final ValueChanged<T> onChanged;
  final String? title;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    return Semantics(
      container: true,
      label: semanticLabel ?? title,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (title != null)
            Padding(
              padding: const EdgeInsets.only(bottom: TpTokens.space1),
              child: Text(title!, style: TpTypography.itemMeta(colors)),
            ),
          for (var index = 0; index < options.length; index++)
            _row(context, options[index], index == options.length - 1),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, TpRadioOption<T> option, bool last) {
    final TpColors colors = context.tpColors;
    final bool selected = option.value == value;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        TpRipple(
          onTap: option.enabled ? () => onChanged(option.value) : null,
          pressedScale: 1,
          rippleAlpha: 0.08,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: TpTokens.space2),
            child: Row(
              children: <Widget>[
                TpRadio(
                  value: selected,
                  enabled: option.enabled,
                  showHover: false,
                  onChanged: (bool value) {
                    if (value) onChanged(option.value);
                  },
                ),
                const SizedBox(width: TpTokens.space2),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        option.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TpTypography.itemTitle(colors).copyWith(
                          color: option.enabled
                              ? colors.textPrimary
                              : colors.textMuted,
                        ),
                      ),
                      if (option.subtitle != null)
                        Text(
                          option.subtitle!,
                          style: TpTypography.itemMeta(colors),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (!last) const TpDivider(indent: TpTokens.space3 + 32),
      ],
    );
  }
}
