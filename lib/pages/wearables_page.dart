import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../models/wearable_device.dart';
import '../services/band_service.dart';
import '../services/service_provider.dart';
import '../services/storage_service.dart';
import '../theme/theme.dart';
import '../widgets/adaptive_alert_dialog.dart';
import '../widgets/adaptive_navigation_scaffold.dart';
import '../widgets/adaptive_option_sheet.dart';
import '../widgets/adaptive_page_navigation.dart';
import '../widgets/app_shell/app_shell_metrics.dart';
import '../widgets/blurred_app_bar.dart';
import '../widgets/design_system/design_system.dart';
import '../widgets/ios/ios_native_navigation_bar.dart';
import 'band_settings_page.dart';
import 'huawei_watch_page.dart';
import 'watch_settings_page.dart';

/// 穿戴设备列表：右上角添加，长按删除。
class WearablesPage extends StatefulWidget {
  const WearablesPage({super.key, this.storage});

  final StorageService? storage;

  static bool get isSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  State<WearablesPage> createState() => _WearablesPageState();
}

class _WearablesPageState extends State<WearablesPage> {
  bool _loaded = false;
  List<WearableDevice> _devices = const [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _loaded = true;
    _devices = _load();
  }

  StorageService get _storage => widget.storage ?? ServiceProvider.of(context).storageService;

  List<WearableDevice> _load() {
    final stored = _storage.storedWearableDevices;
    final isApplePlatform = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    if (stored != null) {
      return stored.where((device) => !isApplePlatform && device.isXiaomi).toList();
    }
    // Apple/Huawei routes are fixed entries; only Xiaomi models are user-added.
    return const [];
  }

  Future<void> _save() async {
    await _storage.setWearableDevices(_devices);
  }

  Future<void> _addDevice() async {
    final options = <WearableDevice>[
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) ...[
        huaweiWatchDevice,
        ...wearableBandCatalog,
      ],
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) appleWatchDevice,
    ];
    final selected = await showAdaptiveOptionSheet<WearableDevice>(
      context: context,
      title: '添加穿戴设备',
      options: [
        for (final device in options) AdaptiveOptionItem(value: device, label: device.name),
      ],
    );
    if (selected == null || !mounted) return;
    if (!selected.isXiaomi) {
      await _openDevice(selected);
      return;
    }
    setState(() => _devices = [..._devices, selected]);
    await _save();
  }

  Future<void> _removeDevice(int index) async {
    final device = _devices[index];
    final confirmed = await showAdaptiveAlertDialog<bool>(
      context: context,
      title: '删除 ${device.name}？',
      message: '只从本机列表移除，不影响小米运动健康中的设备绑定。',
      actions: [
        const AdaptiveAlertAction(label: '取消', value: false),
        const AdaptiveAlertAction(label: '删除', value: true, isDestructive: true),
      ],
    );
    if (confirmed != true || !mounted) return;
    // 按位置删除：同型号可重复添加（const 目录项实例相同，不能按 id/实例删）。
    setState(
      () => _devices = [
        ..._devices.take(index),
        ..._devices.skip(index + 1),
      ],
    );
    await _save();
  }

  Future<void> _openDevice(WearableDevice device) async {
    await pushAdaptivePage<void>(
      context,
      builder: (_) => device.isAppleWatch
          ? const WatchSettingsPage()
          : device.isHuaweiWatch
              ? const HuaweiWatchPage()
              : BandSettingsPage(device: device),
    );
  }

  String _subtitle(WearableDevice device) {
    if (device.isAppleWatch) return '校园卡付款与同步';
    if (device.isHuaweiWatch) return '通过华为运动健康连接';
    final node = BandService.instance.nodeName;
    if (matchesConnectedNode(device, node)) return '已连接 · $node';
    return '通过小米运动健康连接';
  }

  @override
  Widget build(BuildContext context) {
    final topInset = AdaptiveNavigationScaffold.contentTopInsetOf(context);
    return Scaffold(
      backgroundColor: context.tpColors.canvas,
      extendBodyBehindAppBar: AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
      appBar: AdaptiveNavigationScaffold.adaptiveBar(
        ios: () => IosNativeNavigationBar(
          title: '穿戴设备',
          leadingItems: const [
            IosNativeNavigationBarItem(
              id: 'back',
              title: 'Settings',
              sfSymbol: 'chevron.left',
              accessibilityLabel: '返回 Settings',
            ),
          ],
          trailingItems: const [
            IosNativeNavigationBarItem(
              id: 'add',
              title: 'Add',
              sfSymbol: 'plus',
              accessibilityLabel: '添加设备',
            ),
          ],
          onItemPressed: (id) {
            if (id == 'back') {
              unawaited(maybePopAdaptivePage<void>(context));
            } else if (id == 'add') {
              unawaited(_addDevice());
            }
          },
        ),
        material: () => BlurredAppBar(
          title: const Text('穿戴设备'),
          actions: [
            IconButton(
              tooltip: '添加设备',
              icon: const Icon(TpIcons.add),
              onPressed: () => unawaited(_addDevice()),
            ),
          ],
        ),
      ),
      body: ListenableBuilder(
        listenable: BandService.instance,
        builder: (context, _) => ListView(
          padding: EdgeInsets.fromLTRB(
            TpTokens.pageHorizontalPadding,
            topInset + TpTokens.space3,
            TpTokens.pageHorizontalPadding,
            AppShellMetrics.bottomContentPaddingOf(context),
          ),
          children: [
            TpPageBody(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TpSectionCard(
                    title: '穿戴设备',
                    children: [
                      if (defaultTargetPlatform == TargetPlatform.android)
                        TpListRow(
                          key: const ValueKey('wearables.huawei'),
                          title: 'Huawei Watch',
                          subtitle: '通过华为运动健康连接',
                          icon: TpIcons.watch,
                          showChevron: true,
                          onTap: () => unawaited(_openDevice(huaweiWatchDevice)),
                        ),
                      if (defaultTargetPlatform == TargetPlatform.iOS)
                        TpListRow(
                          key: const ValueKey('wearables.apple'),
                          title: 'Apple Watch',
                          subtitle: '校园卡付款与同步',
                          icon: TpIcons.watch,
                          showChevron: true,
                          onTap: () => unawaited(_openDevice(appleWatchDevice)),
                        ),
                      for (final entry in _devices.asMap().entries)
                        GestureDetector(
                          onLongPress: () => unawaited(_removeDevice(entry.key)),
                          child: TpListRow(
                            title: entry.value.name,
                            icon: TpIcons.linkedAccounts,
                            subtitle: _subtitle(entry.value),
                            showChevron: true,
                            onTap: () => unawaited(_openDevice(entry.value)),
                            trailing: IconButton(
                              icon: const Icon(TpIcons.delete),
                              tooltip: '移除设备',
                              onPressed: () => unawaited(_removeDevice(entry.key)),
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (_devices.isEmpty && defaultTargetPlatform == TargetPlatform.android) ...[
                    const SizedBox(height: TpTokens.sectionGap),
                    const TpStateCard.empty(
                      title: '暂未添加小米设备',
                      icon: TpIcons.watch,
                      message: '点击右上角 + 添加设备；需先在小米运动健康中完成配对。',
                    ),
                  ],
                  if (defaultTargetPlatform == TargetPlatform.android) ...[
                    const SizedBox(height: TpTokens.sectionGap),
                    const TpStateCard(
                      title: '小米通信（实验）',
                      icon: TpIcons.info,
                      message: '小米通信仅在设备详情打开时连接。手机课前提醒无需穿戴设备，可在设置中单独开启。',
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
