import 'dart:math' as math;
import 'dart:ui' as ui show DisplayFeatureType, ImageFilter, TileMode, lerpDouble;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
import '../utils/motion.dart';
import '../utils/platform.dart';
import '../widgets/design_system/tp_skeleton.dart';
import 'tp_avatar.dart';

/// Top screen cutout classification driving [TpProfileAbsorptionOverlay]'s
/// magnetic absorption target.
enum TpCutoutKind {
  /// Pill-shaped Dynamic Island (e.g. modern iPhones, ~59 dp top safe area).
  dynamicIsland,

  /// Circular / small camera punch-hole or notch along the top status bar.
  punchHole,

  /// Flat screen or desktop window with no top camera cutout — absorbs cleanly
  /// into the top viewport edge.
  topEdge,
}

/// Resolved physical target for Telegram-style profile avatar absorption.
@immutable
class TpCutoutTarget {
  const TpCutoutTarget({
    required this.kind,
    required this.anchor,
    required this.width,
    required this.height,
  });

  final TpCutoutKind kind;

  /// Center point in local scaffold coordinates where the shrinking, blurring
  /// avatar is magnetically drawn into.
  final Offset anchor;
  final double width;
  final double height;

  bool get hasCameraCutout => kind != TpCutoutKind.topEdge;

  /// Detects whether the current screen has a top camera punch-hole / Dynamic
  /// Island or is a flat top edge.
  ///
  /// Resolution priority:
  /// 1. Exact hardware `DisplayFeatureType.cutout` bounds near the top edge
  ///    from `MediaQuery.displayFeaturesOf(context)` (supports centered,
  ///    left-corner, and right-corner punch-holes).
  /// 2. On mobile platforms without populated `displayFeatures`, infers
  ///    Dynamic Island (`viewPadding.top >= 50`) or centered punch-hole / notch
  ///    (`viewPadding.top >= 30`).
  /// 3. Falls back to [TpCutoutKind.topEdge] on flat screens and desktop.
  static TpCutoutTarget detect(
    BuildContext context, {
    double? viewportWidth,
  }) {
    final MediaQueryData media = MediaQuery.of(context);
    final double width = viewportWidth ?? media.size.width;
    final double statusTop = math.max(media.padding.top, media.viewPadding.top);

    for (final feature in media.displayFeatures) {
      if (feature.type != ui.DisplayFeatureType.cutout) continue;
      final Rect bounds = feature.bounds;
      if (bounds.isEmpty) continue;
      // Only consider top-edge camera cutouts, ignoring side/bottom cutouts.
      if (bounds.top <= statusTop + 16 && bounds.bottom <= statusTop + 44) {
        final bool isPill = bounds.width > bounds.height * 1.7;
        return TpCutoutTarget(
          kind: isPill ? TpCutoutKind.dynamicIsland : TpCutoutKind.punchHole,
          anchor: Offset(
            bounds.center.dx.clamp(20.0, math.max(20.0, width - 20.0)),
            bounds.center.dy,
          ),
          width: bounds.width,
          height: bounds.height,
        );
      }
    }

    if (!isDesktop()) {
      if (statusTop >= 50) {
        // iOS Dynamic Island sits ~11 dp below the top edge (~36 dp tall).
        return TpCutoutTarget(
          kind: TpCutoutKind.dynamicIsland,
          anchor: Offset(width / 2, 29.0),
          width: 120,
          height: 36,
        );
      }
      if (statusTop >= 30) {
        // Centered punch-hole / notch in the status bar band.
        return TpCutoutTarget(
          kind: TpCutoutKind.punchHole,
          anchor: Offset(width / 2, statusTop * 0.50),
          width: 26,
          height: 26,
        );
      }
    }

    return TpCutoutTarget(
      kind: TpCutoutKind.topEdge,
      anchor: Offset(width / 2, 0),
      width: 44,
      height: 0,
    );
  }
}

/// Telegram-style magnetic scroll-snap physics for [TpProfileHeader] pages.
///
/// Prevents the scroll view from resting awkwardly in the half-collapsed range
/// `(0, snapExtent)`: when the user releases a drag whose ballistic projection
/// would stop inside that intermediate zone, smoothly springs either back to
/// `0.0` (fully expanded centered hero) or forward to [snapExtent] (collapsed
/// & docked two-line AppBar header). Fast flicks past [snapExtent] continue
/// gliding into the content list uninterrupted.
class TpProfileSnapScrollPhysics extends ScrollPhysics {
  const TpProfileSnapScrollPhysics({
    required this.snapExtent,
    this.snapThreshold = 0.45,
    this.velocityThreshold = 180.0,
    super.parent,
  });

  final double snapExtent;
  final double snapThreshold;
  final double velocityThreshold;

  static final SpringDescription _snapSpring =
      SpringDescription.withDampingRatio(
        mass: 1.0,
        stiffness: 380.0,
        ratio: 0.92,
      );

  @override
  TpProfileSnapScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return TpProfileSnapScrollPhysics(
      snapExtent: snapExtent,
      snapThreshold: snapThreshold,
      velocityThreshold: velocityThreshold,
      parent: buildParent(ancestor),
    );
  }

  /// Estimates the resting offset of [simulation] without evaluating
  /// `double.infinity`, which can produce `NaN` on trigonometric spring curves.
  static double _estimateFinalX(Simulation simulation, double fallback) {
    double t = 0.0;
    for (int i = 0; i < 25; i++) {
      t += 0.1;
      if (simulation.isDone(t)) {
        final double x = simulation.x(t);
        return x.isFinite ? x : fallback;
      }
    }
    final double x = simulation.x(t);
    return x.isFinite ? x : fallback;
  }

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    if (snapExtent <= 0 || position.maxScrollExtent < snapExtent) {
      return super.createBallisticSimulation(position, velocity);
    }

    if (position.pixels < position.minScrollExtent ||
        position.pixels > position.maxScrollExtent) {
      return super.createBallisticSimulation(position, velocity);
    }

    final Tolerance tolerance = toleranceFor(position);
    final Simulation? natural = super.createBallisticSimulation(
      position,
      velocity,
    );
    final double projectedEnd = natural != null
        ? _estimateFinalX(natural, position.pixels)
        : position.pixels;

    final bool startsInZone =
        position.pixels > 0.5 && position.pixels < snapExtent - 0.5;
    final bool landsInZone =
        projectedEnd > 0.5 && projectedEnd < snapExtent - 0.5;

    if (!startsInZone && !landsInZone) {
      return natural;
    }

    // Let brisk downward scrolls glide right past the header into the list.
    if (velocity > velocityThreshold && projectedEnd >= snapExtent) {
      return natural;
    }

    final double target;
    if (velocity > velocityThreshold) {
      target = snapExtent;
    } else if (velocity < -velocityThreshold) {
      target = 0.0;
    } else {
      target = projectedEnd >= snapExtent * snapThreshold ? snapExtent : 0.0;
    }

    if ((target - position.pixels).abs() <= tolerance.distance &&
        velocity.abs() <= tolerance.velocity) {
      return null;
    }

    return ScrollSpringSimulation(
      _snapSpring,
      position.pixels,
      target,
      velocity,
      tolerance: tolerance,
    );
  }
}

/// Telegram-inspired centered profile hero separated from grouped setting cards.
///
/// Displays a large centered avatar (default `88 dp`), bold display name,
/// optional subtitle (e.g. `GeekPie Uni-Auth`), optional status badge (e.g.
/// `TpBadge(label: '在线')`), and optional CTA action (e.g. sign-in button when
/// signed out).
///
/// Pair with [TpProfileAbsorptionOverlay] above the scroll view and
/// [TpProfileSnapScrollPhysics] on the scroll view so scrolling up:
/// - Progressively blurs and magnetically absorbs the avatar into the detected
///   top camera punch-hole / Dynamic Island (or flat top edge);
/// - Glides both the display name and subtitle/badge smoothly from centered
///   hero into the top-left two-line AppBar title slot;
/// - Snaps cleanly to expanded (`0`) or collapsed (`snapExtent`) so users never
///   get stranded half-way.
class TpProfileHeader extends StatelessWidget {
  const TpProfileHeader({
    super.key,
    required this.title,
    this.avatarName = '',
    this.avatarImage,
    this.avatar,
    this.online = false,
    this.subtitle,
    this.badge,
    this.action,
    this.avatarSize = defaultAvatarSize,
    this.hideAvatarForOverlay = false,
    this.hideTitleForOverlay = false,
    this.scrollOffsetListenable,
    this.collapseDistance = defaultCollapseDistance,
    this.onAvatarTap,
    this.padding = const EdgeInsets.fromLTRB(
      TpTokens.pageHorizontalPadding,
      0,
      TpTokens.pageHorizontalPadding,
      TpTokens.space4,
    ),
  });

  static const double defaultAvatarSize = 88;
  static const double defaultCollapseDistance = 128;
  static const double titleTopGap = TpTokens.space3;
  static const double subRowTopGap = TpTokens.space1 + 2;

  /// Exact vertical height reserved for the 22 px hero title line so the
  /// in-flow placeholder and [TpProfileAbsorptionOverlay]'s gliding title share
  /// the exact same resting Y center across all text scale factors.
  static double heroTitleHeightOf(BuildContext context) {
    final double scaled = MediaQuery.textScalerOf(context).scale(22.0);
    return (scaled * 1.28).ceilToDouble();
  }

  /// Exact vertical height reserved for the subtitle + status badge row.
  static double heroSubtitleHeightOf(BuildContext context) {
    final double scaled = MediaQuery.textScalerOf(context).scale(13.5);
    return math.max(22.0, (scaled * 1.35).ceilToDouble());
  }

  final String title;
  final String avatarName;
  final ImageProvider? avatarImage;

  /// Optional custom avatar widget (e.g. `TpBrandMark` when signed out).
  final Widget? avatar;
  final bool online;
  final String? subtitle;
  final Widget? badge;
  final Widget? action;
  final double avatarSize;

  /// When `true`, reserves the exact avatar slot in-flow while
  /// [TpProfileAbsorptionOverlay] renders the floating absorbing avatar above
  /// the scroll view and top bar.
  final bool hideAvatarForOverlay;

  /// When `true`, reserves the exact hero title + subtitle/badge heights
  /// in-flow while [TpProfileAbsorptionOverlay] renders and glides the single
  /// two-line header from centered hero into the top-left AppBar position.
  final bool hideTitleForOverlay;

  /// Optional scroll offset listenable (used when rendering subtitle in-flow).
  final ValueListenable<double>? scrollOffsetListenable;
  final double collapseDistance;
  final VoidCallback? onAvatarTap;
  final EdgeInsets padding;

  /// Helper that renders the hero avatar circle identically for both in-flow
  /// and [TpProfileAbsorptionOverlay] rendering.
  static Widget buildAvatarCircle({
    required BuildContext context,
    required double size,
    required String avatarName,
    ImageProvider? avatarImage,
    Widget? customAvatar,
    bool online = false,
    double? onlineDotProgress,
    VoidCallback? onTap,
  }) {
    final TpColors colors = context.tpColors;
    if (customAvatar != null) {
      return SizedBox(
        width: size,
        height: size,
        child: Center(child: customAvatar),
      );
    }
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: colors.brand.withValues(alpha: colors.isDark ? 0.22 : 0.14),
            blurRadius: size * 0.26,
            offset: Offset(0, size * 0.08),
          ),
        ],
      ),
      child: TpAvatar(
        name: avatarName,
        size: size,
        image: avatarImage,
        online: online,
        onlineDotProgress: onlineDotProgress,
        onTap: onTap,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final double titleHeight = heroTitleHeightOf(context);
    final double subRowHeight = heroSubtitleHeightOf(context);
    final bool hasSubRow =
        (subtitle != null && subtitle!.isNotEmpty) || badge != null;

    final Widget avatarSlot = hideAvatarForOverlay
        ? SizedBox(width: avatarSize, height: avatarSize)
        : buildAvatarCircle(
            context: context,
            size: avatarSize,
            avatarName: avatarName.isEmpty ? title : avatarName,
            avatarImage: avatarImage,
            customAvatar: avatar,
            online: online,
            onTap: onAvatarTap,
          );

    final Widget titleSlot = hideTitleForOverlay
        ? SizedBox(height: titleHeight)
        : SizedBox(
            height: titleHeight,
            child: Center(
              child: Text(
                title,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TpTypography.pageTitle(colors).copyWith(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.4,
                ),
              ),
            ),
          );

    Widget buildSubRow(double opacity) {
      return Opacity(
        opacity: opacity,
        child: SizedBox(
          height: subRowHeight,
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                if (subtitle != null && subtitle!.isNotEmpty)
                  Flexible(
                    child: Text(
                      subtitle!,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TpTypography.itemMeta(colors).copyWith(
                        fontSize: 13.5,
                      ),
                    ),
                  ),
                if (subtitle != null && subtitle!.isNotEmpty && badge != null)
                  const SizedBox(width: TpTokens.space2),
                if (badge != null) badge!,
              ],
            ),
          ),
        ),
      );
    }

    final Widget? subRow = !hasSubRow
        ? null
        : hideTitleForOverlay
            ? SizedBox(height: subRowHeight)
            : (scrollOffsetListenable == null
                ? buildSubRow(1.0)
                : ValueListenableBuilder<double>(
                    valueListenable: scrollOffsetListenable!,
                    builder: (BuildContext context, double offset, Widget? _) {
                      final double t = (offset / (collapseDistance * 0.52))
                          .clamp(0.0, 1.0);
                      return buildSubRow((1.0 - t).clamp(0.0, 1.0));
                    },
                  ));

    return Padding(
      padding: padding,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          avatarSlot,
          const SizedBox(height: titleTopGap),
          titleSlot,
          if (subRow != null) ...<Widget>[
            const SizedBox(height: subRowTopGap),
            subRow,
          ],
          if (action != null) ...<Widget>[
            const SizedBox(height: TpTokens.space4),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 320),
              child: action!,
            ),
          ],
        ],
      ),
    );
  }
}

/// Floating Telegram-style absorption & two-line gliding-title overlay.
///
/// Mount inside a [Stack] above the scrollable page and [BlurredAppBar] so:
/// 1. As the user scrolls up, the centered avatar rises, progressively gains
///    Gaussian blur ([ui.ImageFilter.blur] with `TileMode.decal`), gently
///    stretches along the pull vector, and melts cleanly into the detected top
///    camera punch-hole / Dynamic Island — or into the top viewport edge on
///    flat screens (with zero opaque black connector).
/// 2. Simultaneously, [title] AND optional [subtitle] / [badge] (e.g.
///    `GeekPie Uni-Auth` + `在线`) glide smoothly together from centered below
///    the avatar into the top-left two-line AppBar title slot, remaining crisp
///    above the delayed frosted AppBar surface and clearing any trailing action
///    button via [dockedTitleRight].
class TpProfileAbsorptionOverlay extends StatelessWidget {
  const TpProfileAbsorptionOverlay({
    super.key,
    required this.scrollOffset,
    required this.restAvatarTop,
    required this.avatarName,
    this.title,
    this.subtitle,
    this.badge,
    this.avatarImage,
    this.customAvatar,
    this.online = false,
    this.avatarSize = TpProfileHeader.defaultAvatarSize,
    this.collapseDistance = TpProfileHeader.defaultCollapseDistance,
    this.dockedTitleCenterY,
    this.dockedTitleLeft,
    this.dockedTitleRight,
    this.cutoutOverride,
    this.onAvatarTap,
  });

  final ValueListenable<double> scrollOffset;

  /// Top `y` coordinate (in the overlay's local coordinate space) of the
  /// resting avatar when `scrollOffset == 0`.
  final double restAvatarTop;

  final String avatarName;

  /// Optional hero display name that glides from centered below the avatar up
  /// to the top-left of the AppBar as the page scrolls. Pair with
  /// `TpProfileHeader(hideTitleForOverlay: true)` so the title & subtitle exist
  /// only once in the widget tree.
  final String? title;

  /// Optional subtitle (e.g. `GeekPie Uni-Auth`) that glides right beneath
  /// [title] into the compact two-line AppBar header.
  final String? subtitle;

  /// Optional status badge (e.g. `TpBadge(label: '在线')`) paired beside
  /// [subtitle] and gently scaled down when docked inside the AppBar.
  final Widget? badge;
  final ImageProvider? avatarImage;
  final Widget? customAvatar;
  final bool online;
  final double avatarSize;
  final double collapseDistance;

  /// Vertical center of the docked top-left AppBar title block. Defaults to
  /// `statusTop + adaptiveTopBarHeight() / 2`.
  final double? dockedTitleCenterY;

  /// Left inset of the docked top-left AppBar title. Defaults to `56 dp` when
  /// the current route can pop (leaving room for a leading back button), or
  /// [TpTokens.pageHorizontalPadding] (`16 dp`) on root tabs.
  final double? dockedTitleLeft;

  /// Right inset of the docked AppBar title (e.g. `56 dp` when the AppBar has
  /// a trailing overflow `...` button).
  final double? dockedTitleRight;

  /// Optional explicit cutout target (for Gallery demos and deterministic
  /// widget tests). When `null`, uses [TpCutoutTarget.detect].
  final TpCutoutTarget? cutoutOverride;
  final VoidCallback? onAvatarTap;

  static const Key floatingAvatarKey = ValueKey<String>(
    'tp-profile-floating-avatar',
  );
  static const Key floatingTitleKey = ValueKey<String>(
    'tp-profile-floating-title',
  );
  static const Key floatingSubtitleKey = ValueKey<String>(
    'tp-profile-floating-subtitle',
  );
  static const Key absorptionAuraKey = ValueKey<String>(
    'tp-profile-absorption-aura',
  );

  /// Gaussian blur radius (`sigma`) applied to the avatar at normalized
  /// collapse progress [t] in `[0.0, 1.0]`. Exposed for deterministic testing.
  static double blurSigmaForProgress(double t, {bool reduceMotion = false}) {
    if (reduceMotion) return 0.0;
    final double clamped = t.clamp(0.0, 1.0);
    if (clamped <= 0.24) return 0.0;
    final double ramp = Curves.easeInQuad.transform((clamped - 0.24) / 0.76);
    return ramp * 12.0;
  }

  /// Bell-shaped soft magnetic pull strength peaking around `t = 0.64`.
  static double absorptionBell(double t) {
    if (t <= 0.28 || t >= 0.96) return 0.0;
    if (t < 0.64) {
      return Curves.easeOut.transform((t - 0.28) / 0.36);
    }
    return 1.0 - Curves.easeIn.transform((t - 0.64) / 0.32);
  }

  @override
  Widget build(BuildContext context) {
    final bool reduceMotion = MediaQuery.disableAnimationsOf(context);
    final TpColors colors = context.tpColors;
    final MediaQueryData media = MediaQuery.of(context);
    final double statusTop = math.max(media.padding.top, media.viewPadding.top);
    final bool canPop = ModalRoute.of(context)?.impliesAppBarDismissal ?? false;
    final double resolvedDockedCenterY =
        dockedTitleCenterY ?? (statusTop + adaptiveTopBarHeight() / 2);
    final double resolvedDockedLeft =
        dockedTitleLeft ?? (canPop ? 56.0 : TpTokens.pageHorizontalPadding);
    final double resolvedDockedRight =
        dockedTitleRight ?? TpTokens.pageHorizontalPadding;
    final double heroTitleHeight = TpProfileHeader.heroTitleHeightOf(context);
    final double heroSubHeight = TpProfileHeader.heroSubtitleHeightOf(context);
    final bool hasSubRow =
        (subtitle != null && subtitle!.isNotEmpty) || badge != null;

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double width = constraints.maxWidth;
        final TpCutoutTarget target =
            cutoutOverride ??
            TpCutoutTarget.detect(context, viewportWidth: width);
        final double restCenterY = restAvatarTop + avatarSize / 2;
        final double restTitleCenterY =
            restAvatarTop +
            avatarSize +
            TpProfileHeader.titleTopGap +
            heroTitleHeight / 2;
        final double restSubCenterY =
            restAvatarTop +
            avatarSize +
            TpProfileHeader.titleTopGap +
            heroTitleHeight +
            TpProfileHeader.subRowTopGap +
            heroSubHeight / 2;

        return ValueListenableBuilder<double>(
          valueListenable: scrollOffset,
          builder: (BuildContext context, double rawOffset, Widget? _) {
            final double t = (rawOffset / collapseDistance).clamp(0.0, 1.0);
            final bool showAvatar = t < 0.995;

            Widget? avatarLayer;
            if (showAvatar) {
              // Gentle elastic bloom on pull-down overscroll (disabled in Reduce Motion).
              final double overscroll = rawOffset < 0 && !reduceMotion
                  ? TgMotion.rubberBand((-rawOffset) / 220.0, limit: 0.14)
                  : 0.0;

              final double easedScaleT = Curves.easeInOutCubic.transform(t);
              final double endSize = switch (target.kind) {
                TpCutoutKind.dynamicIsland => 26.0,
                TpCutoutKind.punchHole => 20.0,
                TpCutoutKind.topEdge => 30.0,
              };
              final double currentSize =
                  ui.lerpDouble(avatarSize, endSize, easedScaleT)! *
                  (1.0 + overscroll);

              // Follow natural scroll initially, then curve magnetically into
              // the camera cutout / top edge as the avatar approaches it.
              final double naturalY = restCenterY - rawOffset;
              final double magnetT = Curves.easeInOutCubic.transform(
                ((t - 0.22) / 0.78).clamp(0.0, 1.0),
              );
              final double currentY = ui.lerpDouble(
                naturalY,
                target.anchor.dy,
                magnetT,
              )!;
              final double currentX = ui.lerpDouble(
                width / 2,
                target.anchor.dx,
                magnetT,
              )!;

              final double blurSigma = blurSigmaForProgress(
                t,
                reduceMotion: reduceMotion,
              );
              final double suctionBell =
                  reduceMotion ? 0.0 : absorptionBell(t);

              // Dissolve smoothly alongside increasing Gaussian blur.
              final double avatarOpacity = t <= 0.58
                  ? 1.0
                  : (1.0 - Curves.easeIn.transform((t - 0.58) / 0.42))
                      .clamp(0.0, 1.0);

              // Scroll-driven smooth scale + fade exit for the bottom-right
              // online dot so it dissolves 1:1 with user drag instead of popping.
              final double onlineDotProgress = online
                  ? (1.0 -
                          Curves.easeInOutCubic.transform(
                            (t / 0.30).clamp(0.0, 1.0),
                          ))
                      .clamp(0.0, 1.0)
                  : 0.0;
              Widget avatarVisual = KeyedSubtree(
                key: floatingAvatarKey,
                child: TpProfileHeader.buildAvatarCircle(
                  context: context,
                  size: currentSize,
                  avatarName: avatarName,
                  avatarImage: avatarImage,
                  customAvatar: customAvatar,
                  online: online,
                  onlineDotProgress: onlineDotProgress,
                  onTap: t < 0.1 ? onAvatarTap : null,
                ),
              );

              // Subtle directional stretch along the pull axis toward the
              // cutout/top edge while keeping the avatar upright.
              if (suctionBell > 0.01) {
                final double dx = target.anchor.dx - currentX;
                final double dy = target.anchor.dy - currentY;
                final double angle = (dx * dx + dy * dy) > 1.0
                    ? math.atan2(dy, dx) + math.pi / 2
                    : 0.0;
                final double sx = 1.0 - 0.09 * suctionBell;
                final double sy = 1.0 + 0.15 * suctionBell;
                final Matrix4 stretchMatrix = Matrix4.identity()
                  ..rotateZ(angle)
                  ..scaleByDouble(sx, sy, 1.0, 1.0)
                  ..rotateZ(-angle);
                avatarVisual = Transform(
                  alignment: Alignment.center,
                  transform: stretchMatrix,
                  child: avatarVisual,
                );
              }

              // Progressive Gaussian blur with generous decal padding so the
              // avatar feathers cleanly without boxy clip edges.
              const double blurPad = 28.0;
              final bool applyBlur = blurSigma > 0.05;
              if (applyBlur) {
                avatarVisual = ImageFiltered(
                  imageFilter: ui.ImageFilter.blur(
                    sigmaX: blurSigma,
                    sigmaY: blurSigma,
                    tileMode: ui.TileMode.decal,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(blurPad),
                    child: avatarVisual,
                  ),
                );
              }
              final double padOffset = applyBlur ? blurPad : 0.0;

              final Widget avatarStack = Stack(
                clipBehavior: Clip.none,
                children: <Widget>[
                  if (suctionBell > 0.01)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: CustomPaint(
                          key: absorptionAuraKey,
                          painter: _SoftAbsorptionAuraPainter(
                            target: target,
                            avatarCenter: Offset(currentX, currentY),
                            avatarRadius: currentSize / 2,
                            strength: suctionBell,
                            avatarTint: colors.brand,
                            edgeShadowTint: colors.textPrimary,
                            isDark: colors.isDark,
                          ),
                        ),
                      ),
                    ),
                  Positioned(
                    left: currentX - currentSize / 2 - padOffset,
                    top: currentY - currentSize / 2 - padOffset,
                    child: IgnorePointer(
                      ignoring: t >= 0.1 || onAvatarTap == null,
                      child: Opacity(
                        opacity: avatarOpacity,
                        child: avatarVisual,
                      ),
                    ),
                  ),
                ],
              );

              avatarLayer = target.hasCameraCutout
                  ? avatarStack
                  : ClipRect(child: avatarStack);
            }

            final double titleT = Curves.easeInOutCubic.transform(t);
            final double dockedTitleY = hasSubRow
                ? resolvedDockedCenterY - 8.5
                : resolvedDockedCenterY;
            final double dockedSubY = resolvedDockedCenterY + 10.5;

            Widget? titleLayer;
            if (title != null && title!.isNotEmpty) {
              final double naturalTitleY = restTitleCenterY - rawOffset;
              final double titleCenterY = rawOffset <= 0
                  ? naturalTitleY
                  : ui.lerpDouble(naturalTitleY, dockedTitleY, titleT)!;
              final double fontSize = ui.lerpDouble(
                22.0,
                hasSubRow ? 17.0 : 18.0,
                titleT,
              )!;
              final FontWeight fontWeight =
                  FontWeight.lerp(FontWeight.w700, FontWeight.w600, titleT)!;
              final double letterSpacing = ui.lerpDouble(-0.4, -0.2, titleT)!;

              titleLayer = Positioned.fill(
                child: IgnorePointer(
                  child: CustomSingleChildLayout(
                    delegate: _GlidingTitleLayoutDelegate(
                      progress: titleT,
                      centerY: titleCenterY,
                      dockedLeft: resolvedDockedLeft,
                      dockedRight: resolvedDockedRight,
                      restHorizontalPadding: TpTokens.pageHorizontalPadding,
                    ),
                    child: KeyedSubtree(
                      key: floatingTitleKey,
                      child: Text(
                        title!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TpTypography.pageTitle(colors).copyWith(
                          fontSize: fontSize,
                          fontWeight: fontWeight,
                          letterSpacing: letterSpacing,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }

            Widget? subLayer;
            if (hasSubRow && title != null && title!.isNotEmpty) {
              final double naturalSubY = restSubCenterY - rawOffset;
              final double subCenterY = rawOffset <= 0
                  ? naturalSubY
                  : ui.lerpDouble(naturalSubY, dockedSubY, titleT)!;
              final double subFontSize = ui.lerpDouble(13.5, 11.5, titleT)!;
              final double badgeScale = ui.lerpDouble(1.0, 0.84, titleT)!;
              final double badgeGap = ui.lerpDouble(
                TpTokens.space2,
                TpTokens.space1 + 2,
                titleT,
              )!;

              subLayer = Positioned.fill(
                child: IgnorePointer(
                  child: CustomSingleChildLayout(
                    delegate: _GlidingTitleLayoutDelegate(
                      progress: titleT,
                      centerY: subCenterY,
                      dockedLeft: resolvedDockedLeft,
                      dockedRight: resolvedDockedRight,
                      restHorizontalPadding: TpTokens.pageHorizontalPadding,
                    ),
                    child: KeyedSubtree(
                      key: floatingSubtitleKey,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: <Widget>[
                          if (subtitle != null && subtitle!.isNotEmpty)
                            Flexible(
                              child: Text(
                                subtitle!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TpTypography.itemMeta(colors).copyWith(
                                  fontSize: subFontSize,
                                ),
                              ),
                            ),
                          if (subtitle != null &&
                              subtitle!.isNotEmpty &&
                              badge != null)
                            SizedBox(width: badgeGap),
                          if (badge != null)
                            Transform.scale(
                              scale: badgeScale,
                              alignment: Alignment.centerLeft,
                              child: badge!,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }

            return Stack(
              clipBehavior: Clip.none,
              children: <Widget>[
                if (avatarLayer != null) avatarLayer,
                if (titleLayer != null) titleLayer,
                if (subLayer != null) subLayer,
              ],
            );
          },
        );
      },
    );
  }
}

/// Positions a gliding profile header row smoothly from horizontally centered
/// beneath the hero avatar (`progress == 0`) to left-aligned inside the AppBar
/// (`progress == 1`) using the child's actual laid-out width.
class _GlidingTitleLayoutDelegate extends SingleChildLayoutDelegate {
  const _GlidingTitleLayoutDelegate({
    required this.progress,
    required this.centerY,
    required this.dockedLeft,
    required this.dockedRight,
    required this.restHorizontalPadding,
  });

  final double progress;
  final double centerY;
  final double dockedLeft;
  final double dockedRight;
  final double restHorizontalPadding;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final double restMaxW = math.max(
      0.0,
      constraints.maxWidth - restHorizontalPadding * 2,
    );
    final double dockedMaxW = math.max(
      0.0,
      constraints.maxWidth - dockedLeft - dockedRight,
    );
    final double maxW = ui.lerpDouble(restMaxW, dockedMaxW, progress)!;
    return BoxConstraints(
      minWidth: 0,
      maxWidth: maxW,
      minHeight: 0,
      maxHeight: constraints.maxHeight,
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final double centeredX = math.max(
      restHorizontalPadding,
      (size.width - childSize.width) / 2,
    );
    final double x = ui.lerpDouble(centeredX, dockedLeft, progress)!;
    final double y = centerY - childSize.height / 2;
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(covariant _GlidingTitleLayoutDelegate oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.centerY != centerY ||
      oldDelegate.dockedLeft != dockedLeft ||
      oldDelegate.dockedRight != dockedRight ||
      oldDelegate.restHorizontalPadding != restHorizontalPadding;
}

/// Paints a softly Gaussian-blurred translucent absorption aura between the
/// rising avatar and the top camera cutout / top edge — avoiding any harsh
/// opaque black connector.
class _SoftAbsorptionAuraPainter extends CustomPainter {
  const _SoftAbsorptionAuraPainter({
    required this.target,
    required this.avatarCenter,
    required this.avatarRadius,
    required this.strength,
    required this.avatarTint,
    required this.edgeShadowTint,
    required this.isDark,
  });

  final TpCutoutTarget target;
  final Offset avatarCenter;
  final double avatarRadius;
  final double strength;
  final Color avatarTint;
  final Color edgeShadowTint;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final double dy = avatarCenter.dy - target.anchor.dy;
    if (dy <= 2 || dy > avatarRadius * 3.8 + 56) return;

    final double anchorHalfW = switch (target.kind) {
      TpCutoutKind.dynamicIsland =>
        math.min(target.width * 0.24, avatarRadius * 1.1),
      TpCutoutKind.punchHole =>
        math.min(target.width * 0.45, avatarRadius * 0.9),
      TpCutoutKind.topEdge => avatarRadius * 1.05,
    };
    final double anchorY = target.hasCameraCutout
        ? target.anchor.dy + target.height * 0.18
        : 0.0;
    final double avatarHalfW = avatarRadius * (0.78 + 0.12 * strength);
    final double midY = ui.lerpDouble(anchorY, avatarCenter.dy, 0.50)!;
    final double midX = ui.lerpDouble(target.anchor.dx, avatarCenter.dx, 0.5)!;
    final double waistHalfW =
        math.min(anchorHalfW, avatarHalfW) * (0.42 + 0.26 * strength);

    final Path path = Path()
      ..moveTo(target.anchor.dx - anchorHalfW, anchorY)
      ..cubicTo(
        target.anchor.dx - anchorHalfW * 0.78,
        ui.lerpDouble(anchorY, midY, 0.55)!,
        midX - waistHalfW,
        ui.lerpDouble(anchorY, midY, 0.86)!,
        avatarCenter.dx - avatarHalfW,
        avatarCenter.dy,
      )
      ..lineTo(avatarCenter.dx + avatarHalfW, avatarCenter.dy)
      ..cubicTo(
        midX + waistHalfW,
        ui.lerpDouble(anchorY, midY, 0.86)!,
        target.anchor.dx + anchorHalfW * 0.78,
        ui.lerpDouble(anchorY, midY, 0.55)!,
        target.anchor.dx + anchorHalfW,
        anchorY,
      )
      ..close();

    final Rect gradientBounds = Rect.fromPoints(
      Offset(target.anchor.dx, anchorY),
      avatarCenter,
    ).inflate(avatarRadius);

    final Color topColor = target.hasCameraCutout
        ? edgeShadowTint.withValues(alpha: (isDark ? 0.22 : 0.14) * strength)
        : avatarTint.withValues(alpha: 0.0);
    final Color bottomColor = avatarTint.withValues(
      alpha: (isDark ? 0.34 : 0.24) * strength,
    );

    final Paint paint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[topColor, bottomColor],
      ).createShader(gradientBounds)
      ..maskFilter = MaskFilter.blur(
        BlurStyle.normal,
        10.0 + 7.0 * strength,
      )
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _SoftAbsorptionAuraPainter oldDelegate) =>
      oldDelegate.avatarCenter != avatarCenter ||
      oldDelegate.avatarRadius != avatarRadius ||
      oldDelegate.strength != strength ||
      oldDelegate.avatarTint != avatarTint ||
      oldDelegate.edgeShadowTint != edgeShadowTint ||
      oldDelegate.isDark != isDark ||
      oldDelegate.target.anchor != target.anchor;
}

/// 1:1 skeleton placeholder matching [TpProfileHeader]'s exact centered avatar,
/// title, subtitle, and status badge heights.
class TpProfileHeaderSkeleton extends StatelessWidget {
  const TpProfileHeaderSkeleton({
    super.key,
    this.avatarSize = TpProfileHeader.defaultAvatarSize,
    this.hasSubtitle = true,
    this.hasBadge = true,
    this.padding = const EdgeInsets.fromLTRB(
      TpTokens.pageHorizontalPadding,
      0,
      TpTokens.pageHorizontalPadding,
      TpTokens.space4,
    ),
  });

  final double avatarSize;
  final bool hasSubtitle;
  final bool hasBadge;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final double titleHeight = TpProfileHeader.heroTitleHeightOf(context);
    final double subRowHeight = TpProfileHeader.heroSubtitleHeightOf(context);
    return TpEnsureSkeletonScope(
      child: Padding(
        padding: padding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            TpAvatarSkeleton(size: avatarSize),
            const SizedBox(height: TpProfileHeader.titleTopGap),
            SizedBox(
              height: titleHeight,
              child: Center(
                child: TpSkeletonText(
                  style: TpTypography.pageTitle(colors).copyWith(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                  ),
                  width: 112,
                  alignment: Alignment.center,
                ),
              ),
            ),
            if (hasSubtitle || hasBadge) ...<Widget>[
              const SizedBox(height: TpProfileHeader.subRowTopGap),
              SizedBox(
                height: subRowHeight,
                child: Center(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      if (hasSubtitle)
                        TpSkeletonText(
                          style: TpTypography.itemMeta(colors).copyWith(
                            fontSize: 13.5,
                          ),
                          width: 110,
                          alignment: Alignment.center,
                        ),
                      if (hasSubtitle && hasBadge)
                        const SizedBox(width: TpTokens.space2),
                      if (hasBadge) const TpSkeleton.pill(width: 42, height: 20),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
