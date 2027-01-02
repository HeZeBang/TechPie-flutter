import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/widgets/elrc_player_route.dart';

void main() {
  testWidgets(
    'iOS protects video drags from pop and keeps edge back below video',
    (tester) async {
      final navigator = GlobalKey<NavigatorState>();
      final video = GlobalKey();
      var progress = 0.0;
      await tester.pumpWidget(
        CupertinoApp(
          navigatorKey: navigator,
          home: const SizedBox.expand(),
        ),
      );
      final route = elrcPlayerRoute<void>(
        builder: (context) {
          registerElrcVideoBounds(context, video);
          return Column(
            children: [
              const SizedBox(height: 70),
              SizedBox(
                key: video,
                height: 200,
                width: double.infinity,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragUpdate: (details) => progress += details.delta.dx,
                ),
              ),
              const Expanded(child: ColoredBox(color: CupertinoColors.white)),
            ],
          );
        },
      );
      unawaited(navigator.currentState!.push(route));
      await tester.pumpAndSettle();

      final cancelled = await tester.startGesture(const Offset(1, 269));
      expect(route.popGestureEnabled, isFalse);
      await cancelled.cancel();
      expect(route.popGestureEnabled, isTrue);

      final scrub = await tester.startGesture(const Offset(1, 265));
      await scrub.moveBy(const Offset(60, 2));
      await scrub.moveBy(const Offset(550, 155));
      await scrub.up();
      await tester.pumpAndSettle();
      expect(progress, greaterThan(500));
      expect(route.isCurrent, isTrue);

      await tester.dragFrom(const Offset(1, 340), const Offset(700, 0));
      await tester.pumpAndSettle();
      expect(navigator.currentState!.canPop(), isFalse);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'other platforms keep adaptive navigation',
    (tester) async {
      expect(
        elrcPlayerRoute<void>(builder: (_) => const SizedBox()),
        isA<MaterialPageRoute<void>>(),
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
