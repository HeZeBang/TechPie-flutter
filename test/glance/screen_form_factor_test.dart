import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/models/screen_form_factor.dart';
import 'package:techpie/services/screen_form_factor_service.dart';

ScreenFormFactorInfo _info({
  bool miui = true,
  bool flip = false,
  bool rear = false,
  bool multiWindow = false,
  int displayId = 0,
  String manufacturer = 'Xiaomi',
}) {
  return ScreenFormFactorInfo(
    isMiuiOrHyperOs: miui,
    isFlipDevice: flip,
    isRearDevice: rear,
    displayId: displayId,
    windowWidthPx: 900,
    windowHeightPx: 600,
    density: 2.75,
    densityDpi: 440,
    isDefaultDisplay: displayId == 0,
    isInMultiWindowMode: multiWindow,
    model: 'test',
    manufacturer: manufacturer,
    sdkInt: 36,
  );
}

void main() {
  group('ScreenFormFactorInfo.fromMap', () {
    test('parses native values and keeps bad density usable', () {
      final info = ScreenFormFactorInfo.fromMap(const {
        'isMiuiOrHyperOs': true,
        'isFlipDevice': true,
        'isRearDevice': false,
        'displayId': 0,
        'windowWidthPx': 1392,
        'windowHeightPx': 1208,
        'density': 2.75,
        'densityDpi': 440,
        'isDefaultDisplay': true,
        'isInMultiWindowMode': false,
        'model': 'MIX Flip',
        'manufacturer': 'Xiaomi',
        'sdkInt': 36,
      });
      expect(info.isFlipDevice, isTrue);
      expect(info.isMiuiOrHyperOs, isTrue);
      expect(info.windowWidthDp, closeTo(506.18, 0.01));
      expect(info.density, 2.75);
    });

    test('defaults a zero density to 1 instead of dividing by zero', () {
      final info = ScreenFormFactorInfo.fromMap(const {'density': 0});
      expect(info.density, 1);
      expect(info.windowWidthDp, 0);
    });
  });

  group('classifyGlanceSurface', () {
    test('rear-capable phone on its main display stays full', () {
      expect(
        classifyGlanceSurface(
          logicalSize: const Size(400, 800),
          info: _info(rear: true),
          enabled: true,
        ),
        GlanceSurface.none,
      );
    });

    test('rear display is detected by display id', () {
      expect(
        classifyGlanceSurface(
          logicalSize: const Size(340, 210),
          info: _info(rear: true, displayId: 1),
          enabled: true,
        ),
        GlanceSurface.rear,
      );
    });

    test('secondary small landscape requires the Xiaomi rear-device flag', () {
      expect(
        classifyGlanceSurface(
          logicalSize: const Size(340, 210),
          info: _info(displayId: 1),
          enabled: true,
        ),
        GlanceSurface.none,
      );
      expect(
        classifyGlanceSurface(
          logicalSize: const Size(340, 210),
          info: _info(rear: true, displayId: 1),
          enabled: true,
        ),
        GlanceSurface.rear,
      );
    });

    test('rear-device flag does not classify a full-size external display', () {
      expect(
        classifyGlanceSurface(
          logicalSize: const Size(1920, 1080),
          info: _info(rear: true, displayId: 2),
          enabled: true,
        ),
        GlanceSurface.none,
      );
    });

    test('split-screen windows never become a glance surface', () {
      expect(
        classifyGlanceSurface(
          logicalSize: const Size(506, 439),
          info: _info(flip: true, multiWindow: true),
          enabled: true,
        ),
        GlanceSurface.none,
      );
      expect(
        classifyGlanceSurface(
          logicalSize: const Size(340, 210),
          info: _info(rear: true, displayId: 2, multiWindow: true),
          enabled: true,
        ),
        GlanceSurface.none,
      );
    });

    test('non-MIUI external display remains the full app', () {
      expect(
        classifyGlanceSurface(
          logicalSize: const Size(340, 210),
          info: _info(miui: false, displayId: 1),
          enabled: true,
        ),
        GlanceSurface.none,
      );
    });

    test('non-Xiaomi external display remains the full app', () {
      expect(
        classifyGlanceSurface(
          logicalSize: const Size(340, 210),
          info: _info(displayId: 1, manufacturer: 'Google'),
          enabled: true,
        ),
        GlanceSurface.none,
      );
    });

    test('flip cover is the wide near-square 1392x1208 panel', () {
      expect(
        classifyGlanceSurface(
          logicalSize: const Size(506, 439),
          info: _info(flip: true),
          enabled: true,
        ),
        GlanceSurface.cover,
      );
    });

    test('flip inner screen stays full', () {
      expect(
        classifyGlanceSurface(
          logicalSize: const Size(700, 900),
          info: _info(flip: true),
          enabled: true,
        ),
        GlanceSurface.none,
      );
      // The real inner panel, landscape: 2912x1224 px at 440dpi. It must not
      // be mistaken for the wide cover panel.
      expect(
        classifyGlanceSurface(
          logicalSize: const Size(1059, 445),
          info: _info(flip: true),
          enabled: true,
        ),
        GlanceSurface.none,
      );
    });

    test('small split-screen on a normal phone stays full', () {
      expect(
        classifyGlanceSurface(
          logicalSize: const Size(300, 700),
          info: _info(),
          enabled: true,
        ),
        GlanceSurface.none,
      );
    });

    test('disabled setting and missing info both mean none', () {
      expect(
        classifyGlanceSurface(
          logicalSize: const Size(294, 506),
          info: _info(flip: true),
          enabled: false,
        ),
        GlanceSurface.none,
      );
      expect(
        classifyGlanceSurface(
          logicalSize: const Size(294, 506),
          info: null,
          enabled: true,
        ),
        GlanceSurface.none,
      );
    });
  });

  group('ScreenFormFactorService', () {
    test('startup and widget initialization share the first probe', () async {
      final probe = Completer<ScreenFormFactorInfo?>();
      var loads = 0;
      final service = ScreenFormFactorService(
        loader: () {
          loads++;
          return probe.future;
        },
        androidOverride: true,
      );
      addTearDown(service.dispose);

      final startup = service.initialize();
      final widget = service.initialize();
      probe.complete(null);
      await Future.wait([startup, widget]);
      await service.initialize();
      expect(service.isReady, isTrue);
      expect(loads, 1);
    });

    test('queued display changes publish and complete with the latest probe', () async {
      final first = Completer<ScreenFormFactorInfo?>();
      final latest = Completer<ScreenFormFactorInfo?>();
      final latestStarted = Completer<void>();
      var loads = 0;
      final service = ScreenFormFactorService(
        loader: () {
          if (++loads == 1) return first.future;
          latestStarted.complete();
          return latest.future;
        },
        androidOverride: true,
      );
      addTearDown(service.dispose);
      final published = <ScreenFormFactorInfo?>[];
      service.addListener(() => published.add(service.info));

      final initial = service.initialize();
      var completed = false;
      final fold = service.refresh().then((_) => completed = true);
      final resume = service.refresh();
      first.complete(_info(rear: true, displayId: 1));
      await latestStarted.future;
      expect(completed, isFalse);
      expect(service.isReady, isFalse);
      expect(published, isEmpty);

      final mainDisplay = _info(rear: true);
      latest.complete(mainDisplay);
      await Future.wait<void>([initial, fold, resume]);
      expect(loads, 2);
      expect(published, [mainDisplay]);
    });

    test('is unsupported until a supported device is confirmed', () async {
      final service = ScreenFormFactorService(
        loader: () async => _info(),
        androidOverride: true,
      );

      expect(service.supported, isFalse);
      expect(service.isReady, isFalse);
      await service.refresh();
      expect(service.supported, isFalse);
      expect(service.isReady, isTrue);

      service.dispose();
    });

    test('supports only confirmed flip or rear devices', () async {
      for (final info in [_info(flip: true), _info(rear: true)]) {
        final service = ScreenFormFactorService(
          loader: () async => info,
          androidOverride: true,
        );

        await service.refresh();
        expect(service.supported, isTrue);
        service.dispose();
      }
    });

    test(
      'does not support matching flags from non-Xiaomi Android devices',
      () async {
        final service = ScreenFormFactorService(
          loader: () async => _info(flip: true, manufacturer: 'Google'),
          androidOverride: true,
        );

        await service.refresh();
        expect(service.supported, isFalse);
        service.dispose();
      },
    );

    test('loads and notifies only when the answer changes', () async {
      var loads = 0;
      final first = _info(flip: true);
      final service = ScreenFormFactorService(
        loader: () async {
          loads++;
          return first;
        },
        androidOverride: true,
      );
      var notifications = 0;
      service.addListener(() => notifications++);

      await service.refresh();
      expect(service.info, first);
      expect(loads, 1);
      expect(notifications, 1);

      await service.refresh();
      expect(loads, 2);
      expect(notifications, 1);

      service.dispose();
    });

    test('retries a missing plugin once and then gives up', () async {
      var loads = 0;
      final service = ScreenFormFactorService(
        loader: () async {
          loads++;
          throw MissingPluginException('not registered');
        },
        androidOverride: true,
      );
      await service.refresh();
      expect(loads, 2);
      expect(service.info, isNull);
      service.dispose();
    });

    test('does not touch the channel off Android', () async {
      var loads = 0;
      final service = ScreenFormFactorService(
        loader: () async {
          loads++;
          return _info();
        },
        androidOverride: false,
      );
      await service.refresh();
      expect(loads, 0);
      expect(service.info, isNull);
      service.dispose();
    });
  });
}
