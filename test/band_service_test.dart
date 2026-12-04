import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/services/band_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/band');
  const events = MethodChannel('test/band_events');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late BandService service;
  late List<String> calls;
  late Future<Object?> Function(MethodCall) respond;

  Map<String, Object?> connected(String name) => {
        'serviceConnected': true,
        'nodeId': name,
        'nodeName': name,
        'permissionGranted': true,
        'wearAppInstalled': true,
      };

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    calls = [];
    respond = (call) async => connected('小米手环9');
    messenger.setMockMethodCallHandler(channel, (call) {
      calls.add(call.method);
      return respond(call);
    });
    messenger.setMockMethodCallHandler(events, (_) async => null);
    service = BandService(
      method: channel,
      events: const EventChannel('test/band_events'),
      timeout: const Duration(milliseconds: 30),
    );
  });
  tearDown(() async {
    await service.stop();
    service.dispose();
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(events, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test('constructing or reading the service never starts vendor discovery', () async {
    expect(service.hasDevice, false);
    await service.refresh();
    expect(calls, isEmpty);
  });

  test('opening twice shares initialization; closing releases the native connection', () async {
    await Future.wait([service.start(), service.start()]);
    expect(calls, ['refresh']);
    expect(service.nodeName, '小米手环9');
    await service.stop();
    expect(calls, ['refresh', 'disconnect']);
    expect(service.hasDevice, false);
    expect(service.serviceConnected, false);
  });

  test('missing companion reports a failure and allows a subsequent retry', () async {
    respond = (_) async => throw PlatformException(
          code: 'SERVICE_UNAVAILABLE',
          message: '请先安装或启用小米运动健康，再重新连接',
        );
    await service.start();
    expect(service.lastError, contains('安装'));
    expect(service.hasDevice, false);
    respond = (_) async => connected('小米手环9');
    await service.refresh();
    expect(service.lastError, isNull);
    expect(service.hasDevice, true);
  });

  test('no vendor callback times out; retry wins over a late old response', () async {
    final old = Completer<Object?>();
    respond = (_) => old.future;
    final start = service.start();
    await Future<void>.delayed(Duration.zero);
    await start;
    expect(service.lastError, contains('未响应'));
    expect(service.hasDevice, false);
    respond = (_) async => connected('小米手环9 Pro');
    final retry = service.refresh();
    await Future<void>.delayed(Duration.zero);
    await retry;
    old.complete(connected('小米手环9'));
    await Future<void>.delayed(Duration.zero);
    expect(service.nodeName, '小米手环9 Pro');
    expect(service.lastError, isNull);
  });

  test('closing while discovery waits cannot restore the old device', () async {
    final old = Completer<Object?>();
    respond = (call) async => call.method == 'refresh' ? old.future : null;
    final start = service.start();
    await Future<void>.delayed(Duration.zero);
    final stopped = service.stop();
    await Future<void>.delayed(Duration.zero);
    await stopped;
    old.complete(connected('小米手环9'));
    await Future<void>.delayed(Duration.zero);
    await start;
    expect(service.hasDevice, false);
    expect(service.serviceConnected, false);
  });

  test('iOS never starts Xiaomi SDK channels', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await service.start();
    expect(calls, isEmpty);
  });
}
