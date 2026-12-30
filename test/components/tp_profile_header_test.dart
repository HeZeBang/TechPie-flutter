import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/components.dart';

void main() {
  testWidgets(
    'TpCutoutTarget.detect distinguishes hardware cutout, Dynamic Island, punch-hole, and flat topEdge',
    (tester) async {
      late TpCutoutTarget detected;

      Future<void> pumpDetect(MediaQueryData data) async {
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: data,
              child: Builder(
                builder: (context) {
                  detected = TpCutoutTarget.detect(context);
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        );
      }

      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        // 1. Hardware DisplayFeatureType.cutout (left-corner punch-hole)
        await pumpDetect(
          const MediaQueryData(
            size: Size(390, 844),
            viewPadding: EdgeInsets.only(top: 36),
            displayFeatures: <DisplayFeature>[
              DisplayFeature(
                bounds: Rect.fromLTWH(28, 6, 24, 24),
                type: DisplayFeatureType.cutout,
                state: DisplayFeatureState.unknown,
              ),
            ],
          ),
        );
        expect(detected.kind, TpCutoutKind.punchHole);
        expect(detected.hasCameraCutout, isTrue);
        expect(detected.anchor.dx, closeTo(40.0, 0.5));
        expect(detected.anchor.dy, closeTo(18.0, 0.5));

        // 2. Dynamic Island inferred from tall safe area (59dp)
        await pumpDetect(
          const MediaQueryData(
            size: Size(393, 852),
            viewPadding: EdgeInsets.only(top: 59),
          ),
        );
        expect(detected.kind, TpCutoutKind.dynamicIsland);
        expect(detected.anchor.dx, closeTo(196.5, 0.5));

        // 3. Standard centered Android punch-hole (36dp)
        await pumpDetect(
          const MediaQueryData(
            size: Size(412, 915),
            viewPadding: EdgeInsets.only(top: 36),
          ),
        );
        expect(detected.kind, TpCutoutKind.punchHole);
        expect(detected.anchor.dx, closeTo(206.0, 0.5));
        expect(detected.anchor.dy, closeTo(18.0, 0.5));

        // 4. Flat screen without cutout (24dp classic status bar)
        await pumpDetect(
          const MediaQueryData(
            size: Size(390, 844),
            viewPadding: EdgeInsets.only(top: 24),
          ),
        );
        expect(detected.kind, TpCutoutKind.topEdge);
        expect(detected.hasCameraCutout, isFalse);
        expect(detected.anchor.dy, 0.0);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }

      // 5. Desktop always uses topEdge even if padding is present.
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        await pumpDetect(
          const MediaQueryData(
            size: Size(1280, 800),
            viewPadding: EdgeInsets.only(top: 38),
          ),
        );
        expect(detected.kind, TpCutoutKind.topEdge);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets(
    'TpProfileAbsorptionOverlay blurs avatar into cutout, glides title to top-left, and respects Reduce Motion',
    (tester) async {
      final scroll = ValueNotifier<double>(0.0);
      addTearDown(scroll.dispose);

      const cutout = TpCutoutTarget(
        kind: TpCutoutKind.punchHole,
        anchor: Offset(195, 18),
        width: 26,
        height: 26,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 390,
              height: 600,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: TpProfileAbsorptionOverlay(
                      scrollOffset: scroll,
                      restAvatarTop: 58,
                      avatarName: '张同学',
                      title: '张同学',
                      subtitle: 'GeekPie Uni-Auth',
                      badge: const TpBadge(
                        label: '在线',
                        tone: TpBadgeTone.success,
                      ),
                      dockedTitleCenterY: 32,
                      dockedTitleLeft: 16,
                      dockedTitleRight: 56,
                      online: true,
                      cutoutOverride: cutout,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      final restAvatarRect = tester.getRect(
        find.byKey(TpProfileAbsorptionOverlay.floatingAvatarKey),
      );
      final restTitleRect = tester.getRect(
        find.byKey(TpProfileAbsorptionOverlay.floatingTitleKey),
      );
      final restSubRect = tester.getRect(
        find.byKey(TpProfileAbsorptionOverlay.floatingSubtitleKey),
      );
      expect(
        restAvatarRect.width,
        closeTo(TpProfileHeader.defaultAvatarSize, 0.5),
      );
      // Both title and subtitle start horizontally centered at rest.
      expect(restTitleRect.center.dx, closeTo(195.0, 2.0));
      expect(restSubRect.center.dx, closeTo(195.0, 2.0));
      expect(
        find.byKey(TpProfileAbsorptionOverlay.absorptionAuraKey),
        findsNothing,
      );
      expect(
        TpProfileAbsorptionOverlay.blurSigmaForProgress(0.0),
        0.0,
      );
      expect(find.byKey(TpAvatar.onlineDotKey), findsOneWidget);

      // Early scroll: green online dot smoothly fades & scales out rather than
      // popping abruptly.
      scroll.value = 19;
      await tester.pump();
      final earlyDotOpacity = tester
          .widget<Opacity>(
            find.ancestor(
              of: find.byKey(TpAvatar.onlineDotKey),
              matching: find.byType(Opacity),
            ).first,
          )
          .opacity;
      expect(earlyDotOpacity, greaterThan(0.1));
      expect(earlyDotOpacity, lessThan(0.95));

      // Mid-collapse: avatar shrinks, rises toward cutout, gains Gaussian blur
      // and soft absorption aura, while title + subtitle glide toward top-left
      // and the online dot has finished dissolving out.
      scroll.value = 80;
      await tester.pump();
      expect(find.byKey(TpAvatar.onlineDotKey), findsNothing);
      final midAvatarRect = tester.getRect(
        find.byKey(TpProfileAbsorptionOverlay.floatingAvatarKey),
      );
      final midTitleRect = tester.getRect(
        find.byKey(TpProfileAbsorptionOverlay.floatingTitleKey),
      );
      final midSubRect = tester.getRect(
        find.byKey(TpProfileAbsorptionOverlay.floatingSubtitleKey),
      );
      expect(midAvatarRect.width, lessThan(restAvatarRect.width));
      expect(midAvatarRect.center.dy, lessThan(restAvatarRect.center.dy));
      expect(midTitleRect.left, lessThan(restTitleRect.left));
      expect(midTitleRect.center.dy, lessThan(restTitleRect.center.dy));
      expect(midSubRect.left, lessThan(restSubRect.left));
      expect(midSubRect.center.dy, lessThan(restSubRect.center.dy));
      expect(
        find.byKey(TpProfileAbsorptionOverlay.absorptionAuraKey),
        findsOneWidget,
      );
      expect(find.byType(ImageFiltered), findsOneWidget);
      expect(
        TpProfileAbsorptionOverlay.blurSigmaForProgress(0.65),
        greaterThan(2.0),
      );

      // Fully collapsed: avatar finishes absorbing into cutout while both
      // title and subtitle ('GeekPie Uni-Auth' + '在线') stay docked cleanly
      // at top-left (x == 16) as a two-line header.
      scroll.value = 150;
      await tester.pump();
      expect(
        find.byKey(TpProfileAbsorptionOverlay.floatingAvatarKey),
        findsNothing,
      );
      final dockedTitleRect = tester.getRect(
        find.byKey(TpProfileAbsorptionOverlay.floatingTitleKey),
      );
      final dockedSubRect = tester.getRect(
        find.byKey(TpProfileAbsorptionOverlay.floatingSubtitleKey),
      );
      expect(dockedTitleRect.left, closeTo(16.0, 1.0));
      expect(dockedSubRect.left, closeTo(16.0, 1.0));
      expect(dockedTitleRect.center.dy, lessThan(dockedSubRect.center.dy));
      expect(dockedTitleRect.center.dy, closeTo(23.5, 2.0));
      expect(dockedSubRect.center.dy, closeTo(42.5, 2.0));

      // Under Reduce Motion: blur sigma and soft aura stay off mid-collapse.
      expect(
        TpProfileAbsorptionOverlay.blurSigmaForProgress(
          0.65,
          reduceMotion: true,
        ),
        0.0,
      );
      scroll.value = 66;
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Scaffold(
              body: SizedBox(
                width: 390,
                height: 600,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: TpProfileAbsorptionOverlay(
                        scrollOffset: scroll,
                        restAvatarTop: 48,
                        avatarName: '张同学',
                        title: '张同学',
                        dockedTitleCenterY: 32,
                        dockedTitleLeft: 16,
                        cutoutOverride: cutout,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      expect(
        find.byKey(TpProfileAbsorptionOverlay.absorptionAuraKey),
        findsNothing,
      );
      expect(find.byType(ImageFiltered), findsNothing);
    },
  );

  testWidgets('TpProfileHeaderSkeleton matches TpProfileHeader height closely', (
    tester,
  ) async {
    final realKey = GlobalKey();
    final skelKey = GlobalKey();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              KeyedSubtree(
                key: realKey,
                child: const TpProfileHeader(
                  title: '张同学',
                  avatarName: '张同学',
                  subtitle: 'GeekPie Uni-Auth',
                  badge: TpBadge(label: '在线', tone: TpBadgeTone.success),
                ),
              ),
              KeyedSubtree(
                key: skelKey,
                child: const TpProfileHeaderSkeleton(),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    expect(
      (tester.getSize(find.byKey(realKey)).height -
              tester.getSize(find.byKey(skelKey)).height)
          .abs(),
      lessThanOrEqualTo(6.0),
    );
  });

  testWidgets(
    'TpProfileSnapScrollPhysics snaps back to 0 or forward to snapExtent instead of resting mid-collapse',
    (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      const double snapExtent = 140.0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView.builder(
              controller: controller,
              physics: const TpProfileSnapScrollPhysics(snapExtent: snapExtent),
              itemCount: 30,
              itemExtent: 60,
              itemBuilder: (_, i) => Text('Item $i'),
            ),
          ),
        ),
      );

      // Small slow drag (~30% of snapExtent) snaps cleanly back to 0.0.
      final gesture1 = await tester.startGesture(const Offset(200, 400));
      await gesture1.moveBy(const Offset(0, -42));
      await tester.pump();
      await gesture1.up();
      await tester.pumpAndSettle();
      expect(controller.offset, closeTo(0.0, 0.5));

      // Deeper slow drag (~70% of snapExtent) snaps cleanly forward to snapExtent.
      final gesture2 = await tester.startGesture(const Offset(200, 400));
      await gesture2.moveBy(const Offset(0, -98));
      await tester.pump();
      await gesture2.up();
      await tester.pumpAndSettle();
      expect(controller.offset, closeTo(snapExtent, 1.0));
    },
  );
}
