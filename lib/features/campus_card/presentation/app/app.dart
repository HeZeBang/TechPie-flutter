import 'dart:async';

import 'package:cupertino_native_better/cupertino_native_better.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:techpie/components/components.dart';
import 'package:techpie/utils/platform.dart';

import '../../../../widgets/adaptive_page_navigation.dart';
import '../../app/app_providers.dart';
import '../../domain/models/auth_models.dart';
import '../screens/card_manage_screen.dart';
import '../screens/login_screen.dart';
import '../screens/payment_code_page.dart';
import '../screens/session_restore_screen.dart';
import '../theme/theme.dart';
import 'navigation.dart';

/// Campus-card feature root.
///
/// The host owns the app theme, locale, chrome and the page the feature is shown
/// on; this widget owns the feature's *page stack* and its colors. The stack is a
/// plain [Navigator] — no router, no route table — whose pages are pushed with
/// the host's own route policy ([adaptivePageRoute]), so a page inside the
/// feature moves, draws and pops like a page anywhere else in TechPie. Because
/// the stack lives inside the feature's `ProviderScope`, the pages and any sheet
/// or dialog they show read the feature's providers directly.
///
/// The first page is a gate rather than a redirect: while the local session is
/// being read there is nothing to decide (the old router waited on the same
/// future), a signed-in account gets the screen the host asked for, and anything
/// else gets the sign-in screen. Losing the account then drops the pages above
/// the gate, exactly as the old redirect did.
class CampusCardFeature extends ConsumerStatefulWidget {
  const CampusCardFeature({super.key});

  @override
  ConsumerState<CampusCardFeature> createState() => _CampusCardFeatureState();
}

class _CampusCardFeatureState extends ConsumerState<CampusCardFeature> {
  final _navigatorKey = GlobalKey<NavigatorState>();
  final _nativeChromeObserver = CNTabBarRouteObserver();
  late final HeroController _heroController =
      MaterialApp.createMaterialHeroController();
  late final _InnerNavigatorObserver _depthObserver =
      _InnerNavigatorObserver(_handleCanPopChanged);
  bool _canPopInnerNavigator = false;
  void Function()? _unregister;

  void _handleCanPopChanged(bool canPop) {
    if (!mounted || _canPopInnerNavigator == canPop) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _canPopInnerNavigator != canPop) {
          setState(() => _canPopInnerNavigator = canPop);
        }
      });
    } else {
      setState(() => _canPopInnerNavigator = canPop);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Observe visibility above the feature's Navigator: inner pages can reuse
    // this target, but a kept-alive tab must not intercept taps while hidden.
    _unregister?.call();
    _unregister = TickerMode.valuesOf(context).enabled
        ? ref.read(homeWidgetPortProvider)?.registerPaymentTarget(_openPay)
        : null;
  }

  @override
  void dispose() {
    _unregister?.call();
    _heroController.dispose();
    super.dispose();
  }

  Future<void> _openPay() async {
    if (!mounted) return;
    Navigator.of(context, rootNavigator: true)
        .popUntil((route) => route is! PopupRoute);
    await goToCampusCardPay(_navigatorKey.currentContext!, ref);
    await WidgetsBinding.instance.endOfFrame;
  }

  @override
  Widget build(BuildContext context) {
    final hostTheme = Theme.of(context);
    final dark = hostTheme.brightness == Brightness.dark;

    return Theme(
      data: GeekPayTheme.inherit(hostTheme),
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
          statusBarBrightness: dark ? Brightness.dark : Brightness.light,
          systemNavigationBarColor: hostTheme.scaffoldBackgroundColor,
          systemNavigationBarIconBrightness:
              dark ? Brightness.light : Brightness.dark,
          systemNavigationBarContrastEnforced: false,
        ),
        // A system back pops the feature's own pages while it has any, and only
        // then reaches the host — which is what pops the feature itself.
        child: NavigatorPopHandler<Object?>(
          enabled: _canPopInnerNavigator,
          onPopWithResult: (_) {
            unawaited(_navigatorKey.currentState?.maybePop());
          },
          child: HeroControllerScope(
            controller: _heroController,
            child: Navigator(
              key: _navigatorKey,
              observers: [_nativeChromeObserver, _depthObserver],
              onGenerateRoute: (settings) => adaptivePageRoute<Object?>(
                settings: settings,
                builder: (_) => const _EntryGate(),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

final class _InnerNavigatorObserver extends NavigatorObserver {
  _InnerNavigatorObserver(this._onCanPopChanged);

  final ValueChanged<bool> _onCanPopChanged;
  int _activeRoutes = 0;

  void _notify() => _onCanPopChanged(_activeRoutes > 1);

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _activeRoutes++;
    _notify();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (_activeRoutes > 0) _activeRoutes--;
    _notify();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (_activeRoutes > 0) _activeRoutes--;
    _notify();
  }
}

/// The feature's first page, and the only thing that depends on the account
/// state: it rebuilds in place, so the gate is never a route of its own.
final class _EntryGate extends ConsumerWidget {
  const _EntryGate();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authControllerProvider);
    final snapshot = auth.valueOrNull;
    final entry =
        CampusCardHostScope.maybeEntryOf(context) ??
        ref.watch(campusCardEntryProvider);

    ref.listen(authControllerProvider, (previous, next) {
      if (next.valueOrNull?.state == AuthState.authenticated) return;
      // Everything the feature pushed above this page goes; the page itself stays
      // (it is the sign-in screen now). Matching this page's own route rather
      // than a route name keeps that right whether the host pushed the feature or
      // mounted it as a route of its own — and it can never pop the page under it.
      final here = ModalRoute.of(context);
      if (here == null) return;
      Navigator.of(context).popUntil((route) => identical(route, here));
    });

    // A credential that could not be read is not a missing one: the binding is
    // still saved, so this is the retry surface rather than the sign-in page.
    if (snapshot == null && auth.hasError) return const SessionRestoreScreen();

    return switch (snapshot?.state) {
      // Nothing read yet. Paint the host-themed surface immediately to avoid
      // exposing an unpainted frame, and only show a subtle indicator if local
      // session restore takes longer than a brief threshold.
      null => const _SessionRestoreWaitingPage(),
      AuthState.authenticated => KeyedSubtree(
          key: ValueKey(snapshot?.session?.subjectId),
          child: entry == CampusCardEntry.cardManagement
              ? const CardManageScreen()
              : const PaymentCodePage(),
        ),
      // Only a genuinely missing account is a sign-in: an expired session (or one
      // that could not be read) means the saved binding is still there, so the
      // restore screen offers the retry that fixes it instead of asking for the
      // OPENID again.
      AuthState.signedOut ||
      AuthState.unconfigured ||
      AuthState.signingIn =>
        const LoginScreen(),
      _ => const SessionRestoreScreen(),
    };
  }
}

final class _SessionRestoreWaitingPage extends StatefulWidget {
  const _SessionRestoreWaitingPage();

  static const Duration _indicatorDelay = Duration(milliseconds: 150);

  @override
  State<_SessionRestoreWaitingPage> createState() =>
      _SessionRestoreWaitingPageState();
}

final class _SessionRestoreWaitingPageState
    extends State<_SessionRestoreWaitingPage> {
  Timer? _indicatorTimer;
  bool _showIndicator = false;

  @override
  void initState() {
    super.initState();
    _indicatorTimer = Timer(_SessionRestoreWaitingPage._indicatorDelay, () {
      if (!mounted) return;
      setState(() => _showIndicator = true);
    });
  }

  @override
  void dispose() {
    _indicatorTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: _showIndicator
          ? Center(
              child: isIos()
                  ? const CupertinoActivityIndicator(radius: 12)
                  : const TpCircularProgress(size: 24, strokeWidth: 2.5),
            )
          : const SizedBox.shrink(),
    );
  }
}
