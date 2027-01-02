import 'dart:async';
import 'dart:ui' show lerpDouble;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../../components/components.dart';
import '../../models/home_layout.dart';
import '../../theme/theme.dart';
import '../../utils/haptics.dart';
import '../../utils/motion.dart';
import '../../utils/tg_springs.dart';
import '../adaptive_context_menu.dart';
import '../adaptive_popup_menu_button.dart';
import 'home_mobile_reorder_list.dart';

IconData homeWidgetIcon(HomeWidgetId id) => switch (id) {
      HomeWidgetId.campusCard => TpIcons.campusCard,
      HomeWidgetId.todayCourses => TpIcons.course,
      HomeWidgetId.deadlines => TpIcons.deadlines,
      HomeWidgetId.quickActions => TpIcons.activities,
      HomeWidgetId.campusGrades => TpIcons.trophy,
      HomeWidgetId.campusStudyPlan => TpIcons.studyPlan,
      HomeWidgetId.campusBlackboard => TpIcons.graduation,
      HomeWidgetId.campusElrcRecordings => TpIcons.recordings,
      HomeWidgetId.campusEcourse => TpIcons.classroom,
      HomeWidgetId.campusCourseCatalog => TpIcons.course,
      HomeWidgetId.campusCourseBench => TpIcons.courseBench,
      HomeWidgetId.campusCertificates => TpIcons.document,
      HomeWidgetId.campusOaGym => TpIcons.gym,
      HomeWidgetId.campusStudentLeave => TpIcons.building,
      HomeWidgetId.campusHolidayTravel => TpIcons.luggage,
      HomeWidgetId.campusCounseling => TpIcons.counseling,
      HomeWidgetId.campusLibrary => TpIcons.library,
      HomeWidgetId.campusActivities => TpIcons.scan,
      HomeWidgetId.campusActivityVenues => TpIcons.building,
      HomeWidgetId.campusJobs => TpIcons.briefcase,
      HomeWidgetId.campusStudentAllowance => TpIcons.allowance,
      HomeWidgetId.campusPnpMinor => TpIcons.pnpMinor,
    };

/// Scope and lifecycle wrapper for the floating mobile drag-reorder proxy inside
/// [HomeMobileReorderList].
///
/// Exposes [animationOf] so [HomeEditableCardFrame] can render an iOS-style
/// lifted card directly around the card bounds (excluding outer list spacing),
/// and invokes [onDisposed] once the drop animation settles and the overlay
/// proxy unmounts cleanly.
class HomeMobileDragProxy extends StatefulWidget {
  const HomeMobileDragProxy({
    super.key,
    required this.animation,
    required this.child,
    this.onDisposed,
  });

  final Animation<double> animation;
  final Widget child;
  final VoidCallback? onDisposed;

  static Animation<double>? animationOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<_HomeMobileDragProxyScope>()
        ?.animation;
  }

  @override
  State<HomeMobileDragProxy> createState() => _HomeMobileDragProxyState();
}

class _HomeMobileDragProxyState extends State<HomeMobileDragProxy> {
  @override
  void dispose() {
    widget.onDisposed?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _HomeMobileDragProxyScope(
      animation: widget.animation,
      child: widget.child,
    );
  }
}

class _HomeMobileDragProxyScope extends InheritedWidget {
  const _HomeMobileDragProxyScope({
    required this.animation,
    required super.child,
  });

  final Animation<double> animation;

  @override
  bool updateShouldNotify(covariant _HomeMobileDragProxyScope oldWidget) =>
      oldWidget.animation != animation;
}

/// Wraps a Home dashboard widget with adaptive customization chrome:
///
/// - Mobile (`isDesktopMode == false`): touching and holding a card charges a
///   subtle scale-down + haptic + perimeter halo (`home.hold-halo-*`) and lifts
///   into continuous drag-to-reorder without interrupting immediate vertical
///   scroll swipes. In edit mode, the header toolbar exposes remove/options/drag
///   handle (`0ms`) while holding anywhere on the card body also drags cleanly.
/// - Desktop (`isDesktopMode == true`): right-clicking opens a context menu and
///   pressing/holding lets the parent drag directly with a quiet press cue; in
///   edit mode an editorial toolbar exposes move/swap/style/remove controls.
class HomeEditableCardFrame extends StatefulWidget {
  /// Deliberate long-press threshold outside Edit Mode on mobile so casual
  /// taps and thumb rests while reading never trigger card reorder.
  static const Duration mobileHoldDelay = Duration(milliseconds: 580);
  static const Duration mobileChargeDelay = Duration(milliseconds: 180);
  static const Duration mobileChargeDuration = Duration(milliseconds: 380);

  /// Deliberate long-press threshold outside Edit Mode on desktop/wide Bento.
  static const Duration desktopHoldDelay = Duration(milliseconds: 520);
  static const Duration desktopChargeDelay = Duration(milliseconds: 160);
  static const Duration desktopChargeDuration = Duration(milliseconds: 340);

  /// Shorter hold delay on the card body once already inside mobile Edit Mode
  /// (while the corner drag handle remains instant 0ms).
  static const Duration mobileEditBodyHoldDelay = Duration(milliseconds: 340);
  static const Duration mobileEditChargeDelay = Duration(milliseconds: 110);
  static const Duration mobileEditChargeDuration = Duration(milliseconds: 220);

  const HomeEditableCardFrame({
    super.key,
    required this.id,
    required this.index,
    required this.itemCount,
    required this.isEditing,
    required this.child,
    this.isDesktopMode = false,
    this.enableReorderDragHandle = false,
    this.column,
    this.campusCardStyle,
    this.onCampusCardStyleChanged,
    this.widgetSize,
    this.onSizeChanged,
    this.onConfigureQuickActions,
    this.onEnterEditMode,
    this.onMoveUp,
    this.onMoveDown,
    this.onSwapColumn,
    this.onRemove,
  });

  final HomeWidgetId id;
  final int index;
  final int itemCount;
  final bool isEditing;
  final Widget child;
  final bool isDesktopMode;
  final bool enableReorderDragHandle;
  final HomeBentoColumn? column;
  final HomeCampusCardStyle? campusCardStyle;
  final ValueChanged<HomeCampusCardStyle>? onCampusCardStyleChanged;
  final HomeWidgetSize? widgetSize;
  final ValueChanged<HomeWidgetSize>? onSizeChanged;
  final VoidCallback? onConfigureQuickActions;
  final VoidCallback? onEnterEditMode;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final VoidCallback? onSwapColumn;
  final VoidCallback? onRemove;

  @override
  State<HomeEditableCardFrame> createState() => _HomeEditableCardFrameState();
}

class _HomeEditableCardFrameState extends State<HomeEditableCardFrame>
    with SingleTickerProviderStateMixin {
  late final AnimationController _editCtrl;

  @override
  void initState() {
    super.initState();
    _editCtrl = AnimationController(
      vsync: this,
      value: widget.isEditing ? 1.0 : 0.0,
      duration: const Duration(milliseconds: 280),
      reverseDuration: const Duration(milliseconds: 220),
    );
  }

  bool get _reduceMotion =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  @override
  void didUpdateWidget(covariant HomeEditableCardFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isEditing != widget.isEditing) {
      if (_reduceMotion) {
        _editCtrl.value = widget.isEditing ? 1.0 : 0.0;
      } else if (widget.isEditing) {
        unawaited(_editCtrl.forward());
      } else {
        unawaited(_editCtrl.reverse());
      }
    }
  }

  @override
  void dispose() {
    _editCtrl.dispose();
    super.dispose();
  }
  Future<void> _showDesktopContextMenu(TapDownDetails details) async {
    final meta = homeWidgetMetaFor(widget.id);

    final action = await showAdaptiveContextMenu<String>(
      context: context,
      globalPosition: details.globalPosition,
      items: [
        if (!widget.isEditing && widget.onEnterEditMode != null)
          const AdaptiveContextMenuItem<String>(
            value: 'edit',
            icon: TpIcons.dashboard,
            sfSymbol: 'square.grid.2x2',
            label: '编辑主页布局',
          ),
        if (widget.id == HomeWidgetId.campusCard &&
            widget.campusCardStyle != null &&
            widget.onCampusCardStyleChanged != null)
          AdaptiveContextMenuItem<String>(
            value: 'toggle_card_style',
            icon: TpIcons.campusCard,
            sfSymbol: 'creditcard',
            label: widget.campusCardStyle == HomeCampusCardStyle.full
                ? '切换为精简校园卡'
                : '切换为完整校园卡',
          ),
        if (widget.id == HomeWidgetId.quickActions &&
            widget.onConfigureQuickActions != null)
          AdaptiveContextMenuItem<String>(
            value: 'configure_quick_actions',
            icon: TpIcons.sliders,
            sfSymbol: 'slider.horizontal.3',
            label: '定制${meta.title}',
          ),
        if (widget.onSwapColumn != null)
          AdaptiveContextMenuItem<String>(
            value: 'swap_column',
            icon: TpIcons.swapColumns,
            sfSymbol: 'arrow.left.arrow.right',
            label: widget.column == HomeBentoColumn.primary
                ? '移至副栏'
                : '移至主栏',
          ),
        if (widget.onRemove != null)
          AdaptiveContextMenuItem<String>(
            value: 'remove',
            icon: TpIcons.minus,
            sfSymbol: 'eye.slash',
            label: '隐藏${meta.title}',
            destructive: true,
          ),
      ],
    );

    if (!mounted || action == null) return;
    switch (action) {
      case 'edit':
        widget.onEnterEditMode?.call();
      case 'toggle_card_style':
        final next = widget.campusCardStyle == HomeCampusCardStyle.full
            ? HomeCampusCardStyle.compact
            : HomeCampusCardStyle.full;
        widget.onCampusCardStyleChanged?.call(next);
      case 'configure_quick_actions':
        widget.onConfigureQuickActions?.call();
      case 'swap_column':
        widget.onSwapColumn?.call();
      case 'remove':
        widget.onRemove?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final canMoveUp = widget.index > 0 && widget.onMoveUp != null;
    final canMoveDown =
        widget.index < widget.itemCount - 1 && widget.onMoveDown != null;
    final proxyAnimation =
        widget.isDesktopMode ? null : HomeMobileDragProxy.animationOf(context);
    final isProxy = proxyAnimation != null;

    final content = AbsorbPointer(
      absorbing: widget.isEditing || isProxy,
      child: widget.child,
    );

    if (isProxy && !widget.isEditing) {
      return _HomeDragProxyVisual(
        animation: proxyAnimation,
        borderRadius: BorderRadius.circular(TpTokens.radiusL),
        child: content,
      );
    }

    final dragHandleIcon = Icon(
      TpIcons.dragHandle,
      key: ValueKey('home.drag-handle-${widget.id.key}'),
      size: TpTokens.iconS,
      color: colors.textMuted,
    );

    final dragHandle = widget.enableReorderDragHandle && !isProxy
        ? Semantics(
            label: '拖动调整${homeWidgetMetaFor(widget.id).title}顺序',
            child: HomeMobileDragStartListener(
              index: widget.index,
              child: ColoredBox(
                color: Colors.transparent,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: TpTokens.space2 + 2,
                    vertical: TpTokens.space1 + 2,
                  ),
                  child: dragHandleIcon,
                ),
              ),
            ),
          )
        : TpTooltip(
            message: '拖动调整位置',
            child: MouseRegion(
              cursor: SystemMouseCursors.grab,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: TpTokens.space1,
                  vertical: TpTokens.space1,
                ),
                child: dragHandleIcon,
              ),
            ),
          );

    final canDelayedBodyDrag =
        !widget.isDesktopMode && widget.enableReorderDragHandle && !isProxy;
    const editDragDelay = HomeEditableCardFrame.mobileEditBodyHoldDelay;

    final Widget bodyContent;
    if (widget.isDesktopMode) {
      bodyContent = GestureDetector(
        behavior: HitTestBehavior.translucent,
        onSecondaryTapDown: widget.isEditing ? null : _showDesktopContextMenu,
        child: _HomeHoldAffordance(
          id: widget.id,
          enabled: !widget.isEditing,
          desktopMode: true,
          chargeDelay: HomeEditableCardFrame.desktopChargeDelay,
          chargeDuration: HomeEditableCardFrame.desktopChargeDuration,
          immediateScale: 0.995,
          chargedScale: 0.968,
          child: content,
        ),
      );
    } else if (!isProxy && (!widget.isEditing || canDelayedBodyDrag)) {
      bodyContent = HomeMobileDelayedDragStartListener(
        index: widget.index,
        delay: widget.isEditing
            ? editDragDelay
            : HomeEditableCardFrame.mobileHoldDelay,
        child: _HomeHoldAffordance(
          id: widget.id,
          enabled: true,
          desktopMode: false,
          chargeDelay: widget.isEditing
              ? HomeEditableCardFrame.mobileEditChargeDelay
              : HomeEditableCardFrame.mobileChargeDelay,
          chargeDuration: widget.isEditing
              ? HomeEditableCardFrame.mobileEditChargeDuration
              : HomeEditableCardFrame.mobileChargeDuration,
          immediateScale: widget.isEditing
              ? 0.992
              : (widget.id == HomeWidgetId.campusCard ? 0.992 : 0.986),
          chargedScale: widget.isEditing ? 0.968 : 0.955,
          child: content,
        ),
      );
    } else {
      bodyContent = content;
    }

    final frame = AnimatedBuilder(
      animation: _editCtrl,
      builder: (context, child) {
        final raw = isProxy && widget.isEditing ? 1.0 : _editCtrl.value;
        final t = _editCtrl.status == AnimationStatus.reverse
            ? Curves.easeOutCubic.transform(raw)
            : TgMotion.easeOutQuint.transform(raw);
        final showChrome = widget.isEditing || raw > 0.001;
        final pad = TpTokens.space2 * t;
        final radius = lerpDouble(TpTokens.radiusL, TpTokens.radiusL + 2, t)!;
        final bgAlpha = (colors.isDark ? 0.55 : 0.72) * t;
        final borderAlpha = (colors.isDark ? 0.45 : 0.30) * t;

        return DecoratedBox(
          decoration: t <= 0.001
              ? const BoxDecoration()
              : BoxDecoration(
                  color: colors.surfaceSubtle.withValues(alpha: bgAlpha),
                  borderRadius: BorderRadius.circular(radius),
                  border: Border.all(
                    color: colors.brandInk.withValues(alpha: borderAlpha),
                    width: 1.2,
                  ),
                ),
          child: Padding(
            padding: EdgeInsets.all(pad),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (showChrome)
                  ClipRect(
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      heightFactor: t.clamp(0.0, 1.0),
                      child: Opacity(
                        opacity: Curves.easeOut.transform(raw).clamp(0.0, 1.0),
                        child: Transform.translate(
                          offset: Offset(0, (1.0 - t) * -8.0),
                          child: Transform.scale(
                            scale: lerpDouble(0.95, 1.0, t)!,
                            alignment: Alignment.center,
                            child: IgnorePointer(
                              ignoring: !widget.isEditing,
                              child: Padding(
                                padding: const EdgeInsets.only(
                                  left: TpTokens.space1,
                                  right: TpTokens.space1,
                                  bottom: TpTokens.space2,
                                ),
                                child: _EditHeaderRow(
                                  id: widget.id,
                                  isDesktopMode: widget.isDesktopMode,
                                  column: widget.column,
                                  canMoveUp: canMoveUp,
                                  canMoveDown: canMoveDown,
                                  campusCardStyle: widget.campusCardStyle,
                                  onCampusCardStyleChanged:
                                      widget.onCampusCardStyleChanged,
                                  widgetSize: widget.widgetSize,
                                  onSizeChanged: widget.onSizeChanged,
                                  onConfigureQuickActions:
                                      widget.onConfigureQuickActions,
                                  onMoveUp: widget.onMoveUp,
                                  onMoveDown: widget.onMoveDown,
                                  onSwapColumn: widget.onSwapColumn,
                                  onRemove: widget.onRemove,
                                  dragHandle: dragHandle,
                                  delayedDragIndex:
                                      canDelayedBodyDrag ? widget.index : null,
                                  delayedDragDelay:
                                      canDelayedBodyDrag ? editDragDelay : null,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                child!,
              ],
            ),
          ),
        );
      },
      child: bodyContent,
    );

    if (isProxy) {
      return _HomeDragProxyVisual(
        animation: proxyAnimation,
        borderRadius: BorderRadius.circular(TpTokens.radiusL + 2),
        child: frame,
      );
    }
    return frame;
  }
}

class _HomeDragProxyVisual extends StatelessWidget {
  const _HomeDragProxyVisual({
    required this.animation,
    required this.borderRadius,
    required this.child,
  });

  final Animation<double> animation;
  final BorderRadius borderRadius;
  final Widget child;

  static final SpringSimulation _popOutSpring = SpringSimulation(
    const SpringDescription(mass: 1.0, stiffness: 420.0, damping: 24.0),
    0.0,
    1.0,
    3.2,
  );

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final reduceMotion =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    return IgnorePointer(
      child: Material(
        type: MaterialType.transparency,
        child: AnimatedBuilder(
          animation: animation,
          builder: (context, child) {
            final progress = animation.value.clamp(0.0, 1.0);
            final isDropping = animation.status == AnimationStatus.reverse;
            final double scale;
            final double liftY;
            final double visualT;
            if (reduceMotion) {
              scale = 1.0;
              liftY = 0.0;
              visualT = progress;
            } else if (isDropping) {
              final settleT = Curves.easeOutCubic.transform(progress);
              scale = lerpDouble(1.0, 1.032, settleT)!;
              liftY = lerpDouble(0.0, -6.0, settleT)!;
              visualT = settleT;
            } else {
              // Telegram-style spring pop-out from the compressed charged
              // hold scale (0.955) -> lively overshoot (~1.046) -> floating
              // rest scale (1.032).
              final springT = progress <= 0 || progress >= 1
                  ? progress
                  : _popOutSpring.x(progress * 0.34);
              scale = lerpDouble(0.955, 1.032, springT)!;
              liftY = lerpDouble(0.0, -6.0, springT.clamp(0.0, 1.25))!;
              visualT = springT.clamp(0.0, 1.0);
            }
            final opacity = lerpDouble(1.0, 0.96, visualT)!;

            return Transform.translate(
              offset: Offset(0, liftY),
              child: Transform.scale(
                scale: scale,
                alignment: Alignment.center,
                child: Opacity(
                  opacity: opacity,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: borderRadius,
                      boxShadow: [
                        if (visualT > 0.01) ...[
                          BoxShadow(
                            color: colors.textPrimary.withValues(
                              alpha: (colors.isDark ? 0.38 : 0.16) * visualT,
                            ),
                            blurRadius: 28 * visualT,
                            spreadRadius: 1 * visualT,
                            offset: Offset(0, 14 * visualT),
                          ),
                          BoxShadow(
                            color: colors.brandInk.withValues(
                              alpha: (colors.isDark ? 0.22 : 0.10) * visualT,
                            ),
                            blurRadius: 14 * visualT,
                            offset: Offset(0, 4 * visualT),
                          ),
                        ],
                      ],
                    ),
                    child: DecoratedBox(
                      position: DecorationPosition.foreground,
                      decoration: BoxDecoration(
                        borderRadius: borderRadius,
                        border: Border.all(
                          color: colors.brandInk.withValues(
                            alpha: (colors.isDark ? 0.56 : 0.42) * visualT,
                          ),
                          width: 1.5,
                        ),
                      ),
                      child: ClipRRect(
                        borderRadius: borderRadius,
                        child: child,
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
          child: child,
        ),
      ),
    );
  }
}

/// Passive touch/hold tactile affordance for Home dashboard widgets outside edit
/// mode. Never competes in the gesture arena so clicks and scrolling behave
/// identically while stationary holds feel responsive and alive.
class _HomeHoldAffordance extends StatefulWidget {
  const _HomeHoldAffordance({
    required this.id,
    required this.enabled,
    required this.desktopMode,
    required this.immediateScale,
    required this.chargedScale,
    required this.child,
    this.chargeDelay = const Duration(milliseconds: 120),
    this.chargeDuration = const Duration(milliseconds: 220),
  });

  final HomeWidgetId id;
  final bool enabled;
  final bool desktopMode;
  final double immediateScale;
  final double chargedScale;
  final Duration chargeDelay;
  final Duration chargeDuration;
  final Widget child;

  @override
  State<_HomeHoldAffordance> createState() => _HomeHoldAffordanceState();
}

class _HomeHoldAffordanceState extends State<_HomeHoldAffordance>
    with TickerProviderStateMixin {
  late final AnimationController _scale;
  late final AnimationController _charge;

  Timer? _chargeTimer;
  int? _activePointer;
  Offset? _downPosition;
  bool _pressed = false;
  bool _charging = false;

  bool get _reduceMotion =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  @override
  void initState() {
    super.initState();
    _scale = AnimationController.unbounded(vsync: this, value: 1.0);
    _charge = AnimationController(
      vsync: this,
      duration: widget.chargeDuration,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_reduceMotion && (_pressed || _charging)) {
      _resetImmediate();
    }
  }

  @override
  void didUpdateWidget(covariant _HomeHoldAffordance oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chargeDuration != widget.chargeDuration) {
      _charge.duration = widget.chargeDuration;
    }
    if (!widget.enabled) {
      _release();
    }
  }

  @override
  void dispose() {
    _chargeTimer?.cancel();
    _scale.dispose();
    _charge.dispose();
    super.dispose();
  }

  void _resetImmediate() {
    _chargeTimer?.cancel();
    _chargeTimer = null;
    _activePointer = null;
    _downPosition = null;
    _pressed = false;
    _charging = false;
    _scale.value = 1.0;
    _charge.value = 0.0;
  }

  void _onPointerDown(PointerDownEvent event) {
    if (!widget.enabled || _reduceMotion || _activePointer != null) return;
    if (event.kind == PointerDeviceKind.mouse &&
        event.buttons != kPrimaryMouseButton) {
      return;
    }
    _activePointer = event.pointer;
    _downPosition = event.position;
    _pressed = true;
    _charging = false;

    if (!widget.desktopMode && widget.immediateScale < 1.0) {
      unawaited(
        _scale.animateTo(
          widget.immediateScale,
          duration: const Duration(milliseconds: 75),
          curve: Curves.easeOutCubic,
        ),
      );
    }

    _chargeTimer?.cancel();
    _chargeTimer = Timer(widget.chargeDelay, _beginHoldCharge);
  }

  void _beginHoldCharge() {
    if (!mounted || !_pressed) return;
    _charging = true;
    if (!widget.desktopMode) {
      unawaited(AppHaptics.play(AppHaptics.selection));
    }
    unawaited(
      _scale.animateTo(
        widget.chargedScale,
        duration: widget.chargeDuration,
        curve: Curves.easeInOutCubic,
      ),
    );
    unawaited(_charge.forward(from: _charge.value));
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (!_pressed || event.pointer != _activePointer || _downPosition == null) {
      return;
    }
    if ((event.position - _downPosition!).distance > kTouchSlop) {
      _release();
    }
  }

  void _onPointerEnd(PointerEvent event) {
    if (event.pointer != _activePointer) return;
    _release();
  }

  void _release() {
    _chargeTimer?.cancel();
    _chargeTimer = null;
    _activePointer = null;
    _downPosition = null;
    if (!_pressed && !_charging) return;
    _pressed = false;
    _charging = false;
    if (!mounted) return;
    if (_reduceMotion) {
      _scale.value = 1.0;
      _charge.value = 0.0;
      return;
    }
    unawaited(
      _charge.animateBack(
        0.0,
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOutCubic,
      ),
    );
    unawaited(
      _scale
          .animateWith(
            SpringSimulation(TgSprings.glassLiftOff, _scale.value, 1.0, 0),
          )
          .whenComplete(() {
        if (mounted && !_pressed) _scale.value = 1.0;
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || _reduceMotion) {
      return widget.child;
    }
    final colors = context.tpColors;

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onPointerDown,
      onPointerMove: _onPointerMove,
      onPointerUp: _onPointerEnd,
      onPointerCancel: _onPointerEnd,
      child: AnimatedBuilder(
        animation: Listenable.merge([_scale, _charge]),
        builder: (context, child) {
          final rawScale = _scale.value;
          final scale = (rawScale - 1.0).abs() < 1e-4 ? 1.0 : rawScale;
          final progress = _charge.value;

          return Transform.scale(
            scale: scale,
            alignment: Alignment.center,
            child: Stack(
              fit: StackFit.passthrough,
              clipBehavior: Clip.none,
              children: [
                child!,
                if (progress > 0.01)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: DecoratedBox(
                        key: ValueKey('home.hold-halo-${widget.id.key}'),
                        decoration: BoxDecoration(
                          borderRadius:
                              BorderRadius.circular(TpTokens.radiusM),
                          color: colors.brandSoft
                              .withValues(alpha: 0.14 * progress),
                          border: Border.all(
                            color: colors.brandInk
                                .withValues(alpha: 0.45 * progress),
                            width: 1.5,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: colors.brandInk
                                  .withValues(alpha: 0.12 * progress),
                              blurRadius: 10 * progress,
                              spreadRadius: 0.5 * progress,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
        child: widget.child,
      ),
    );
  }
}

class _EditHeaderRow extends StatelessWidget {
  const _EditHeaderRow({
    required this.id,
    required this.isDesktopMode,
    required this.column,
    required this.canMoveUp,
    required this.canMoveDown,
    required this.campusCardStyle,
    required this.onCampusCardStyleChanged,
    required this.widgetSize,
    required this.onSizeChanged,
    required this.onConfigureQuickActions,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onSwapColumn,
    required this.onRemove,
    required this.dragHandle,
    this.delayedDragIndex,
    this.delayedDragDelay,
  });

  final HomeWidgetId id;
  final bool isDesktopMode;
  final HomeBentoColumn? column;
  final bool canMoveUp;
  final bool canMoveDown;
  final HomeCampusCardStyle? campusCardStyle;
  final ValueChanged<HomeCampusCardStyle>? onCampusCardStyleChanged;
  final HomeWidgetSize? widgetSize;
  final ValueChanged<HomeWidgetSize>? onSizeChanged;
  final VoidCallback? onConfigureQuickActions;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final VoidCallback? onSwapColumn;
  final VoidCallback? onRemove;
  final Widget dragHandle;
  final int? delayedDragIndex;
  final Duration? delayedDragDelay;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final meta = homeWidgetMetaFor(id);

    Widget titleRegion = Row(
      children: [
        Icon(homeWidgetIcon(id), size: TpTokens.iconXs, color: colors.brandInk),
        const SizedBox(width: TpTokens.space1 + 2),
        Expanded(
          child: Text(
            meta.title,
            style: TpTypography.cardMeta(colors).copyWith(
              color: colors.textPrimary,
              fontWeight: FontWeight.w600,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );

    if (delayedDragIndex != null && delayedDragDelay != null) {
      titleRegion = HomeMobileDelayedDragStartListener(
        index: delayedDragIndex!,
        delay: delayedDragDelay!,
        child: ColoredBox(
          color: Colors.transparent,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: titleRegion,
          ),
        ),
      );
    }

    return Row(
      children: [
        if (onRemove != null) ...[
          _RemoveWidgetButton(
            widgetId: id,
            title: meta.title,
            onPressed: onRemove!,
          ),
          const SizedBox(width: TpTokens.space1 + 2),
        ],
        Expanded(child: titleRegion),
        if (id == HomeWidgetId.campusCard &&
            campusCardStyle != null &&
            onCampusCardStyleChanged != null) ...[
          const SizedBox(width: TpTokens.space1),
          _CampusCardStyleSegmented(
            current: campusCardStyle!,
            onChanged: onCampusCardStyleChanged!,
          ),
        ],
        if (id.sizes.isNotEmpty && widgetSize != null && onSizeChanged != null)
          AdaptivePopupMenuButton<HomeWidgetSize>(
            key: ValueKey('home.widget-size-${id.key}'),
            tooltip: '${meta.title}尺寸',
            label: widgetSize!.label,
            padding: EdgeInsets.zero,
            initialValue: widgetSize,
            onSelected: onSizeChanged!,
            items: [
              for (final size in id.sizes)
                AdaptivePopupMenuItem<HomeWidgetSize>(
                  key: ValueKey('home.widget-size-${id.key}-${size.name}'),
                  value: size,
                  label: size.label,
                  icon: size == widgetSize
                      ? TpIcons.checkCircle
                      : TpIcons.circle,
                  checked: size == widgetSize,
                ),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: TpTokens.space2,
                vertical: TpTokens.space3,
              ),
              child: Text(widgetSize!.label, style: TpTypography.cardMeta(colors)),
            ),
          ),
        if (id == HomeWidgetId.quickActions &&
            onConfigureQuickActions != null) ...[
          const SizedBox(width: TpTokens.space1),
          _ToolbarChipButton(
            key: const ValueKey('home.configure-quick-actions'),
            icon: TpIcons.sliders,
            label: '定制',
            onTap: onConfigureQuickActions!,
          ),
        ],
        if (isDesktopMode) ...[
          _SmallIconAction(
            key: ValueKey('home.move-up-${id.key}'),
            icon: TpIcons.arrowUp,
            tooltip: '上移',
            onPressed: canMoveUp ? onMoveUp : null,
          ),
          _SmallIconAction(
            key: ValueKey('home.move-down-${id.key}'),
            icon: TpIcons.arrowDown,
            tooltip: '下移',
            onPressed: canMoveDown ? onMoveDown : null,
          ),
          if (onSwapColumn != null)
            _SmallIconAction(
              key: ValueKey('home.swap-column-${id.key}'),
              icon: TpIcons.swapColumns,
              tooltip:
                  column == HomeBentoColumn.primary ? '移至副栏' : '移至主栏',
              onPressed: onSwapColumn,
            ),
        ],
        dragHandle,
      ],
    );
  }
}

class _RemoveWidgetButton extends StatelessWidget {
  const _RemoveWidgetButton({
    required this.widgetId,
    required this.title,
    required this.onPressed,
  });

  final HomeWidgetId widgetId;
  final String title;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return SizedBox(
      width: 32,
      height: 32,
      child: Center(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.dangerRed
                .withValues(alpha: colors.isDark ? 0.22 : 0.12),
            shape: BoxShape.circle,
          ),
          child: TpIconButton(
            key: ValueKey('home.remove-${widgetId.key}'),
            icon: TpIcons.minus,
            size: 24,
            iconSize: 14,
            color: colors.dangerRed,
            tooltip: '移除$title',
            semanticLabel: '移除$title',
            onPressed: () {
              unawaited(AppHaptics.play(AppHaptics.lightImpact));
              onPressed();
            },
          ),
        ),
      ),
    );
  }
}

class _CampusCardStyleSegmented extends StatelessWidget {
  const _CampusCardStyleSegmented({
    required this.current,
    required this.onChanged,
  });

  final HomeCampusCardStyle current;
  final ValueChanged<HomeCampusCardStyle> onChanged;

  void _select(HomeCampusCardStyle next) {
    if (current == next) return;
    unawaited(AppHaptics.play(AppHaptics.selection));
    onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: '校园卡样式',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          TpChip(
            key: const ValueKey('home.campus-card-style-compact'),
            label: '精简',
            variant: TpChipVariant.choice,
            selected: current == HomeCampusCardStyle.compact,
            onTap: () => _select(HomeCampusCardStyle.compact),
          ),
          const SizedBox(width: TpTokens.space1),
          TpChip(
            key: const ValueKey('home.campus-card-style-full'),
            label: '完整',
            variant: TpChipVariant.choice,
            selected: current == HomeCampusCardStyle.full,
            onTap: () => _select(HomeCampusCardStyle.full),
          ),
        ],
      ),
    );
  }
}

class _ToolbarChipButton extends StatelessWidget {
  const _ToolbarChipButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TpButton(
      label: label,
      icon: icon,
      variant: TpButtonVariant.secondary,
      size: TpButtonSize.small,
      pill: true,
      onPressed: () {
        unawaited(AppHaptics.play(AppHaptics.lightImpact));
        onTap();
      },
    );
  }
}

class _SmallIconAction extends StatelessWidget {
  const _SmallIconAction({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return TpIconButton(
      icon: icon,
      size: 24,
      iconSize: 14,
      color: colors.textSecondary,
      tooltip: tooltip,
      semanticLabel: tooltip,
      onPressed: onPressed,
    );
  }
}
