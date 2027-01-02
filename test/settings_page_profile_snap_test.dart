import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/components/components.dart';
import 'package:techpie/models/user_session.dart';
import 'package:techpie/pages/settings_page.dart';
import 'package:techpie/services/assignment_service.dart';
import 'package:techpie/services/auth_service.dart';
import 'package:techpie/services/campus_card_service.dart';
import 'package:techpie/services/debug_logger.dart';
import 'package:techpie/services/ecard_bind_service.dart';
import 'package:techpie/services/egate_app_service.dart';
import 'package:techpie/services/http_client.dart';
import 'package:techpie/services/oa_gym_service.dart';
import 'package:techpie/services/schedule_service.dart';
import 'package:techpie/services/service_provider.dart';
import 'package:techpie/services/storage_service.dart';
import 'package:techpie/services/student_allowance_service.dart';
import 'package:techpie/services/sync_service.dart';
import 'package:techpie/services/theme_service.dart';
import 'package:techpie/services/third_party_auth_service.dart';
import 'package:techpie/services/uni_auth_service.dart';
import 'package:techpie/services/update_service.dart';
import 'package:techpie/theme/theme.dart';

class _MutableAuthService extends AuthService {
  _MutableAuthService(
    super.storage,
    super.http,
    super.uniAuth, {
    UserSession? initialSession,
  }) : _session = initialSession;

  UserSession? _session;

  @override
  bool get isLoggedIn => _session != null;

  @override
  UserSession? get session => _session;

  void setSessionForTest(UserSession? next) {
    _session = next;
    notifyListeners();
  }
}

Future<({Widget widget, _MutableAuthService auth})> _buildSettingsHost({
  bool signedIn = false,
  double textScale = 1.0,
}) async {
  SharedPreferences.setMockInitialValues({'privacy_accepted_v1': true});
  final prefs = await SharedPreferences.getInstance();
  final storage = StorageService(prefs);
  final logger = DebugLogger();
  final http = LoggingHttpClient(logger);
  addTearDown(http.close);
  final uniAuth = UniAuthService();
  final demoSession = UserSession(
    userId: '20240001',
    userName: '张同学',
    schoolName: 'ShanghaiTech',
    createdAt: DateTime(2026, 1, 1),
  );
  final auth = _MutableAuthService(
    storage,
    http,
    uniAuth,
    initialSession: signedIn ? demoSession : null,
  );
  final tpAuth = ThirdPartyAuthService(storage, http);
  final themeService = ThemeService(storage);
  final schedule = ScheduleService(storage, http, auth, tpAuth);
  await schedule.loadCachedData();
  final assignments = AssignmentService(storage, http, auth, tpAuth, schedule)
    ..loadCached();
  final campusCard = CampusCardService();
  final syncService = SyncService(auth, tpAuth, storage);

  final widget = ServiceProvider(
    authService: auth,
    debugLogger: logger,
    storageService: storage,
    themeService: themeService,
    scheduleService: schedule,
    assignmentService: assignments,
    thirdPartyAuthService: tpAuth,
    uniAuthService: uniAuth,
    campusCardService: campusCard,
    ecardBindService: EcardBindService(),
    egateAppService: EgateAppService(auth, storage, tpAuth),
    oaGymService: OaGymService(auth, storage, tpAuth),
    studentAllowanceService: StudentAllowanceService(auth, tpAuth),
    syncService: syncService,
    updateService: UpdateService(),
    child: MaterialApp(
      theme: themeService.lightTheme,
      darkTheme: themeService.darkTheme,
      themeMode: themeService.themeMode,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
        ),
        child: child!,
      ),
      home: const SettingsPage(),
    ),
  );

  return (widget: widget, auth: auth);
}

void main() {
  testWidgets(
    'Logged-out Android SettingsPage uses true 72dp hero snap/collapse geometry and docks cleanly above login CTA',
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      tester.view.viewPadding = const FakeViewPadding(top: 34);
      tester.view.padding = const FakeViewPadding(top: 34);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewPadding);
      addTearDown(tester.view.resetPadding);

      final host = await _buildSettingsHost(signedIn: false);
      await tester.pumpWidget(host.widget);
      await tester.pumpAndSettle();

      const double statusTop = 34.0;
      const double appBarBottom = statusTop + kToolbarHeight; // 90.0

      // Inspect resolved snapExtent & collapseDistance directly on the widgets.
      final listView = tester.widget<ListView>(find.byType(ListView).first);
      final snapPhysics = listView.physics! as TpProfileSnapScrollPhysics;
      final overlay = tester.widget<TpProfileAbsorptionOverlay>(
        find.byType(TpProfileAbsorptionOverlay),
      );
      final header = tester.widget<TpProfileHeader>(
        find.byKey(const ValueKey('settings.profile-header')),
      );

      expect(header.avatarSize, 72.0);
      expect(overlay.avatarSize, 72.0);
      expect(snapPhysics.snapExtent, closeTo(109.0, 0.5));
      expect(overlay.collapseDistance, snapPhysics.snapExtent);
      expect(header.collapseDistance, snapPhysics.snapExtent);

      // Resting geometry: 72dp brand badge starts 24dp below status bar with
      // zero invisible 8dp padding; title & subtitle are centered; CTA sits
      // cleanly below the subtitle; AppBar is transparent.
      final restAvatarRect = tester.getRect(
        find.byKey(TpProfileAbsorptionOverlay.floatingAvatarKey),
      );
      final restTitleRect = tester.getRect(
        find.byKey(TpProfileAbsorptionOverlay.floatingTitleKey),
      );
      final restSubRect = tester.getRect(
        find.byKey(TpProfileAbsorptionOverlay.floatingSubtitleKey),
      );
      final restCtaRect = tester.getRect(
        find.byKey(const ValueKey('settings.login-cta')),
      );

      expect(restAvatarRect.top, closeTo(statusTop + TpTokens.space5, 0.5));
      expect(restAvatarRect.width, closeTo(72.0, 0.5));
      expect(restAvatarRect.height, closeTo(72.0, 0.5));
      expect(restTitleRect.center.dx, closeTo(206.0, 2.0));
      expect(restSubRect.center.dx, closeTo(206.0, 2.0));
      expect(restTitleRect.top, greaterThan(restAvatarRect.bottom));
      expect(restCtaRect.top, greaterThan(restSubRect.bottom + 8.0));
      expect(
        tester
            .widget<TpFrostedBarSurface>(find.byType(TpFrostedBarSurface))
            .progress,
        0.0,
      );

      final scrollable = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );

      // Small slow drag (~33% of 109dp) stays transparent and snaps back to 0.0.
      final gesture1 = await tester.startGesture(const Offset(206, 500));
      await gesture1.moveBy(const Offset(0, -24));
      await tester.pump(const Duration(milliseconds: 20));
      await gesture1.moveBy(const Offset(0, -34));
      await tester.pump(const Duration(milliseconds: 60));
      expect(scrollable.position.pixels, inInclusiveRange(25.0, 45.0));
      expect(
        tester
            .widget<TpFrostedBarSurface>(find.byType(TpFrostedBarSurface))
            .progress,
        0.0,
      );
      // Mid-drag: gliding subtitle never collides with the rising login CTA.
      final midSubRect = tester.getRect(
        find.byKey(TpProfileAbsorptionOverlay.floatingSubtitleKey),
      );
      final midCtaRect = tester.getRect(
        find.byKey(const ValueKey('settings.login-cta')),
      );
      expect(midCtaRect.top, greaterThan(midSubRect.bottom));

      await gesture1.up();
      await tester.pumpAndSettle();
      expect(scrollable.position.pixels, closeTo(0.0, 0.5));

      // Deeper slow drag (~70% of 109dp) snaps cleanly to 109dp (NOT 141dp / 201dp).
      final gesture2 = await tester.startGesture(const Offset(206, 500));
      await gesture2.moveBy(const Offset(0, -24));
      await tester.pump(const Duration(milliseconds: 20));
      await gesture2.moveBy(const Offset(0, -76));
      await tester.pump(const Duration(milliseconds: 120));
      expect(scrollable.position.pixels, inInclusiveRange(65.0, 95.0));
      await gesture2.up();
      await tester.pumpAndSettle();

      expect(
        scrollable.position.pixels,
        closeTo(snapPhysics.snapExtent, 1.0),
      );
      expect(
        find.byKey(TpProfileAbsorptionOverlay.floatingAvatarKey),
        findsNothing,
      );
      expect(
        tester
            .widget<TpFrostedBarSurface>(find.byType(TpFrostedBarSurface))
            .progress,
        greaterThan(0.5),
      );

      // Docked title & subtitle align cleanly inside the AppBar, and the login
      // CTA button sits cleanly 16dp below appBarBottom with zero overlap.
      final dockedTitleRect = tester.getRect(
        find.byKey(TpProfileAbsorptionOverlay.floatingTitleKey),
      );
      final dockedSubRect = tester.getRect(
        find.byKey(TpProfileAbsorptionOverlay.floatingSubtitleKey),
      );
      final snappedCtaRect = tester.getRect(
        find.byKey(const ValueKey('settings.login-cta')),
      );
      final firstCardRect = tester.getRect(find.text('账号与同步'));

      expect(
        dockedTitleRect.left,
        closeTo(TpTokens.pageHorizontalPadding, 1.5),
      );
      expect(
        dockedSubRect.left,
        closeTo(TpTokens.pageHorizontalPadding, 1.5),
      );
      expect(dockedTitleRect.bottom, lessThanOrEqualTo(dockedSubRect.top + 1));
      expect(dockedSubRect.bottom, lessThanOrEqualTo(appBarBottom));
      expect(
        snappedCtaRect.top,
        closeTo(appBarBottom + TpProfileHeader.actionTopGap, 1.5),
      );
      expect(firstCardRect.top, greaterThan(snappedCtaRect.bottom));
    },
  );

  testWidgets(
    'Logged-out Android SettingsPage at 2.0x text scale aligns cleanly without overflow or overlap',
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      tester.view.viewPadding = const FakeViewPadding(top: 34);
      tester.view.padding = const FakeViewPadding(top: 34);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewPadding);
      addTearDown(tester.view.resetPadding);

      final host = await _buildSettingsHost(signedIn: false, textScale: 2.0);
      await tester.pumpWidget(host.widget);
      await tester.pumpAndSettle();

      const double statusTop = 34.0;
      const double appBarBottom = statusTop + kToolbarHeight; // 90.0

      final listView = tester.widget<ListView>(find.byType(ListView).first);
      final snapPhysics = listView.physics! as TpProfileSnapScrollPhysics;
      final overlay = tester.widget<TpProfileAbsorptionOverlay>(
        find.byType(TpProfileAbsorptionOverlay),
      );
      expect(snapPhysics.snapExtent, closeTo(152.0, 1.0));
      expect(overlay.collapseDistance, snapPhysics.snapExtent);

      // Drag past snap threshold and verify clean docked alignment at 2.0x.
      final gesture = await tester.startGesture(const Offset(180, 520));
      await gesture.moveBy(const Offset(0, -24));
      await tester.pump(const Duration(milliseconds: 20));
      await gesture.moveBy(const Offset(0, -105));
      await tester.pump(const Duration(milliseconds: 120));
      await gesture.up();
      await tester.pumpAndSettle();

      final scrollable = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      expect(
        scrollable.position.pixels,
        closeTo(snapPhysics.snapExtent, 1.0),
      );

      final dockedTitleRect = tester.getRect(
        find.byKey(TpProfileAbsorptionOverlay.floatingTitleKey),
      );
      final dockedSubRect = tester.getRect(
        find.byKey(TpProfileAbsorptionOverlay.floatingSubtitleKey),
      );
      final snappedCtaRect = tester.getRect(
        find.byKey(const ValueKey('settings.login-cta')),
      );

      expect(dockedTitleRect.top, greaterThanOrEqualTo(statusTop));
      expect(dockedSubRect.bottom, lessThanOrEqualTo(appBarBottom));
      expect(
        dockedTitleRect.bottom,
        lessThanOrEqualTo(dockedSubRect.top + 1.0),
      );
      expect(
        snappedCtaRect.top,
        closeTo(appBarBottom + TpProfileHeader.actionTopGap, 1.5),
      );
    },
  );

  testWidgets(
    'Logged-out Desktop SettingsPage snaps accurately with zero status bar inset',
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      tester.view.viewPadding = FakeViewPadding.zero;
      tester.view.padding = FakeViewPadding.zero;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewPadding);
      addTearDown(tester.view.resetPadding);

      final host = await _buildSettingsHost(signedIn: false);
      await tester.pumpWidget(host.widget);
      await tester.pumpAndSettle();

      const double appBarBottom = kToolbarHeight; // 56.0
      final listView = tester.widget<ListView>(find.byType(ListView).first);
      final snapPhysics = listView.physics! as TpProfileSnapScrollPhysics;
      expect(snapPhysics.snapExtent, closeTo(109.0, 0.5));

      final restAvatarRect = tester.getRect(
        find.byKey(TpProfileAbsorptionOverlay.floatingAvatarKey),
      );
      expect(restAvatarRect.top, closeTo(TpTokens.space5, 0.5));
      expect(restAvatarRect.width, closeTo(72.0, 0.5));

      final gesture = await tester.startGesture(const Offset(640, 420));
      await gesture.moveBy(const Offset(0, -24));
      await tester.pump(const Duration(milliseconds: 20));
      await gesture.moveBy(const Offset(0, -76));
      await tester.pump(const Duration(milliseconds: 120));
      await gesture.up();
      await tester.pumpAndSettle();

      final scrollable = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      expect(
        scrollable.position.pixels,
        closeTo(snapPhysics.snapExtent, 1.0),
      );

      final snappedCtaRect = tester.getRect(
        find.byKey(const ValueKey('settings.login-cta')),
      );
      expect(
        snappedCtaRect.top,
        closeTo(appBarBottom + TpProfileHeader.actionTopGap, 1.5),
      );
    },
  );

  testWidgets(
    'Switching between logged-out and logged-in reconciles snapExtent, avatarSize, and docked alignment cleanly',
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      tester.view.viewPadding = const FakeViewPadding(top: 34);
      tester.view.padding = const FakeViewPadding(top: 34);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewPadding);
      addTearDown(tester.view.resetPadding);

      const double appBarBottom = 34.0 + kToolbarHeight; // 90.0
      final host = await _buildSettingsHost(signedIn: false);
      await tester.pumpWidget(host.widget);
      await tester.pumpAndSettle();

      // Snap while logged out (109dp).
      final gesture = await tester.startGesture(const Offset(206, 500));
      await gesture.moveBy(const Offset(0, -24));
      await tester.pump(const Duration(milliseconds: 20));
      await gesture.moveBy(const Offset(0, -76));
      await tester.pump(const Duration(milliseconds: 120));
      await gesture.up();
      await tester.pumpAndSettle();

      final scrollable = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      expect(scrollable.position.pixels, closeTo(109.0, 1.0));

      // Sign in while snapped: reconciles smoothly to signed-in snapExtent (141dp)
      // so the avatar never lingers half-collapsed and '账号与同步' sits at appBarBottom.
      host.auth.setSessionForTest(
        UserSession(
          userId: '20240001',
          userName: '张同学',
          schoolName: 'ShanghaiTech',
          createdAt: DateTime(2026, 1, 1),
        ),
      );
      await tester.pumpAndSettle();

      final signedInList = tester.widget<ListView>(find.byType(ListView).first);
      final signedInPhysics =
          signedInList.physics! as TpProfileSnapScrollPhysics;
      final signedInOverlay = tester.widget<TpProfileAbsorptionOverlay>(
        find.byType(TpProfileAbsorptionOverlay),
      );
      expect(signedInOverlay.avatarSize, TpProfileHeader.defaultAvatarSize);
      expect(signedInPhysics.snapExtent, closeTo(141.0, 0.5));
      expect(scrollable.position.pixels, closeTo(141.0, 1.0));
      expect(
        find.byKey(TpProfileAbsorptionOverlay.floatingAvatarKey),
        findsNothing,
      );
      expect(
        tester.getRect(find.byType(TpSectionCard).first).top,
        closeTo(appBarBottom, 1.5),
      );

      // Sign back out while snapped: reconciles back to logged-out snapExtent
      // (109dp) so the login CTA sits cleanly 16dp below appBarBottom.
      host.auth.setSessionForTest(null);
      await tester.pumpAndSettle();

      final signedOutList = tester.widget<ListView>(
        find.byType(ListView).first,
      );
      final signedOutPhysics =
          signedOutList.physics! as TpProfileSnapScrollPhysics;
      final signedOutOverlay = tester.widget<TpProfileAbsorptionOverlay>(
        find.byType(TpProfileAbsorptionOverlay),
      );
      expect(signedOutOverlay.avatarSize, 72.0);
      expect(signedOutPhysics.snapExtent, closeTo(109.0, 0.5));
      expect(scrollable.position.pixels, closeTo(109.0, 1.0));
      expect(
        tester.getRect(find.byKey(const ValueKey('settings.login-cta'))).top,
        closeTo(appBarBottom + TpProfileHeader.actionTopGap, 1.5),
      );
    },
  );
}
