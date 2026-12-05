import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/tp_icons.dart';
import '../../../theme/tp_tokens.dart';
import '../../campus_card/app/app_providers.dart';
import '../../campus_card/app/app_runtime.dart';
import '../../campus_card/core/config/payment_code_preferences.dart';
import '../../campus_card/domain/models/auth_models.dart';
import '../../campus_card/domain/models/card_models.dart';
import '../../campus_card/domain/models/payment_models.dart';
import '../../campus_card/domain/ports/bill_ports.dart';
import '../../campus_card/presentation/theme/theme.dart';
import '../../campus_card/presentation/theme/tokens.dart';
import '../../campus_card/presentation/widgets/apple_wallet_components.dart';
import '../../campus_card/presentation/widgets/payment_code_qr.dart';
import 'glance_payment_card.dart';
import 'glance_widgets.dart';

/// Online payment code for the cover / rear screen.
///
/// This view deliberately watches only authentication, the card summary and
/// the online payment controller. Offline codes stay in the full campus-card
/// page so glancing at the small screen can never spend an offline use.
class GlancePaymentView extends StatefulWidget {
  const GlancePaymentView({
    super.key,
    required this.runtime,
    this.hideBalance = false,
    this.spendingAlertPort,
    this.onPaymentCompleted,
  });

  final AppRuntime runtime;
  final bool hideBalance;
  final SpendingAlertPort? spendingAlertPort;
  final FutureOr<void> Function()? onPaymentCompleted;

  @override
  State<GlancePaymentView> createState() => _GlancePaymentViewState();
}

class _GlancePaymentViewState extends State<GlancePaymentView> {
  // The full app keeps its campus-card providers alive while offstage. Keep
  // the glance controllers separate, including their brightness preference.
  late final _container = ProviderContainer(overrides: _overrides);

  List<Override> get _overrides => [
        appRuntimeProvider.overrideWithValue(widget.runtime),
        spendingAlertPortProvider.overrideWithValue(widget.spendingAlertPort),
        maximizePaymentCodeBrightnessProvider.overrideWith(
          () => MaximizePaymentCodeBrightnessController.fixed(false),
        ),
      ];

  @override
  void didUpdateWidget(covariant GlancePaymentView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.runtime != widget.runtime ||
        oldWidget.spendingAlertPort != widget.spendingAlertPort) {
      _container.updateOverrides(_overrides);
    }
  }

  @override
  void dispose() {
    _container.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return UncontrolledProviderScope(
      container: _container,
      child: Builder(
        builder: (context) {
          final host = Theme.of(context);
          return Theme(
            data: GeekPayTheme.inherit(host),
            child: _GlancePaymentBody(
              hideBalance: widget.hideBalance,
              onPaymentCompleted: widget.onPaymentCompleted,
            ),
          );
        },
      ),
    );
  }
}

/// The small surface must never change the main display's brightness.
class _GlancePaymentBody extends ConsumerStatefulWidget {
  const _GlancePaymentBody({
    required this.hideBalance,
    this.onPaymentCompleted,
  });

  final bool hideBalance;
  final FutureOr<void> Function()? onPaymentCompleted;

  @override
  ConsumerState<_GlancePaymentBody> createState() => _GlancePaymentBodyState();
}

class _GlancePaymentBodyState extends ConsumerState<_GlancePaymentBody>
    with WidgetsBindingObserver {
  bool _tickerEnabled = true;
  bool _foreground = true;
  bool _entered = false;
  int _revision = 0;
  PaymentCodeNotifier? _paymentNotifier;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _foreground = WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _scheduleSync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    // Backgrounding can stop frame delivery. Release the payment controller
    // immediately instead of waiting for a post-frame callback.
    final revision = ++_revision;
    unawaited(_applyActivity(revision));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _scheduleSync() {
    final revision = ++_revision;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_applyActivity(revision));
    });
  }

  Future<void> _applyActivity(int revision) async {
    if (!mounted || revision != _revision) return;
    final auth = ref.read(authControllerProvider).valueOrNull;
    final authenticated = auth?.state == AuthState.authenticated;
    final shouldRun = _tickerEnabled && _foreground && authenticated;
    if (shouldRun == _entered) return;
    final notifier = _getPaymentNotifier();
    if (shouldRun) {
      _entered = true;
      try {
        await notifier.enter(online: true);
        if (ref.read(paymentCodeControllerProvider).phase == PaymentCodePhase.failed) {
          _entered = false;
        }
      } catch (_) {
        _entered = false;
      }
    } else {
      _entered = false;
      await notifier.leave();
    }
    if (mounted && revision == _revision) setState(() {});
  }

  PaymentCodeNotifier _getPaymentNotifier() {
    final existing = _paymentNotifier;
    if (existing != null) return existing;
    final notifier = ref.read(paymentCodeControllerProvider.notifier);
    _paymentNotifier = notifier;
    return notifier;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(authControllerProvider, (_, __) => _scheduleSync());
    ref.listen(paymentCodeControllerProvider, (previous, next) {
      if (next.phase == PaymentCodePhase.succeeded &&
          previous?.phase != PaymentCodePhase.succeeded) {
        unawaited(_refreshAfterPayment());
      }
    });
    final auth = ref.watch(authControllerProvider);
    final card = ref.watch(cardControllerProvider);
    final payment = ref.watch(paymentCodeControllerProvider);

    final snapshot = auth.valueOrNull;
    if (snapshot == null) {
      if (auth.hasError) {
        return const GlanceMessage(
          icon: TpIcons.campusCard,
          title: '校园卡状态不可用',
          subtitle: '请展开手机重试',
        );
      }
      return const GlanceLoading(label: '正在读取校园卡…');
    }

    switch (snapshot.state) {
      case AuthState.signingIn:
        return const GlanceLoading(label: '正在登录校园卡…');
      case AuthState.authenticated:
        break;
      case AuthState.expired:
        return const GlanceMessage(
          icon: TpIcons.clock,
          title: '校园卡登录已过期',
          subtitle: '请展开手机，在完整 App 中重新登录',
        );
      case AuthState.signedOut:
      case AuthState.unconfigured:
        return const GlanceMessage(
          icon: TpIcons.campusCard,
          title: '校园卡未登录',
          subtitle: '请展开手机，在完整 App 中登录',
        );
    }

    final cardValue = card.valueOrNull;
    final cardBlocked = cardValue != null && !cardValue.status.permitsPayment;
    final balance = !widget.hideBalance && cardValue != null && cardValue.detailsAvailable
        ? formatMoneyFen(cardValue.balance.value)
        : null;

    if (payment.phase == PaymentCodePhase.activationRequired) {
      return const GlanceMessage(
        icon: TpIcons.wifiOff,
        title: '付款码未开通',
        subtitle: '请在完整 App 中完成开通',
      );
    }

    if (payment.phase == PaymentCodePhase.succeeded && payment.result != null) {
      return _PaymentSuccess(result: payment.result!);
    }

    final frame = payment.frame;
    if (payment.phase == PaymentCodePhase.failed || frame == null) {
      if (payment.phase == PaymentCodePhase.failed) {
        return GlanceMessage(
          icon: TpIcons.qrCode,
          title: '付款码加载失败',
          subtitle: payment.message,
          action: TextButton(
            onPressed: () => unawaited(_retry()),
            child: const Text('重试'),
          ),
        );
      }
      return const GlanceLoading(label: '正在生成付款码…');
    }

    final disconnected = payment.connectionState == PaymentConnectionState.disconnected;
    final hint = disconnected
        ? '网络已断开，轻触重试'
        : cardBlocked
            ? '校园卡状态异常'
            : payment.phase == PaymentCodePhase.refreshing
                ? '正在刷新…'
                : '轻触二维码刷新';

    return GlancePaymentCard(
      payload: frame.qrPayload,
      binaryPayload: frame.rawQrCode.startsWith('5638'),
      statusLabel: '在线付款码',
      balanceText: balance,
      hint: hint,
      countdown: PaymentCodeCountdown(
        generation: payment.generation,
        active: _entered,
        style: TextStyle(
          fontSize: 10,
          color: GpTokens.campusRed.withValues(alpha: 0.62),
        ),
      ),
      onTap: () => unawaited(_refresh()),
    );
  }

  Future<void> _retry() async {
    if (!_entered) {
      _entered = true;
      final notifier = _getPaymentNotifier();
      await notifier.enter(online: true);
      if (ref.read(paymentCodeControllerProvider).phase == PaymentCodePhase.failed) {
        _entered = false;
      }
    } else {
      final notifier = _getPaymentNotifier();
      await notifier.refresh();
    }
    if (mounted) setState(() {});
  }

  Future<void> _refresh() async {
    if (!_entered) return;
    final notifier = _getPaymentNotifier();
    await notifier.refresh();
  }

  Future<void> _refreshAfterPayment() async {
    final cardRefresh = ref.read(cardControllerProvider.notifier).refresh();
    ref.invalidate(transactionDetailProvider);
    final historyRefresh = ref.read(accountHistoryRefreshProvider).refresh(fresh: true);
    await Future.wait<void>([
      cardRefresh.then<void>((_) {}, onError: (Object _) {}),
      historyRefresh.then<void>((_) {}, onError: (Object _) {}),
    ]);
    await widget.onPaymentCompleted?.call();
  }
}

class _PaymentSuccess extends StatelessWidget {
  const _PaymentSuccess({required this.result});

  final TransactionResult result;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: GpTokens.cardCanvas,
        borderRadius: BorderRadius.circular(TpTokens.radiusM),
      ),
      padding: const EdgeInsets.all(16),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(TpIcons.checkCircle, size: 44, color: scheme.tertiary),
            const SizedBox(height: 8),
            const Text(
              '支付成功',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: GpTokens.campusRed,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              formatMoneyFen(result.amount.value, fixedDecimals: true),
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                color: GpTokens.campusRed,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            if (result.merchantName != null) ...[
              const SizedBox(height: 3),
              Text(
                result.merchantName!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10,
                  color: GpTokens.campusRed.withValues(alpha: 0.62),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
