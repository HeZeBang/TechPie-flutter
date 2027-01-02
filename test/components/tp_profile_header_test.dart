import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/components.dart';
import 'package:techpie/theme/theme.dart';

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
      scroll.value = 14;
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

      // Mid-collapse: avatar shrinks uniformly as a 1:1 circle, rises toward
      // the cutout with metaball absorption engaged, while title + subtitle
      // glide toward top-left without colliding with the avatar and the online
      // dot has finished dissolving out.
      scroll.value = 76;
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
      expect(midAvatarRect.width, closeTo(midAvatarRect.height, 0.5));
      expect(midAvatarRect.center.dy, lessThan(restAvatarRect.center.dy));
      expect(midTitleRect.left, lessThan(restTitleRect.left));
      expect(midTitleRect.center.dy, lessThan(restTitleRect.center.dy));
      expect(midTitleRect.top, greaterThanOrEqualTo(midAvatarRect.bottom));
      expect(midSubRect.left, lessThan(restSubRect.left));
      expect(midSubRect.center.dy, lessThan(restSubRect.center.dy));
      expect(
        find.byKey(TpProfileAbsorptionOverlay.absorptionAuraKey),
        findsOneWidget,
      );
      expect(
        TpProfileAbsorptionOverlay.blurSigmaForProgress(0.65),
        greaterThan(3.0),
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

      // Under Reduce Motion: blur sigma and metaball absorption stay off.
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

  testWidgets(
    'TpProfileAbsorptionOverlay shrinks uniformly into punch-hole, Dynamic Island, and past flat top edges without title collision',
    (tester) async {
      Future<(Rect avatar, Rect title)> pumpAt(
        TpCutoutTarget target,
        double progress, {
        double restAvatarTop = 64,
        double dockedTitleCenterY = 64,
        Widget? customAvatar,
      }) async {
        final scroll = ValueNotifier<double>(
          TpProfileHeader.defaultCollapseDistance * progress,
        );
        addTearDown(scroll.dispose);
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
                        restAvatarTop: restAvatarTop,
                        avatarName: '张同学',
                        customAvatar: customAvatar,
                        title: '张同学',
                        subtitle: 'GeekPie Uni-Auth',
                        dockedTitleCenterY: dockedTitleCenterY,
                        dockedTitleLeft: 16,
                        dockedTitleRight: 56,
                        cutoutOverride: target,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        final avatarFinder = find.byKey(
          TpProfileAbsorptionOverlay.floatingAvatarKey,
        );
        final titleFinder = find.byKey(
          TpProfileAbsorptionOverlay.floatingTitleKey,
        );
        expect(avatarFinder, findsOneWidget);
        return (tester.getRect(avatarFinder), tester.getRect(titleFinder));
      }

      // Dynamic Island: stays a 1:1 circle shrinking cleanly inside the pill
      // (never stretched into a wide rectangle) and never collides with title.
      const island = TpCutoutTarget(
        kind: TpCutoutKind.dynamicIsland,
        anchor: Offset(195, 29),
        width: 120,
        height: 36,
      );
      for (final double p in <double>[0.0, 0.25, 0.50, 0.75, 0.96]) {
        final (Rect av, Rect ti) = await pumpAt(
          island,
          p,
          restAvatarTop: 82,
          dockedTitleCenterY: 86,
        );
        expect(av.width, closeTo(av.height, 0.5));
        expect(ti.top, greaterThanOrEqualTo(av.bottom - 0.5));
      }
      final (Rect islandEnd, _) = await pumpAt(
        island,
        0.97,
        restAvatarTop: 82,
        dockedTitleCenterY: 86,
      );
      expect(islandEnd.width, lessThan(island.height));
      expect(islandEnd.center.dx, closeTo(195, 2));
      expect(islandEnd.center.dy, closeTo(29, 4));

      // Punch-hole: stays a 1:1 circle and tucks inside the circular cutout.
      const hole = TpCutoutTarget(
        kind: TpCutoutKind.punchHole,
        anchor: Offset(195, 18),
        width: 26,
        height: 26,
      );
      final (Rect holeEnd, _) = await pumpAt(
        hole,
        0.97,
        restAvatarTop: 60,
        dockedTitleCenterY: 64,
      );
      expect(holeEnd.width, closeTo(holeEnd.height, 0.5));
      expect(holeEnd.width, lessThan(hole.width));
      expect(holeEnd.center.dx, closeTo(195, 2));
      expect(holeEnd.center.dy, closeTo(18, 4));

      // Flat top edge: stays circular and rises cleanly past y = 0 (never
      // squashed into a wide top bar).
      const edge = TpCutoutTarget(
        kind: TpCutoutKind.topEdge,
        anchor: Offset(195, 0),
        width: 44,
        height: 0,
      );
      final (Rect edgeEnd, _) = await pumpAt(
        edge,
        0.97,
        restAvatarTop: 48,
        dockedTitleCenterY: 44,
      );
      expect(edgeEnd.width, closeTo(edgeEnd.height, 0.5));
      expect(edgeEnd.center.dx, closeTo(195, 2));
      expect(edgeEnd.center.dy, lessThan(0));

      // Custom squircle avatar (signed-out TpBrandMark) absorbs cleanly
      // through mid-collapse without compositing or layout errors.
      final (Rect brandMid, Rect brandTitle) = await pumpAt(
        hole,
        0.55,
        restAvatarTop: 60,
        dockedTitleCenterY: 64,
        customAvatar: const TpBrandMark(
          size: 72,
          variant: TpBrandMarkVariant.badge,
        ),
      );
      expect(brandMid.width, closeTo(brandMid.height, 0.5));
      expect(brandTitle.top, greaterThanOrEqualTo(brandMid.bottom - 0.5));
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

  testWidgets(
    'TpProfileHeaderMetrics.resolve computes distinct exact metrics for signed-out vs signed-in across 1.0x and 2.0x text scales',
    (tester) async {
      late TpProfileHeaderMetrics signedIn1x;
      late TpProfileHeaderMetrics signedOut1x;
      late TpProfileHeaderMetrics signedIn2x;
      late TpProfileHeaderMetrics signedOut2x;

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(412, 915),
              padding: EdgeInsets.only(top: 34),
              textScaler: TextScaler.linear(1.0),
            ),
            child: Builder(
              builder: (context) {
                signedIn1x = TpProfileHeaderMetrics.resolve(
                  context,
                  listTopPadding: 34 + TpTokens.space5,
                  appBarBottom: 34 + kToolbarHeight,
                  avatarSize: TpProfileHeader.defaultAvatarSize,
                  hasAction: false,
                );
                signedOut1x = TpProfileHeaderMetrics.resolve(
                  context,
                  listTopPadding: 34 + TpTokens.space5,
                  appBarBottom: 34 + kToolbarHeight,
                  avatarSize: 72.0,
                  hasAction: true,
                );
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      expect(signedIn1x.snapExtent, closeTo(141.0, 0.5));
      expect(signedIn1x.collapseDistance, signedIn1x.snapExtent);
      expect(signedIn1x.frostStartOffset, lessThan(signedIn1x.snapExtent));

      // Signed-out hero uses its true 72dp brand badge + identity height
      // without inheriting signed-in's 128dp clamp or dragging the CTA button
      // under the frosted bar.
      expect(signedOut1x.snapExtent, closeTo(109.0, 0.5));
      expect(signedOut1x.snapExtent, lessThan(signedIn1x.snapExtent));
      expect(signedOut1x.collapseDistance, signedOut1x.snapExtent);
      expect(signedOut1x.frostStartOffset, lessThan(signedOut1x.snapExtent));

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(412, 915),
              padding: EdgeInsets.only(top: 34),
              textScaler: TextScaler.linear(2.0),
            ),
            child: Builder(
              builder: (context) {
                signedIn2x = TpProfileHeaderMetrics.resolve(
                  context,
                  listTopPadding: 34 + TpTokens.space5,
                  appBarBottom: 34 + kToolbarHeight,
                  avatarSize: TpProfileHeader.defaultAvatarSize,
                  hasAction: false,
                );
                signedOut2x = TpProfileHeaderMetrics.resolve(
                  context,
                  listTopPadding: 34 + TpTokens.space5,
                  appBarBottom: 34 + kToolbarHeight,
                  avatarSize: 72.0,
                  hasAction: true,
                );
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      expect(signedIn2x.snapExtent, closeTo(184.0, 0.5));
      expect(signedIn2x.collapseDistance, signedIn2x.snapExtent);
      expect(signedOut2x.snapExtent, closeTo(152.0, 0.5));
      expect(signedOut2x.collapseDistance, signedOut2x.snapExtent);
      expect(signedOut2x.snapExtent, lessThan(signedIn2x.snapExtent));
    },
  );

  testWidgets(
    'TpProfileAbsorptionOverlay scales docked two-line header cleanly at 2.0x text scale with zero overlap or jump',
    (tester) async {
      final scroll = ValueNotifier<double>(0.0);
      addTearDown(scroll.dispose);
      const double collapseDistance = 152.0;

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(390, 844),
              padding: EdgeInsets.only(top: 34),
              textScaler: TextScaler.linear(2.0),
            ),
            child: Scaffold(
              body: SizedBox(
                width: 390,
                height: 600,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: TpProfileAbsorptionOverlay(
                        scrollOffset: scroll,
                        restAvatarTop: 58,
                        avatarSize: 72,
                        collapseDistance: collapseDistance,
                        avatarName: '',
                        customAvatar: const TpBrandMark(
                          size: 72,
                          variant: TpBrandMarkVariant.badge,
                        ),
                        title: '登录 TechPie',
                        subtitle: '通过 GeekPie Uni-Auth 同步课表与校园服务',
                        dockedTitleCenterY: 34 + kToolbarHeight / 2,
                        dockedTitleLeft: 16,
                        dockedTitleRight: 56,
                        cutoutOverride: const TpCutoutTarget(
                          kind: TpCutoutKind.punchHole,
                          anchor: Offset(195, 17),
                          width: 26,
                          height: 26,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

      // Resting 72dp brand badge has exact 72x72 bounds with zero extra margin.
      final restAvatarRect = tester.getRect(
        find.byKey(TpProfileAbsorptionOverlay.floatingAvatarKey),
      );
      expect(restAvatarRect.top, closeTo(58.0, 0.5));
      expect(restAvatarRect.width, closeTo(72.0, 0.5));
      expect(restAvatarRect.height, closeTo(72.0, 0.5));

      // Just before avatar hides (t = 0.99) vs fully docked (t = 1.0): zero jump.
      scroll.value = collapseDistance * 0.99;
      await tester.pump();
      final almostDockedTitleRect = tester.getRect(
        find.byKey(TpProfileAbsorptionOverlay.floatingTitleKey),
      );

      scroll.value = collapseDistance;
      await tester.pump();
      final dockedTitleRect = tester.getRect(
        find.byKey(TpProfileAbsorptionOverlay.floatingTitleKey),
      );
      final dockedSubRect = tester.getRect(
        find.byKey(TpProfileAbsorptionOverlay.floatingSubtitleKey),
      );

      expect(
        (almostDockedTitleRect.center.dy - dockedTitleRect.center.dy).abs(),
        lessThan(3.0),
      );
      // Docked title & subtitle stay cleanly separated inside the 56dp AppBar.
      expect(dockedTitleRect.top, greaterThanOrEqualTo(34.0));
      expect(dockedSubRect.bottom, lessThanOrEqualTo(34.0 + kToolbarHeight));
      expect(dockedTitleRect.bottom, lessThanOrEqualTo(dockedSubRect.top + 1.0));
    },
  );
}
