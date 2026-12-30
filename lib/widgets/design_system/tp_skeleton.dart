import 'dart:async';

import 'package:flutter/material.dart';

import '../../theme/tp_colors.dart';
import '../../theme/tp_density.dart';
import '../../theme/tp_tokens.dart';
import '../../utils/adaptive_motion.dart';
import '../../utils/motion.dart';
import 'tp_card.dart';

/// Shared single-ticker shimmer clock for descendant [TpSkeleton] blocks.
///
/// Wrapping a loading section or page in [TpSkeletonScope] drives every
/// skeleton bone from one synchronized [AnimationController] instead of
/// allocating a ticker per placeholder, and pauses automatically when
/// `MediaQuery.disableAnimations` is enabled.
class TpSkeletonScope extends StatefulWidget {
  const TpSkeletonScope({super.key, required this.child});

  final Widget child;

  static Animation<double>? maybeAnimationOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<_TpSkeletonScopeInherited>()
        ?.animation;
  }

  @override
  State<TpSkeletonScope> createState() => _TpSkeletonScopeState();
}

class _TpSkeletonScopeState extends State<TpSkeletonScope>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.stop();
      _controller.value = 0;
    } else if (!_controller.isAnimating) {
      unawaited(_controller.repeat());
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _TpSkeletonScopeInherited(
      animation: _controller,
      child: widget.child,
    );
  }
}

class _TpSkeletonScopeInherited extends InheritedWidget {
  const _TpSkeletonScopeInherited({
    required this.animation,
    required super.child,
  });

  final Animation<double> animation;

  @override
  bool updateShouldNotify(covariant _TpSkeletonScopeInherited oldWidget) =>
      oldWidget.animation != animation;
}

/// Ensures descendant [TpSkeleton] bones share a single shimmer ticker when
/// no ancestor [TpSkeletonScope] is already mounted.
class TpEnsureSkeletonScope extends StatelessWidget {
  const TpEnsureSkeletonScope({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (TpSkeletonScope.maybeAnimationOf(context) != null) {
      return child;
    }
    return TpSkeletonScope(child: child);
  }
}

/// Smooth 200 ms fade transition between a component-matched [skeleton]
/// placeholder and the real loaded [child].
///
/// Only show skeletons for initial empty loads whose skeleton layout matches
/// the loaded component 1:1; keep existing cached content visible during
/// background/pull-to-refresh updates.
class TpSkeletonTransition extends StatelessWidget {
  const TpSkeletonTransition({
    super.key,
    required this.loading,
    required this.skeleton,
    required this.child,
    this.semanticLabel = '加载中',
  });

  final bool loading;
  final Widget skeleton;
  final Widget child;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final Duration duration = appAnimationDuration(context, TgMotion.short);
    final Widget body = loading
        ? Semantics(
            key: const ValueKey<String>('tp-skeleton-loading'),
            label: semanticLabel,
            child: ExcludeSemantics(
              child: TpEnsureSkeletonScope(child: skeleton),
            ),
          )
        : KeyedSubtree(
            key: const ValueKey<String>('tp-skeleton-loaded'),
            child: child,
          );

    if (duration == Duration.zero) {
      return body;
    }
    return AnimatedSwitcher(
      duration: duration,
      switchInCurve: TgMotion.easeOutQuint,
      switchOutCurve: Curves.easeOutCubic,
      layoutBuilder: (Widget? currentChild, List<Widget> previousChildren) {
        return Stack(
          alignment: Alignment.topCenter,
          children: <Widget>[
            ...previousChildren,
            if (currentChild != null) currentChild,
          ],
        );
      },
      child: body,
    );
  }
}

/// Pure-Dart Telegram-style shimmer skeleton primitive respecting
/// reduced-motion settings and automatically sharing an ancestor
/// [TpSkeletonScope] ticker.
///
/// Use [TpSkeleton] directly (together with [TpSkeletonText] and per-component
/// skeletons such as `TpCellSkeleton`, `TpAccentRowSkeleton`,
/// `TpProgressRowSkeleton`, `TpBannerSkeleton`, `TpAvatarSkeleton`,
/// `TpCampusCardStripSkeleton`, etc.) to build skeletons that match the exact
/// geometry of the loaded UI without layout shift.
class TpSkeleton extends StatefulWidget {
  const TpSkeleton({
    super.key,
    this.width,
    this.height = 14,
    this.borderRadius = TpTokens.radiusS,
    this.isCircle = false,
    this.margin,
    this.baseColor,
    this.highlightColor,
  });

  const TpSkeleton.circle({
    super.key,
    required double size,
    this.margin,
    this.baseColor,
    this.highlightColor,
  }) : width = size,
       height = size,
       borderRadius = 0,
       isCircle = true;

  const TpSkeleton.pill({
    super.key,
    required this.width,
    this.height = 20,
    this.margin,
    this.baseColor,
    this.highlightColor,
  }) : borderRadius = TpTokens.radiusPill,
       isCircle = false;

  final double? width;
  final double height;
  final double borderRadius;
  final bool isCircle;
  final EdgeInsetsGeometry? margin;
  final Color? baseColor;
  final Color? highlightColor;

  @override
  State<TpSkeleton> createState() => _TpSkeletonState();
}

class _TpSkeletonState extends State<TpSkeleton>
    with SingleTickerProviderStateMixin {
  AnimationController? _localController;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final Animation<double>? shared = TpSkeletonScope.maybeAnimationOf(context);
    final bool reduced = MediaQuery.disableAnimationsOf(context);
    if (shared != null) {
      _localController?.dispose();
      _localController = null;
      return;
    }
    _localController ??= AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
    if (reduced) {
      _localController!.stop();
      _localController!.value = 0;
    } else if (!_localController!.isAnimating) {
      unawaited(_localController!.repeat());
    }
  }

  @override
  void dispose() {
    _localController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final bool reduced = MediaQuery.disableAnimationsOf(context);
    final Animation<double>? anim =
        TpSkeletonScope.maybeAnimationOf(context) ?? _localController;
    final double? resolvedWidth =
        widget.isCircle ? (widget.width ?? widget.height) : widget.width;
    final BorderRadius? radius =
        widget.isCircle ? null : BorderRadius.circular(widget.borderRadius);
    final BoxShape shape =
        widget.isCircle ? BoxShape.circle : BoxShape.rectangle;

    // Maintain clear, soft contrast on both card `surface` and page `canvas`
    // in Light and Dark/AMOLED themes.
    final Color base = widget.baseColor ??
        (colors.isDark
            ? Color.lerp(colors.surfaceSubtle, colors.surfacePressed, 0.45)!
            : Color.lerp(colors.surfacePressed, colors.textMuted, 0.16)!);
    final Color highlight = widget.highlightColor ??
        (colors.isDark
            ? Color.lerp(colors.surfacePressed, Colors.white, 0.12)!
            : Color.lerp(base, Colors.white, 0.64)!);

    final Widget box = reduced || anim == null
        ? Container(
            width: resolvedWidth,
            height: widget.height,
            decoration: BoxDecoration(
              color: base,
              shape: shape,
              borderRadius: radius,
            ),
          )
        : AnimatedBuilder(
            animation: anim,
            builder: (BuildContext context, Widget? _) {
              final double sweep = -1.3 + anim.value * 3.6;
              return Container(
                width: resolvedWidth,
                height: widget.height,
                decoration: BoxDecoration(
                  shape: shape,
                  borderRadius: radius,
                  gradient: LinearGradient(
                    begin: Alignment(sweep - 0.85, -0.25),
                    end: Alignment(sweep + 0.85, 0.25),
                    colors: <Color>[base, highlight, base],
                    stops: const <double>[0.15, 0.5, 0.85],
                  ),
                ),
              );
            },
          );

    if (widget.margin == null) return box;
    return Padding(padding: widget.margin!, child: box);
  }
}

/// Line-height-accurate text placeholder bone.
///
/// Reserves the exact vertical box height (`fontSize * height`) of the real
/// [TextStyle] it stands in for while rendering a slightly slimmer rounded bar
/// centered inside that line box, preventing vertical layout jump when real
/// text arrives.
class TpSkeletonText extends StatelessWidget {
  const TpSkeletonText({
    super.key,
    this.style,
    this.fontSize,
    this.lineHeight,
    this.width,
    this.widthFactor,
    this.lines = 1,
    this.lastLineWidthFactor = 0.62,
    this.alignment = Alignment.centerLeft,
    this.baseColor,
    this.highlightColor,
  }) : assert(lines >= 1);

  final TextStyle? style;
  final double? fontSize;
  final double? lineHeight;
  final double? width;
  final double? widthFactor;
  final int lines;
  final double lastLineWidthFactor;
  final AlignmentGeometry alignment;
  final Color? baseColor;
  final Color? highlightColor;

  @override
  Widget build(BuildContext context) {
    final double resolvedFontSize = fontSize ?? style?.fontSize ?? 14;
    final double resolvedLineMultiplier = lineHeight ?? style?.height ?? 1.35;
    final double textScale =
        MediaQuery.textScalerOf(context).scale(resolvedFontSize) /
        resolvedFontSize;
    final double lineBoxHeight =
        resolvedFontSize * resolvedLineMultiplier * textScale;
    final double boneHeight =
        (resolvedFontSize * 0.82 * textScale).clamp(8.0, lineBoxHeight);
    final double boneRadius = (boneHeight * 0.36).clamp(3.0, TpTokens.radiusS);

    Widget buildLine(double? factor) {
      final Widget bar = TpSkeleton(
        width: width ?? (factor != null ? double.infinity : null),
        height: boneHeight,
        borderRadius: boneRadius,
        baseColor: baseColor,
        highlightColor: highlightColor,
      );
      final Widget sizedBar = factor != null && width == null
          ? Align(
              alignment: alignment,
              child: FractionallySizedBox(widthFactor: factor, child: bar),
            )
          : Align(alignment: alignment, child: bar);
      return SizedBox(height: lineBoxHeight, child: sizedBar);
    }

    if (lines == 1) {
      return buildLine(widthFactor);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (var i = 0; i < lines; i++)
          buildLine(
            i == lines - 1 ? lastLineWidthFactor : (widthFactor ?? 1.0),
          ),
      ],
    );
  }
}

/// Legacy card skeleton primitive preserved for existing card-list callers.
///
/// Prefer dedicated component-matched skeletons (`TpCellSkeleton`,
/// `TpAccentRowSkeleton`, `TpProgressRowSkeleton`, etc.) or custom skeletons
/// mirroring the exact loaded widget layout.
class TpSkeletonCard extends StatelessWidget {
  const TpSkeletonCard({
    super.key,
    this.showLeadingAvatar = false,
    this.avatarSize = 36,
    this.lineCount = 2,
    this.showTrailingBadge = false,
    this.padding,
  });

  final bool showLeadingAvatar;
  final double avatarSize;
  final int lineCount;
  final bool showTrailingBadge;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final density = context.tpDensity;
    return TpEnsureSkeletonScope(
      child: TpCard(
        padding: padding ?? density.cardPadding,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (showLeadingAvatar) ...[
              TpSkeleton(
                width: avatarSize,
                height: avatarSize,
                borderRadius: TpTokens.radiusS,
              ),
              const SizedBox(width: TpTokens.space3),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: FractionallySizedBox(
                            widthFactor: 0.56,
                            child: TpSkeleton(
                              width: double.infinity,
                              height: 15,
                              borderRadius: TpTokens.radiusXs,
                            ),
                          ),
                        ),
                      ),
                      if (showTrailingBadge) ...[
                        const SizedBox(width: TpTokens.space2),
                        const TpSkeleton.pill(width: 52, height: 20),
                      ],
                    ],
                  ),
                  for (var i = 0; i < lineCount; i++) ...[
                    const SizedBox(height: TpTokens.space2),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: i == lineCount - 1 ? 0.65 : 0.92,
                        child: const TpSkeleton(
                          width: double.infinity,
                          height: 12,
                          borderRadius: TpTokens.radiusXs,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Legacy vertical list of [TpSkeletonCard] placeholders preserved for
/// existing callers.
class TpSkeletonList extends StatelessWidget {
  const TpSkeletonList({
    super.key,
    this.itemCount = 3,
    this.lineCount = 2,
    this.showLeadingAvatar = false,
    this.showTrailingBadge = false,
    this.scrollable = false,
    this.padding,
  });

  final int itemCount;
  final int lineCount;
  final bool showLeadingAvatar;
  final bool showTrailingBadge;
  final bool scrollable;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final density = context.tpDensity;
    if (scrollable) {
      return TpEnsureSkeletonScope(
        child: ListView.separated(
          padding: padding,
          itemCount: itemCount,
          separatorBuilder: (_, __) => SizedBox(height: density.sectionGap),
          itemBuilder: (_, __) => TpSkeletonCard(
            lineCount: lineCount,
            showLeadingAvatar: showLeadingAvatar,
            showTrailingBadge: showTrailingBadge,
          ),
        ),
      );
    }

    final column = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < itemCount; i++) ...[
          if (i > 0) SizedBox(height: density.sectionGap),
          TpSkeletonCard(
            lineCount: lineCount,
            showLeadingAvatar: showLeadingAvatar,
            showTrailingBadge: showTrailingBadge,
          ),
        ],
      ],
    );

    return TpEnsureSkeletonScope(
      child: padding == null ? column : Padding(padding: padding!, child: column),
    );
  }
}
