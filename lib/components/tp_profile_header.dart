import 'dart:math' as math;
import 'dart:ui' as ui
    show DisplayFeatureType, Gradient, ImageFilter, TileMode, lerpDouble;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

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

  /// Center point in local scaffold coordinates where the shrinking, liquid
  /// avatar is magnetically drawn into.
  final Offset anchor;
  final double width;
  final double height;

  bool get hasCameraCutout => kind != TpCutoutKind.topEdge;

  /// Final circular avatar diameter when tucked completely inside the cutout
  /// (or past the top edge on flat screens), modeled on Telegram Android's
  /// `ProfileGooeyView.getHiddenAvatarSizeDp`.
  double hiddenAvatarDiameter({double avatarSize = 88}) {
    switch (kind) {
      case TpCutoutKind.punchHole:
        final double holeDiameter = math.min(width, height);
        return (holeDiameter * 0.58).clamp(10.0, 22.0);
      case TpCutoutKind.dynamicIsland:
        return (height * 0.72).clamp(16.0, 26.0);
      case TpCutoutKind.topEdge:
        return (avatarSize * 0.30).clamp(22.0, 30.0);
    }
  }

  /// Final center point the avatar converges into at full absorption (`t = 1`).
  Offset hiddenAvatarCenter({double avatarSize = 88}) {
    if (hasCameraCutout) return anchor;
    return Offset(
      anchor.dx,
      -hiddenAvatarDiameter(avatarSize: avatarSize) * 0.72,
    );
  }

  /// Physical bounding rectangle of the hardware cutout, or the offscreen
  /// top-bezel anchor bar (`y in [-34, -2]`) for flat top-edge viewports.
  Rect cutoutBounds() {
    if (hasCameraCutout) {
      return Rect.fromCenter(
        center: anchor,
        width: math.max(width, 8.0),
        height: math.max(height, 8.0),
      );
    }
    return Rect.fromCenter(
      center: Offset(anchor.dx, -18.0),
      width: math.max(width * 3.0, 160.0),
      height: 32.0,
    );
  }

  /// Outer-frame silhouette rectangle of the absorption destination.
  Rect absorptionBounds({double avatarSize = 88}) => cutoutBounds();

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

  // Critically-damped Telegram-like spring so snapping into 0 or snapExtent
  // lands cleanly without oscillating back across the liquid meniscus.
  static final SpringDescription _snapSpring =
      SpringDescription.withDampingRatio(
        mass: 1.0,
        stiffness: 420.0,
        ratio: 0.96,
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
  static const double actionTopGap = TpTokens.space4;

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
            const SizedBox(height: actionTopGap),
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

/// Resolved scroll/snap geometry shared across [TpProfileHeader],
/// [TpProfileAbsorptionOverlay], [TpProfileSnapScrollPhysics], and the host
/// scaffold's frosted AppBar delay so every layer stays in 1:1 lockstep across
/// logged-in / logged-out layouts, text scales, and viewport sizes.
@immutable
class TpProfileHeaderMetrics {
  const TpProfileHeaderMetrics({
    required this.avatarSize,
    required this.identityHeight,
    required this.snapExtent,
    required this.collapseDistance,
    required this.frostStartOffset,
  });

  final double avatarSize;
  final double identityHeight;
  final double snapExtent;
  final double collapseDistance;
  final double frostStartOffset;

  /// Resolves exact profile hero scroll metrics for [context].
  ///
  /// - When [hasAction] is `false` (e.g. signed-in profile header whose next
  ///   visible element is the first settings section card), [snapExtent]
  ///   scrolls the full header (including [bottomPadding]) so the first card
  ///   sits cleanly at [appBarBottom].
  /// - When [hasAction] is `true` (e.g. signed-out hero with a prominent login
  ///   CTA button inside the header), [snapExtent] collapses the identity block
  ///   (avatar + title + subtitle) so the docked AppBar settles cleanly above
  ///   the CTA button with its natural [TpProfileHeader.actionTopGap] breathing
  ///   room instead of dragging the CTA across or behind the frosted bar.
  static TpProfileHeaderMetrics resolve(
    BuildContext context, {
    required double listTopPadding,
    required double appBarBottom,
    double avatarSize = TpProfileHeader.defaultAvatarSize,
    bool hasSubtitle = true,
    bool hasAction = false,
    double bottomPadding = TpTokens.space4,
  }) {
    final double titleHeight = TpProfileHeader.heroTitleHeightOf(context);
    final double subHeight =
        hasSubtitle ? TpProfileHeader.heroSubtitleHeightOf(context) : 0.0;
    final double identityHeight = avatarSize +
        TpProfileHeader.titleTopGap +
        titleHeight +
        (hasSubtitle ? TpProfileHeader.subRowTopGap + subHeight : 0.0);

    final double collapseAnchorHeight =
        hasAction ? identityHeight : (identityHeight + bottomPadding);
    final double rawSnapExtent =
        listTopPadding + collapseAnchorHeight - appBarBottom;
    // Allow shorter heroes (e.g. 72dp signed-out brand badge) to keep their
    // exact geometry without being forced up to defaultCollapseDistance (128dp).
    final double snapExtent = rawSnapExtent.clamp(64.0, 260.0);
    final double collapseDistance = snapExtent;
    // Keep the AppBar completely transparent during avatar absorption and start
    // frosting right before the snapped state so the docked bar arrives gently
    // frosted while early drags remain 100% transparent.
    final double frostStartOffset = math.max(
      0.0,
      math.min(collapseDistance * 0.85, snapExtent - 24.0),
    );

    return TpProfileHeaderMetrics(
      avatarSize: avatarSize,
      identityHeight: identityHeight,
      snapExtent: snapExtent,
      collapseDistance: collapseDistance,
      frostStartOffset: frostStartOffset,
    );
  }
}

/// Floating Telegram-style liquid metaball absorption & two-line gliding-title
/// overlay.
///
/// Modeled directly on Telegram Android's `ProfileGooeyView` + Telegram iOS's
/// `DynamicIslandBlurNode` / `PeerInfoHeaderNode`:
/// 1. As the user scrolls up, the centered circular avatar moves linearly 1:1
///    with scroll and shrinks uniformly toward the detected top camera
///    punch-hole / Dynamic Island (or flat top edge), staying a clean crisp
///    circle until it enters physical surface-tension proximity of the cutout.
/// 2. Within proximity, a real-time Gaussian blur + alpha-threshold metaball
///    pass (`ColorFilter.matrix` sharpening around `alpha ≈ 0.49`) fuses the
///    avatar and cutout with an organic concave liquid meniscus — never a
///    premature tether across empty air, and always keeping a razor-sharp
///    outer liquid boundary.
/// 3. Inside that crisp liquid silhouette (`BlendMode.srcATop`), the avatar's
///    interior progressively blurs out of focus while a soft top-neck vignette
///    darkens seamlessly into the cutout before vanishing completely inside it.
/// 4. Simultaneously, [title] AND optional [subtitle] / [badge] (e.g.
///    `GeekPie Uni-Auth` + `在线`) rise 1:1 beneath the shrinking avatar (zero
///    overlap or collision) and glide smoothly from centered hero into the
///    top-left two-line AppBar title slot, clearing any trailing action via
///    [dockedTitleRight].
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

  /// Progressive interior Gaussian blur radius (`sigma`) applied inside the
  /// crisp liquid avatar silhouette at normalized collapse progress [t] in
  /// `[0.0, 1.0]`. Mirrors Telegram Android's `ProfileGooeyView.setHideProgress`
  /// (`blurIntensity` ramping over `0.20 → 0.75`) and Telegram iOS's
  /// `DynamicIslandBlurNode`. Exposed for deterministic testing.
  static double blurSigmaForProgress(double t, {bool reduceMotion = false}) {
    if (reduceMotion) return 0.0;
    final double clamped = t.clamp(0.0, 1.0);
    if (clamped <= 0.18) return 0.0;
    final double ramp = Curves.easeInOut.transform(
      ((clamped - 0.18) / 0.60).clamp(0.0, 1.0),
    );
    return ramp * 7.5;
  }

  /// Surface-to-surface air gap (in logical pixels) between the avatar circle
  /// and the nearest point on [target]'s physical cutout (or `y = 0` on flat
  /// screens). Negative values mean the avatar has already entered the cutout.
  static double surfaceGapFor({
    required TpCutoutTarget target,
    required Offset avatarCenter,
    required double avatarRadius,
  }) {
    switch (target.kind) {
      case TpCutoutKind.punchHole:
        final double cutoutR = math.max(
          math.min(target.width, target.height) / 2.0,
          8.0,
        );
        return (avatarCenter - target.anchor).distance - avatarRadius - cutoutR;
      case TpCutoutKind.dynamicIsland:
        final double pillR = math.max(target.height / 2.0, 8.0);
        final double halfSpan = math.max(0.0, target.width / 2.0 - pillR);
        final double spineX = avatarCenter.dx.clamp(
          target.anchor.dx - halfSpan,
          target.anchor.dx + halfSpan,
        );
        final Offset spinePt = Offset(spineX, target.anchor.dy);
        return (avatarCenter - spinePt).distance - avatarRadius - pillR;
      case TpCutoutKind.topEdge:
        return (avatarCenter.dy - avatarRadius) - 0.0;
    }
  }

  /// Smooth Hermite step mapping [x] from [edge0] to [edge1] onto `[0.0, 1.0]`.
  static double _smoothstep(double edge0, double edge1, double x) {
    final double denom = edge1 - edge0;
    if (denom.abs() < 1e-6) return x >= edge1 ? 1.0 : 0.0;
    final double u = ((x - edge0) / denom).clamp(0.0, 1.0);
    return u * u * (3.0 - 2.0 * u);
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
    final TextScaler rawTextScaler = MediaQuery.textScalerOf(context);
    final TextScaler dockedTextScaler = rawTextScaler.clamp(
      maxScaleFactor: 1.2,
    );
    final double rawScaleFactor = rawTextScaler.scale(10.0) / 10.0;
    final double dockedScaleFactor = dockedTextScaler.scale(10.0) / 10.0;
    final double restTitlePx = rawTextScaler.scale(22.0);
    final double restSubPx = rawTextScaler.scale(13.5);
    final bool hasSubRow =
        (subtitle != null && subtitle!.isNotEmpty) || badge != null;
    final double dockedTitlePx = dockedTextScaler.scale(
      hasSubRow ? 17.0 : 18.0,
    );
    final double dockedSubPx = dockedTextScaler.scale(11.5);
    final double dockedTitleHeight = (dockedTitlePx * 1.25).ceilToDouble();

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
        final Offset hiddenCenter = target.hiddenAvatarCenter(
          avatarSize: avatarSize,
        );
        final double hiddenDiameter = target.hiddenAvatarDiameter(
          avatarSize: avatarSize,
        );

        return ValueListenableBuilder<double>(
          valueListenable: scrollOffset,
          builder: (BuildContext context, double rawOffset, Widget? _) {
            final double t = (rawOffset / collapseDistance).clamp(0.0, 1.0);
            final bool showAvatar = t < 0.995;

            // Compute avatar center & uniform diameter (always a 1:1 circle,
            // tracking scroll 1:1 vertically just like Telegram Android & iOS).
            final double overscroll = rawOffset < 0 && !reduceMotion
                ? TgMotion.rubberBand((-rawOffset) / 220.0, limit: 0.12)
                : 0.0;
            final double currentX;
            final double currentY;
            final double currentSize;
            if (rawOffset <= 0) {
              currentX = width / 2;
              currentY = restCenterY - rawOffset;
              currentSize = avatarSize * (1.0 + overscroll);
            } else {
              final double xT = Curves.easeInOutCubic.transform(t);
              final double sizeT = ui.lerpDouble(
                t,
                Curves.easeInOut.transform(t),
                0.30,
              )!;
              currentX = ui.lerpDouble(width / 2, hiddenCenter.dx, xT)!;
              currentY = ui.lerpDouble(restCenterY, hiddenCenter.dy, t)!;
              currentSize = ui.lerpDouble(avatarSize, hiddenDiameter, sizeT)!;
            }
            final double currentRadius = currentSize / 2;
            final Offset currentCenter = Offset(currentX, currentY);
            final double avatarBottom = currentY + currentRadius;

            Widget? avatarLayer;
            if (showAvatar) {
              final double innerBlurSigma = blurSigmaForProgress(
                t,
                reduceMotion: reduceMotion,
              );
              final double gap = surfaceGapFor(
                target: target,
                avatarCenter: currentCenter,
                avatarRadius: currentRadius,
              );
              // Engage the real-time metaball field smoothly BEFORE the pinch
              // cones sprout so the Gaussian blur rounds the teardrop crown
              // with zero shoulder crease.
              final double gooEngage = reduceMotion || rawOffset <= 0
                  ? 0.0
                  : _smoothstep(36.0, 20.0, gap);
              final double pinchProgress = reduceMotion || rawOffset <= 0
                  ? 0.0
                  : _smoothstep(22.0, 2.0, gap);

              // Scroll-driven smooth scale + fade exit for the online dot
              // before the metaball field engages so the silhouette stays pure.
              final double onlineDotProgress = online
                  ? (1.0 -
                          Curves.easeOut.transform(
                            (t / 0.20).clamp(0.0, 1.0),
                          ))
                      .clamp(0.0, 1.0)
                  : 0.0;

              final (Color, Color) avatarColors =
                  (avatarImage == null && customAvatar == null)
                      ? TpAvatar.gradientColorsFor(avatarName)
                      : (colors.brand, colors.brand);

              // Shadow fades out gently as the avatar lifts toward the cutout.
              final double shadowStrength =
                  (1.0 - Curves.easeOut.transform((t / 0.35).clamp(0.0, 1.0)))
                      .clamp(0.0, 1.0);

              final Widget rawAvatar = customAvatar != null
                  ? SizedBox(
                      width: avatarSize,
                      height: avatarSize,
                      child: Center(child: customAvatar),
                    )
                  : TpAvatar(
                      name: avatarName,
                      size: avatarSize,
                      image: avatarImage,
                      // Online dot is rendered as a crisp sibling above the
                      // metaball layer; onlineDotProgress: 0.0 bypasses
                      // AnimatedSwitcher/FadeTransition so child.needsCompositing
                      // stays false for the multi-pass Canvas metaball pipeline.
                      online: false,
                      onlineDotProgress: 0.0,
                      onTap: t < 0.08 ? onAvatarTap : null,
                    );

              final double dotSize = (currentSize * 0.28).clamp(8.0, 18.0);
              final Widget? floatingOnlineDot =
                  (customAvatar == null &&
                          online &&
                          onlineDotProgress > 0.005)
                      ? Positioned(
                          left: currentX + currentRadius - dotSize,
                          top: currentY + currentRadius - dotSize,
                          child: IgnorePointer(
                            child: Opacity(
                              opacity: onlineDotProgress,
                              child: Transform.scale(
                                scale: 0.25 + 0.75 * onlineDotProgress,
                                child: Container(
                                  key: TpAvatar.onlineDotKey,
                                  width: dotSize,
                                  height: dotSize,
                                  decoration: BoxDecoration(
                                    color: colors.successGreen,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: colors.surface,
                                      width: 2,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        )
                      : null;

              final Widget sizedAvatar = SizedBox(
                key: floatingAvatarKey,
                width: currentSize,
                height: currentSize,
                child: FittedBox(
                  fit: BoxFit.contain,
                  child: SizedBox(
                    width: avatarSize,
                    height: avatarSize,
                    child: rawAvatar,
                  ),
                ),
              );

              // Under Reduce Motion: simple clean shrink + fade with zero
              // metaball distortion or blur.
              if (reduceMotion) {
                final double reduceOpacity = (1.0 -
                        Curves.easeIn.transform(
                          ((t - 0.65) / 0.35).clamp(0.0, 1.0),
                        ))
                    .clamp(0.0, 1.0);
                final Widget simple = Stack(
                  clipBehavior: Clip.none,
                  children: <Widget>[
                    Positioned(
                      left: currentX - currentRadius,
                      top: currentY - currentRadius,
                      child: IgnorePointer(
                        ignoring: t >= 0.08 || onAvatarTap == null,
                        child: Opacity(
                          opacity: reduceOpacity,
                          child: sizedAvatar,
                        ),
                      ),
                    ),
                    if (floatingOnlineDot != null) floatingOnlineDot,
                  ],
                );
                avatarLayer = target.hasCameraCutout
                    ? simple
                    : ClipRect(child: simple);
              } else {
                avatarLayer = Positioned.fill(
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: <Widget>[
                      Positioned.fill(
                        child: _ProfileGooeyLayer(
                          key: gooEngage > 0.01 ? absorptionAuraKey : null,
                          target: target,
                          progress: t,
                          avatarCenter: currentCenter,
                          avatarRadius: currentRadius,
                          gooEngage: gooEngage,
                          pinchProgress: pinchProgress,
                          innerBlurSigma: innerBlurSigma,
                          shadowStrength: shadowStrength,
                          avatarTopColor: avatarColors.$1,
                          avatarBottomColor: avatarColors.$2,
                          hasSolidBackdrop:
                              avatarImage == null && customAvatar == null,
                          isCustomShape: customAvatar != null,
                          isDark: colors.isDark,
                          allowHitTest: t < 0.08 && onAvatarTap != null,
                          child: sizedAvatar,
                        ),
                      ),
                      if (floatingOnlineDot != null) floatingOnlineDot,
                    ],
                  ),
                );
              }
            }

            final double titleSlideT = Curves.easeInOutCubic.transform(t);
            final double dockedTitleY = hasSubRow
                ? resolvedDockedCenterY - 8.5 * dockedScaleFactor
                : resolvedDockedCenterY;
            final double dockedSubY =
                resolvedDockedCenterY + 10.5 * dockedScaleFactor;
            final double currentTitleHeight = ui.lerpDouble(
              heroTitleHeight,
              dockedTitleHeight,
              titleSlideT,
            )!;

            // Title moves 1:1 linearly with scroll from restTitleCenterY to
            // dockedTitleY (never double-counting scrollOffset) and is floored
            // below avatarBottom so title and avatar can NEVER collide.
            final double rawTitleY = rawOffset <= 0
                ? restTitleCenterY - rawOffset
                : ui.lerpDouble(restTitleCenterY, dockedTitleY, t)!;
            final double minTitleY = showAvatar
                ? avatarBottom +
                    ui.lerpDouble(TpProfileHeader.titleTopGap, 6.0, t)! +
                    currentTitleHeight / 2
                : dockedTitleY;
            final double titleCenterY = rawOffset <= 0
                ? rawTitleY
                : math.max(rawTitleY, math.min(minTitleY, restTitleCenterY));
            final double titleDelta = titleCenterY - rawTitleY;

            Widget? titleLayer;
            if (title != null && title!.isNotEmpty) {
              final double fontSize = ui.lerpDouble(
                restTitlePx,
                dockedTitlePx,
                titleSlideT,
              )!;
              final FontWeight fontWeight =
                  FontWeight.lerp(FontWeight.w700, FontWeight.w600, titleSlideT)!;
              final double letterSpacing = ui.lerpDouble(-0.4, -0.2, titleSlideT)!;

              titleLayer = Positioned.fill(
                child: IgnorePointer(
                  child: CustomSingleChildLayout(
                    delegate: _GlidingTitleLayoutDelegate(
                      progress: titleSlideT,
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
                        textScaler: TextScaler.noScaling,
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
              final double rawSubY = rawOffset <= 0
                  ? restSubCenterY - rawOffset
                  : ui.lerpDouble(restSubCenterY, dockedSubY, t)!;
              final double subCenterY = rawSubY + titleDelta;
              final double subFontSize = ui.lerpDouble(
                restSubPx,
                dockedSubPx,
                titleSlideT,
              )!;
              final double badgeScale = ui.lerpDouble(1.0, 0.84, titleSlideT)!;
              final double badgeTextScale = ui.lerpDouble(
                rawScaleFactor,
                dockedScaleFactor,
                titleSlideT,
              )!;
              final double badgeGap = ui.lerpDouble(
                TpTokens.space2,
                TpTokens.space1 + 2,
                titleSlideT,
              )!;

              subLayer = Positioned.fill(
                child: IgnorePointer(
                  child: CustomSingleChildLayout(
                    delegate: _GlidingTitleLayoutDelegate(
                      progress: titleSlideT,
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
                                textScaler: TextScaler.noScaling,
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
                            MediaQuery(
                              data: media.copyWith(
                                textScaler: TextScaler.linear(badgeTextScale),
                              ),
                              child: Transform.scale(
                                scale: badgeScale,
                                alignment: Alignment.centerLeft,
                                child: badge!,
                              ),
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

/// Real-time GPU metaball / gooey compositor modeled directly on Telegram
/// Android's `ProfileGooeyView` (`RenderEffect.createBlurEffect` + alpha
/// threshold `ColorMatrixColorFilter`) and Telegram iOS's
/// `DynamicIslandBlurNode` (crisp masked silhouette + progressive interior blur
/// + smooth neck vignette into the black cutout).
class _ProfileGooeyLayer extends SingleChildRenderObjectWidget {
  const _ProfileGooeyLayer({
    super.key,
    required this.target,
    required this.progress,
    required this.avatarCenter,
    required this.avatarRadius,
    required this.gooEngage,
    required this.pinchProgress,
    required this.innerBlurSigma,
    required this.shadowStrength,
    required this.avatarTopColor,
    required this.avatarBottomColor,
    required this.hasSolidBackdrop,
    required this.isCustomShape,
    required this.isDark,
    required this.allowHitTest,
    required super.child,
  });

  final TpCutoutTarget target;
  final double progress;
  final Offset avatarCenter;
  final double avatarRadius;
  final double gooEngage;
  final double pinchProgress;
  final double innerBlurSigma;
  final double shadowStrength;
  final Color avatarTopColor;
  final Color avatarBottomColor;
  final bool hasSolidBackdrop;
  final bool isCustomShape;
  final bool isDark;
  final bool allowHitTest;

  @override
  _RenderProfileGooey createRenderObject(BuildContext context) {
    return _RenderProfileGooey(
      target: target,
      progress: progress,
      avatarCenter: avatarCenter,
      avatarRadius: avatarRadius,
      gooEngage: gooEngage,
      pinchProgress: pinchProgress,
      innerBlurSigma: innerBlurSigma,
      shadowStrength: shadowStrength,
      avatarTopColor: avatarTopColor,
      avatarBottomColor: avatarBottomColor,
      hasSolidBackdrop: hasSolidBackdrop,
      isCustomShape: isCustomShape,
      isDark: isDark,
      allowHitTest: allowHitTest,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderProfileGooey renderObject,
  ) {
    renderObject
      ..target = target
      ..progress = progress
      ..avatarCenter = avatarCenter
      ..avatarRadius = avatarRadius
      ..gooEngage = gooEngage
      ..pinchProgress = pinchProgress
      ..innerBlurSigma = innerBlurSigma
      ..shadowStrength = shadowStrength
      ..avatarTopColor = avatarTopColor
      ..avatarBottomColor = avatarBottomColor
      ..hasSolidBackdrop = hasSolidBackdrop
      ..isCustomShape = isCustomShape
      ..isDark = isDark
      ..allowHitTest = allowHitTest;
  }
}

class _RenderProfileGooey extends RenderShiftedBox {
  _RenderProfileGooey({
    required TpCutoutTarget target,
    required double progress,
    required Offset avatarCenter,
    required double avatarRadius,
    required double gooEngage,
    required double pinchProgress,
    required double innerBlurSigma,
    required double shadowStrength,
    required Color avatarTopColor,
    required Color avatarBottomColor,
    required bool hasSolidBackdrop,
    required bool isCustomShape,
    required bool isDark,
    required bool allowHitTest,
  })  : _target = target,
        _progress = progress,
        _avatarCenter = avatarCenter,
        _avatarRadius = avatarRadius,
        _gooEngage = gooEngage,
        _pinchProgress = pinchProgress,
        _innerBlurSigma = innerBlurSigma,
        _shadowStrength = shadowStrength,
        _avatarTopColor = avatarTopColor,
        _avatarBottomColor = avatarBottomColor,
        _hasSolidBackdrop = hasSolidBackdrop,
        _isCustomShape = isCustomShape,
        _isDark = isDark,
        _allowHitTest = allowHitTest,
        super(null);

  // Telegram Android ProfileGooeyView's alpha-threshold ColorMatrix tuned at
  // a ≈ 0.506 (129/255) so a flat top-edge half-plane alone stays strictly
  // invisible below y = 0 and the Dynamic Island never bloats while retracting.
  static const ColorFilter _alphaThresholdFilter = ColorFilter.matrix(<double>[
    1, 0, 0, 0, 0,
    0, 1, 0, 0, 0,
    0, 0, 1, 0, 0,
    0, 0, 0, 44, -44 * 129.0,
  ]);

  TpCutoutTarget _target;
  double _progress;
  Offset _avatarCenter;
  double _avatarRadius;
  double _gooEngage;
  double _pinchProgress;
  double _innerBlurSigma;
  double _shadowStrength;
  Color _avatarTopColor;
  Color _avatarBottomColor;
  bool _hasSolidBackdrop;
  bool _isCustomShape;
  bool _isDark;
  bool _allowHitTest;

  set target(TpCutoutTarget value) {
    if (_target == value) return;
    _target = value;
    markNeedsPaint();
  }

  set progress(double value) {
    if (_progress == value) return;
    _progress = value;
    markNeedsPaint();
  }

  set avatarCenter(Offset value) {
    if (_avatarCenter == value) return;
    _avatarCenter = value;
    markNeedsLayout();
  }

  set avatarRadius(double value) {
    if (_avatarRadius == value) return;
    _avatarRadius = value;
    markNeedsLayout();
  }

  set gooEngage(double value) {
    if (_gooEngage == value) return;
    _gooEngage = value;
    markNeedsPaint();
  }

  set pinchProgress(double value) {
    if (_pinchProgress == value) return;
    _pinchProgress = value;
    markNeedsPaint();
  }

  set innerBlurSigma(double value) {
    if (_innerBlurSigma == value) return;
    _innerBlurSigma = value;
    markNeedsPaint();
  }

  set shadowStrength(double value) {
    if (_shadowStrength == value) return;
    _shadowStrength = value;
    markNeedsPaint();
  }

  set avatarTopColor(Color value) {
    if (_avatarTopColor == value) return;
    _avatarTopColor = value;
    markNeedsPaint();
  }

  set avatarBottomColor(Color value) {
    if (_avatarBottomColor == value) return;
    _avatarBottomColor = value;
    markNeedsPaint();
  }

  set hasSolidBackdrop(bool value) {
    if (_hasSolidBackdrop == value) return;
    _hasSolidBackdrop = value;
    markNeedsPaint();
  }

  set isCustomShape(bool value) {
    if (_isCustomShape == value) return;
    _isCustomShape = value;
    markNeedsPaint();
  }

  set isDark(bool value) {
    if (_isDark == value) return;
    _isDark = value;
    markNeedsPaint();
  }

  set allowHitTest(bool value) {
    if (_allowHitTest == value) return;
    _allowHitTest = value;
  }

  @override
  void performLayout() {
    size = constraints.biggest;
    if (child != null) {
      final double d = _avatarRadius * 2.0;
      child!.layout(
        BoxConstraints.tightFor(width: d, height: d),
        parentUsesSize: false,
      );
      final BoxParentData parentData = child!.parentData! as BoxParentData;
      parentData.offset = Offset(
        _avatarCenter.dx - _avatarRadius,
        _avatarCenter.dy - _avatarRadius,
      );
    }
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!_allowHitTest || child == null) return false;
    return hitTestChildren(result, position: position);
  }

  double get _maxGooSigma {
    switch (_target.kind) {
      case TpCutoutKind.punchHole:
        final double r = math.max(
          math.min(_target.width, _target.height) / 2.0,
          8.0,
        );
        return (r * 0.86).clamp(8.5, 11.5);
      case TpCutoutKind.dynamicIsland:
        final double r = math.max(_target.height / 2.0, 8.0);
        return (r * 0.80).clamp(10.0, 13.0);
      case TpCutoutKind.topEdge:
        return 11.5;
    }
  }

  /// Closest anchor point on the cutout boundary spine for directional pinch
  /// alignment (handles centered, left-corner, right-corner, and pill cutouts).
  Offset _anchorSpinePoint() {
    switch (_target.kind) {
      case TpCutoutKind.punchHole:
        return _target.anchor;
      case TpCutoutKind.dynamicIsland:
        final double pillR = math.max(_target.height / 2.0, 8.0);
        final double halfSpan = math.max(0.0, _target.width / 2.0 - pillR);
        final double spineX = _avatarCenter.dx.clamp(
          _target.anchor.dx - halfSpan,
          _target.anchor.dx + halfSpan,
        );
        return Offset(spineX, _target.anchor.dy);
      case TpCutoutKind.topEdge:
        return Offset(_avatarCenter.dx, 0.0);
    }
  }

  void _paintRestingShadow(Canvas canvas, Offset origin) {
    if (_shadowStrength <= 0.01 || !_hasSolidBackdrop) return;
    final Offset center = origin + _avatarCenter;
    final double blur = _avatarRadius * 0.52;
    final Paint shadowPaint = Paint()
      ..color = _avatarBottomColor.withValues(
        alpha: (_isDark ? 0.22 : 0.14) * _shadowStrength,
      )
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur);
    canvas.drawCircle(
      center + Offset(0, _avatarRadius * 0.16),
      _avatarRadius * 0.94,
      shadowPaint,
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null) return;
    final BoxParentData parentData = child!.parentData! as BoxParentData;
    final Offset childOrigin = offset + parentData.offset;
    final Offset center = offset + _avatarCenter;

    // Fast path when far from cutout and no blur has started: zero offscreen
    // layers, 100% native crisp rendering at 60/120 Hz.
    if (_gooEngage <= 0.005 && _innerBlurSigma <= 0.05) {
      _paintRestingShadow(context.canvas, offset);
      context.paintChild(child!, childOrigin);
      return;
    }

    // Clip vertically so the liquid metaball NEVER bulges above the hardware
    // cutout (Telegram ProfileGooeyView.java:461) or above y = 0 on flat screens.
    final Rect cutoutRect = _target.cutoutBounds().shift(offset);
    final double clipTop =
        _target.hasCameraCutout ? cutoutRect.top : offset.dy;
    final Rect clipBounds = Rect.fromLTRB(
      offset.dx,
      clipTop,
      offset.dx + size.width,
      offset.dy + size.height,
    );
    final Rect avatarRect = Rect.fromCircle(
      center: center,
      radius: _avatarRadius,
    );
    final double gooSigma = _gooEngage * _maxGooSigma;
    final Rect layerRect = avatarRect
        .expandToInclude(cutoutRect)
        .inflate(math.max(gooSigma * 3.0, _innerBlurSigma * 3.0) + 12.0);

    // Smoothly dissolve any final swallowed sliver inside the cutout so even
    // if estimated cutout bounds are 1-2dp wider than physical hardware glass,
    // zero stray rim lingers at full collapse.
    final double exitAlpha = _progress <= 0.92
        ? 1.0
        : (1.0 -
                Curves.easeIn.transform(
                  ((_progress - 0.92) / 0.08).clamp(0.0, 1.0),
                ))
            .clamp(0.0, 1.0);
    if (exitAlpha <= 0.005) return;

    // Retract surface-tension pinch cones smoothly back to 0 once the avatar
    // has been swallowed inside the cutout/top bezel so the bottom contour of
    // the Dynamic Island / top edge snaps completely flush and smooth.
    final double pinchRetract =
        1.0 - TpProfileAbsorptionOverlay._smoothstep(0.62, 0.86, _progress);
    final double activePinch = _pinchProgress * pinchRetract;

    // If a custom avatar subtree requires its own compositing layer (e.g. a
    // nested Opacity or RepaintBoundary), never wrap context.paintChild inside
    // raw Canvas.saveLayer; use safe PaintingContext layers instead.
    if (child!.needsCompositing) {
      _paintCompositedFallback(
        context,
        offset: offset,
        childOrigin: childOrigin,
        clipBounds: clipBounds,
        exitAlpha: exitAlpha,
      );
      return;
    }

    // Avatar image fades into the cutout color over [0.36, 0.86] — exact
    // Telegram Android (blurImageAlpha) & iOS (DynamicIslandBlurNode fadeAlpha).
    final double imageAlpha = (1.0 -
            Curves.easeInOut.transform(
              ((_progress - 0.36) / 0.50).clamp(0.0, 1.0),
            ))
        .clamp(0.0, 1.0);

    // Hardware camera holes & Dynamic Island are physically pitch black; flat
    // top bezels also absorb into dark bezel liquid (matching ProfileGooeyView).
    final Color anchorColor = Colors.black;

    final Canvas canvas = context.canvas;
    _paintRestingShadow(canvas, offset);

    canvas.save();
    canvas.clipRect(clipBounds);

    // Outer isolated layer so BlendMode.srcATop composites strictly against
    // the crisp liquid metaball silhouette (not the page canvas underneath).
    canvas.saveLayer(
      layerRect,
      Paint()..color = Color.fromRGBO(255, 255, 255, exitAlpha),
    );

    // --- PASS 1: Crisp Liquid Metaball Silhouette ---
    if (gooSigma > 0.35) {
      // Alpha-threshold sharpening restores razor-sharp anti-aliased liquid
      // edges after Gaussian field summation.
      canvas.saveLayer(
        layerRect,
        Paint()..colorFilter = _alphaThresholdFilter,
      );
      canvas.saveLayer(
        layerRect,
        Paint()
          ..imageFilter = ui.ImageFilter.blur(
            sigmaX: gooSigma,
            sigmaY: gooSigma,
            tileMode: ui.TileMode.decal,
          ),
      );

      final Offset spinePt = offset + _anchorSpinePoint();
      final Offset toAnchor = spinePt - center;
      final double dist = toAnchor.distance;
      final Offset dir = dist > 1e-3
          ? Offset(toAnchor.dx / dist, toAnchor.dy / dist)
          : const Offset(0, -1);
      final Offset perp = Offset(-dir.dy, dir.dx);

      // 1a. Cutout / top-edge anchor + subtle downward surface-tension pinch.
      // Anchor opacity ramps in as avatar nears, and retracts on topEdge once
      // swallowed so zero dark bar leaks onto the top edge before or after.
      final double anchorOpacity =
          ((_gooEngage - 0.08) / 0.42).clamp(0.0, 1.0);
      if (anchorOpacity > 0.01) {
        final Paint anchorPaint = Paint()
          ..color = anchorColor.withValues(alpha: anchorOpacity)
          ..style = PaintingStyle.fill
          ..isAntiAlias = true;
        _drawCutoutAnchorAndPinch(
          canvas,
          cutoutRect: cutoutRect,
          spinePt: spinePt,
          dirTowardAvatar: Offset(-dir.dx, -dir.dy),
          perp: perp,
          pinchLen: gooSigma * 0.76 * activePinch,
          paint: anchorPaint,
        );
      }

      // 1b. Avatar liquid mass + subtle upward teardrop pinch cone.
      final double swallowT = ((_progress - 0.55) / 0.45).clamp(0.0, 1.0);
      final double maskRadius =
          _avatarRadius + 0.16 * gooSigma * (1.0 - swallowT);
      final Color blobColor = Color.lerp(
        _hasSolidBackdrop ? _avatarTopColor : anchorColor,
        anchorColor,
        Curves.easeInOut.transform(((_progress - 0.15) / 0.65).clamp(0.0, 1.0)),
      )!;
      final Paint blobPaint = Paint()
        ..color = blobColor
        ..style = PaintingStyle.fill
        ..isAntiAlias = true;

      if (_isCustomShape) {
        // Custom badge shapes (e.g. squircle TpBrandMark when signed out):
        // paint the widget's real silhouette directly into the metaball field
        // (matching Telegram's ForumAvatarMask) so no round black halo appears.
        final double darkMix = Curves.easeInOut.transform(
          ((_progress - 0.25) / 0.55).clamp(0.0, 1.0),
        );
        canvas.saveLayer(
          avatarRect.inflate(8.0),
          Paint()
            ..colorFilter = ColorFilter.mode(
              anchorColor.withValues(alpha: darkMix),
              BlendMode.srcATop,
            ),
        );
        context.paintChild(child!, childOrigin);
        canvas.restore();
      } else {
        canvas.drawCircle(center, maskRadius, blobPaint);
      }

      if (activePinch > 0.01) {
        final double effectiveR =
            _isCustomShape ? (_avatarRadius * 0.92) : maskRadius;
        final double tipLen =
            (effectiveR * 0.24).clamp(2.5, 7.5) * activePinch;
        // Smooth tangent-aligned quadratic teardrop cap so the upper shoulders
        // remain perfectly circular before liquid neck coalescence.
        const double sinA = 0.6691; // sin(42°)
        const double cosA = 0.7431; // cos(42°)
        final Offset leftPt =
            center + dir * (effectiveR * cosA) + perp * (effectiveR * sinA);
        final Offset rightPt =
            center + dir * (effectiveR * cosA) - perp * (effectiveR * sinA);
        final Offset tipPt = center + dir * (effectiveR + tipLen);
        final Offset ctrlL =
            center +
            dir * (effectiveR * (0.94 + 0.04 * activePinch)) +
            perp * (effectiveR * 0.30);
        final Offset ctrlR =
            center +
            dir * (effectiveR * (0.94 + 0.04 * activePinch)) -
            perp * (effectiveR * 0.30);
        final Path pinchPath = Path()
          ..moveTo(leftPt.dx, leftPt.dy)
          ..quadraticBezierTo(ctrlL.dx, ctrlL.dy, tipPt.dx, tipPt.dy)
          ..quadraticBezierTo(ctrlR.dx, ctrlR.dy, rightPt.dx, rightPt.dy)
          ..close();
        canvas.drawPath(pinchPath, blobPaint);
      }

      canvas.restore(); // end gooBlur
      canvas.restore(); // end alphaThreshold
    } else if (_isCustomShape) {
      context.paintChild(child!, childOrigin);
    } else {
      // Early blur-only phase before metaball proximity: crisp circular mask.
      canvas.drawCircle(
        center,
        _avatarRadius,
        Paint()
          ..color = _hasSolidBackdrop ? _avatarTopColor : anchorColor
          ..isAntiAlias = true,
      );
    }

    // --- PASS 2: Crisp-Masked, Progressively Blurred Real Avatar Content ---
    if (imageAlpha > 0.005) {
      canvas.saveLayer(
        layerRect,
        Paint()
          ..blendMode = BlendMode.srcATop
          ..color = Color.fromRGBO(255, 255, 255, imageAlpha),
      );

      if (_innerBlurSigma > 0.1) {
        canvas.saveLayer(
          avatarRect.inflate(_innerBlurSigma * 3.0 + 6.0),
          Paint()
            ..imageFilter = ui.ImageFilter.blur(
              sigmaX: _innerBlurSigma,
              sigmaY: _innerBlurSigma,
              tileMode: ui.TileMode.decal,
            ),
        );
        if (_hasSolidBackdrop) {
          // Oversized gradient disc prevents blur from pulling transparent
          // exterior pixels inward and darkening the lower avatar rim.
          canvas.drawCircle(
            center,
            _avatarRadius + _innerBlurSigma * 1.15,
            Paint()
              ..shader = ui.Gradient.linear(
                center - Offset(_avatarRadius, _avatarRadius),
                center + Offset(_avatarRadius, _avatarRadius),
                <Color>[_avatarTopColor, _avatarBottomColor],
              ),
          );
          context.paintChild(child!, childOrigin);
        } else if (!_isCustomShape) {
          // Photo avatars: slightly overscale the image inside the inner blur
          // (matching Telegram iOS PHOTO_SIZE = 2 * (R + MAX_BLUR)) so edges
          // stay bright and saturated right up to the crisp liquid contour.
          final double bleedScale =
              1.0 + (_innerBlurSigma / math.max(_avatarRadius, 8.0)) * 0.7;
          canvas.save();
          canvas.translate(center.dx, center.dy);
          canvas.scale(bleedScale, bleedScale);
          canvas.translate(-center.dx, -center.dy);
          context.paintChild(child!, childOrigin);
          canvas.restore();
        } else {
          context.paintChild(child!, childOrigin);
        }
        canvas.restore(); // end innerBlur
      } else {
        context.paintChild(child!, childOrigin);
      }

      canvas.restore(); // end srcATop image layer
    }

    // --- PASS 3: Telegram iOS-style Soft Top-Neck Darkening Vignette ---
    // Smoothly feathers the upper rim of the avatar into the dark liquid neck
    // right where it joins the cutout so there is zero hard circular edge.
    if (_pinchProgress > 0.01) {
      final double cutoutBottom =
          _target.hasCameraCutout ? cutoutRect.bottom : offset.dy;
      final double vignetteTop = cutoutBottom - 4.0;
      final double vignetteBottom = center.dy + _avatarRadius * 0.45;
      if (vignetteBottom > vignetteTop + 2.0) {
        final double vStrength =
            (_pinchProgress * (0.45 + 0.55 * _progress)).clamp(0.0, 1.0);
        canvas.drawRect(
          layerRect,
          Paint()
            ..blendMode = BlendMode.srcATop
            ..shader = ui.Gradient.linear(
              Offset(center.dx, vignetteTop),
              Offset(center.dx, vignetteBottom),
              <Color>[
                anchorColor.withValues(alpha: 0.96 * vStrength),
                anchorColor.withValues(alpha: 0.48 * vStrength),
                anchorColor.withValues(alpha: 0.0),
              ],
              const <double>[0.0, 0.42, 1.0],
            ),
        );
      }
    }

    canvas.restore(); // end outer isolated layer
    canvas.restore(); // end clipTop
  }

  void _paintCompositedFallback(
    PaintingContext context, {
    required Offset offset,
    required Offset childOrigin,
    required Rect clipBounds,
    required double exitAlpha,
  }) {
    final int alphaByte = (exitAlpha * 255).round().clamp(0, 255);
    context.pushClipRect(
      needsCompositing,
      offset,
      clipBounds.shift(-offset),
      (PaintingContext clippedContext, Offset innerOffset) {
        clippedContext.pushOpacity(
          innerOffset,
          alphaByte,
          (PaintingContext opacityContext, Offset opOffset) {
            if (_innerBlurSigma > 0.1) {
              opacityContext.pushLayer(
                ImageFilterLayer(
                  imageFilter: ui.ImageFilter.blur(
                    sigmaX: _innerBlurSigma,
                    sigmaY: _innerBlurSigma,
                    tileMode: ui.TileMode.decal,
                  ),
                ),
                (PaintingContext blurCtx, Offset bOff) {
                  blurCtx.paintChild(child!, childOrigin + (bOff - offset));
                },
                opOffset,
              );
            } else {
              opacityContext.paintChild(
                child!,
                childOrigin + (opOffset - offset),
              );
            }
          },
        );
      },
    );
  }

  void _drawCutoutAnchorAndPinch(
    Canvas canvas, {
    required Rect cutoutRect,
    required Offset spinePt,
    required Offset dirTowardAvatar,
    required Offset perp,
    required double pinchLen,
    required Paint paint,
  }) {
    switch (_target.kind) {
      case TpCutoutKind.punchHole:
        final double r = math.max(
          math.min(cutoutRect.width, cutoutRect.height) / 2.0,
          8.0,
        );
        canvas.drawCircle(cutoutRect.center, r, paint);
        if (pinchLen > 0.5) {
          final double halfBase = math.min(r * 0.85, pinchLen * 0.95);
          final Offset baseL = cutoutRect.center + perp * halfBase;
          final Offset baseR = cutoutRect.center - perp * halfBase;
          final Offset tip = cutoutRect.center + dirTowardAvatar * (r + pinchLen);
          final Path p = Path()
            ..moveTo(baseL.dx, baseL.dy)
            ..lineTo(tip.dx, tip.dy)
            ..lineTo(baseR.dx, baseR.dy)
            ..close();
          canvas.drawPath(p, paint);
        }
      case TpCutoutKind.dynamicIsland:
        final double r = math.max(cutoutRect.height / 2.0, 8.0);
        canvas.drawRRect(
          RRect.fromRectAndRadius(cutoutRect, Radius.circular(r)),
          paint,
        );
        if (pinchLen > 0.5) {
          final double halfBase = math.min(cutoutRect.width * 0.16, 13.0);
          final Offset mouth = Offset(spinePt.dx, cutoutRect.bottom);
          final Path p = Path()
            ..moveTo(mouth.dx - halfBase, mouth.dy - 2.0)
            ..lineTo(mouth.dx, mouth.dy + pinchLen)
            ..lineTo(mouth.dx + halfBase, mouth.dy - 2.0)
            ..close();
          canvas.drawPath(p, paint);
        }
      case TpCutoutKind.topEdge:
        canvas.drawRect(cutoutRect, paint);
        if (pinchLen > 0.5) {
          final double halfBase = math.max(10.0, pinchLen * 1.15);
          final Path p = Path()
            ..moveTo(spinePt.dx - halfBase, cutoutRect.bottom - 1.0)
            ..lineTo(spinePt.dx, cutoutRect.bottom + pinchLen)
            ..lineTo(spinePt.dx + halfBase, cutoutRect.bottom - 1.0)
            ..close();
          canvas.drawPath(p, paint);
        }
    }
  }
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
