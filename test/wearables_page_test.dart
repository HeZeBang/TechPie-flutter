import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/models/wearable_device.dart';
import 'package:techpie/pages/band_settings_page.dart';
import 'package:techpie/pages/wearables_page.dart';
import 'package:techpie/services/band_service.dart';
import 'package:techpie/services/storage_service.dart';
import 'package:techpie/widgets/design_system/tp_list_row.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const bandChannel = MethodChannel('techpie/band');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late StorageService storage;
  late List<String> bandCalls;

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues({});
    storage = StorageService(await SharedPreferences.getInstance());
    bandCalls = [];
    messenger.setMockMethodCallHandler(bandChannel, (call) async {
      bandCalls.add(call.method);
      return null;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(bandChannel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Android hub keeps Huawei available and lists it in the add chooser', (tester) async {
    await tester.pumpWidget(MaterialApp(home: WearablesPage(storage: storage)));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('wearables.huawei')), findsOneWidget);
    expect(find.byKey(const ValueKey('wearables.apple')), findsNothing);
    expect(bandCalls, isEmpty);
    await tester.tap(find.byTooltip('添加设备'));
    await tester.pumpAndSettle();
    expect(find.text('Huawei Watch'), findsNWidgets(2));
    expect(find.text('小米手环9'), findsOneWidget);
    expect(bandCalls, isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('iOS hub has exactly one Apple entry even with old stored entries', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await storage
        .setWearableDevices([appleWatchDevice, appleWatchDevice, wearableBandCatalog.first]);
    await tester.pumpWidget(MaterialApp(home: WearablesPage(storage: storage)));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('wearables.apple')), findsOneWidget);
    expect(find.text('Apple Watch'), findsOneWidget);
    expect(find.text('Huawei Watch'), findsNothing);
    expect(find.text(wearableBandCatalog.first.name), findsNothing);
    expect(bandCalls, isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Xiaomi page reports missing companion and remains retryable', (tester) async {
    const events = MethodChannel('test/page_band_events');
    messenger.setMockMethodCallHandler(events, (_) async => null);
    messenger.setMockMethodCallHandler(bandChannel, (_) async {
      throw PlatformException(code: 'SERVICE_UNAVAILABLE', message: '请先安装小米运动健康');
    });
    final service = BandService(events: const EventChannel('test/page_band_events'));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BandSettingsContent(
            device: wearableBandCatalog.first,
            service: service,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('请先安装小米运动健康'), findsOneWidget);
    final refresh = tester.widget<TpListRow>(find.widgetWithText(TpListRow, '刷新连接'));
    expect(refresh.onTap, isNotNull);
    expect(find.text('同步离线支付凭证'), findsNothing);
    expect(find.text('上课提醒'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 13));
    await tester.pumpAndSettle();
    await service.stop();
    service.dispose();
    messenger.setMockMethodCallHandler(events, null);
    debugDefaultTargetPlatformOverride = null;
  });
}
