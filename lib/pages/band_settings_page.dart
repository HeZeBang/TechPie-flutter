import 'dart:async';

import 'package:flutter/material.dart';

import '../models/wearable_device.dart';
import '../services/band_service.dart';
import '../services/service_provider.dart';
import '../theme/theme.dart';
import '../widgets/adaptive_navigation_scaffold.dart';
import '../widgets/app_shell/app_shell_metrics.dart';
import '../widgets/blurred_app_bar.dart';
import '../widgets/design_system/design_system.dart';

class BandSettingsPage extends StatelessWidget {
  const BandSettingsPage({super.key, required this.device});
  final WearableDevice device;

  @override
  Widget build(BuildContext context) {
    final services = ServiceProvider.of(context);
    final band = BandService.instance..attach(services.scheduleService, services.assignmentService);
    return Scaffold(
      backgroundColor: context.tpColors.canvas,
      extendBodyBehindAppBar: AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
      appBar: BlurredAppBar(title: Text(device.name)),
      body: BandSettingsContent(device: device, service: band),
    );
  }
}

/// The Xiaomi connection exists only while this page is open.
class BandSettingsContent extends StatefulWidget {
  const BandSettingsContent({super.key, required this.device, required this.service});
  final WearableDevice device;
  final BandService service;

  @override
  State<BandSettingsContent> createState() => _BandSettingsContentState();
}

class _BandSettingsContentState extends State<BandSettingsContent> with WidgetsBindingObserver {
  bool _busy = true;
  BandService get _band => widget.service;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(
      _band.start().whenComplete(() {
        if (mounted) setState(() => _busy = false);
      }),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_run(_band.refresh));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_band.stop());
    super.dispose();
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await operation();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final top = AdaptiveNavigationScaffold.contentTopInsetOf(context, extra: TpTokens.space3);
    return ListenableBuilder(
      listenable: _band,
      builder: (context, _) {
        final matched = matchesConnectedNode(widget.device, _band.nodeName);
        return ListView(
          padding: EdgeInsets.fromLTRB(
            TpTokens.pageHorizontalPadding,
            top,
            TpTokens.pageHorizontalPadding,
            AppShellMetrics.bottomContentPaddingOf(context),
          ),
          children: [
            TpPageBody(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const TpStateCard(
                    icon: TpIcons.info,
                    title: '小米穿戴通信（实验）',
                    message: '仅提供连接、授权和消息测试。完整腕端课表与付款界面尚未交付；手机课前提醒可直接在设置中开启，无需连接手环。',
                  ),
                  const SizedBox(height: TpTokens.sectionGap),
                  TpSectionCard(
                    title: '连接状态',
                    children: [
                      TpListRow(
                        title: '小米运动健康',
                        value: _band.serviceConnected ? '已连接' : '未连接',
                        showDivider: true,
                      ),
                      TpListRow(
                        title: '当前设备',
                        subtitle: _band.nodeName ?? '请先在小米运动健康中完成配对',
                        showDivider: true,
                      ),
                      TpListRow(
                        title: '通信授权',
                        value: _band.permissionGranted ? '已授权' : '未授权',
                        showDivider: true,
                      ),
                      TpListRow(
                        title: '手环应用',
                        value: switch (_band.wearAppInstalled) {
                          true => '已安装',
                          false => '未安装',
                          null => '未确认',
                        },
                      ),
                    ],
                  ),
                  if (_band.lastError != null) ...[
                    const SizedBox(height: TpTokens.sectionGap),
                    TpStateCard.error(title: '连接未完成', message: _band.lastError),
                  ],
                  if (_band.hasDevice && !matched) ...[
                    const SizedBox(height: TpTokens.sectionGap),
                    const TpStateCard(
                      title: '设备型号不匹配',
                      icon: TpIcons.warning,
                      message: '当前连接的设备与列表条目不同，请返回选择对应设备。',
                    ),
                  ],
                  const SizedBox(height: TpTokens.sectionGap),
                  TpSectionCard(
                    title: '通信操作',
                    children: [
                      TpListRow(
                        title: _busy ? '正在连接…' : '刷新连接',
                        icon: TpIcons.refresh,
                        showDivider: true,
                        onTap: _busy ? null : () => unawaited(_run(_band.refresh)),
                      ),
                      TpListRow(
                        title: '申请通信授权',
                        icon: TpIcons.lock,
                        showDivider: true,
                        onTap: !_busy && matched
                            ? () => unawaited(_run(_band.requestPermission))
                            : null,
                      ),
                      TpListRow(
                        title: '发送测试消息',
                        icon: TpIcons.externalLink,
                        showDivider: true,
                        subtitle: '需要已安装并打开的兼容手环应用；收到 pong 才表示消息往返成功',
                        onTap: !_busy && matched && _band.permissionGranted
                            ? () => unawaited(_run(_band.sendTest))
                            : null,
                      ),
                      TpListRow(
                        title: '发送测试通知',
                        icon: TpIcons.bellRing,
                        onTap: !_busy && matched && _band.permissionGranted
                            ? () => unawaited(_run(_band.sendTestNotification))
                            : null,
                      ),
                    ],
                  ),
                  const SizedBox(height: TpTokens.sectionGap),
                  TpSectionCard(
                    title: '最近通信',
                    children: [
                      TpListRow(
                        title: '消息往返',
                        value: _band.lastPongAt == null ? '尚未收到 pong' : '已收到 pong',
                      ),
                      for (final message in _band.messages.take(8)) TpListRow(title: message),
                    ],
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
