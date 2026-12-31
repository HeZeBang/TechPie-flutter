import 'package:cupertino_native_better/cupertino_native_better.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/main.dart';
import 'package:techpie/models/third_party_account.dart';
import 'package:techpie/models/user_session.dart';
import 'package:techpie/pages/assignments_page.dart';
import 'package:techpie/pages/campus_services_page.dart';
import 'package:techpie/pages/grades_page.dart';
import 'package:techpie/pages/home_page.dart';
import 'package:techpie/pages/schedule_page.dart';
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
import 'package:techpie/services/storage_service.dart';
import 'package:techpie/services/sync_service.dart';
import 'package:techpie/services/theme_service.dart';
import 'package:techpie/services/third_party_auth_service.dart';
import 'package:techpie/services/uni_auth_service.dart';
import 'package:techpie/services/update_service.dart';
import 'package:techpie/theme/theme.dart';
import 'package:techpie/utils/adaptive_layout.dart';
import 'package:techpie/widgets/adaptive_feedback.dart';
import 'package:techpie/widgets/app_shell/app_destination.dart';
import 'package:techpie/widgets/app_shell/desktop/desktop_shell.dart';
import 'package:techpie/widgets/app_shell/desktop/desktop_sidebar.dart';
import 'package:techpie/widgets/app_shell/desktop/desktop_sidebar_item.dart';
import 'package:techpie/widgets/app_shell/desktop/desktop_sidebar_tokens.dart';
import 'package:techpie/widgets/app_shell/mobile_shell.dart';
import 'package:techpie/widgets/app_shell/tg_bottom_nav_bar.dart';
import 'package:techpie/widgets/design_system/tp_brand_mark.dart';
import 'package:techpie/widgets/ios/ios_native_tab_bar.dart';

class _TestSignedInAuth extends AuthService {
  _TestSignedInAuth(super.storage, super.http, super.uniAuth);

  @override
  bool get isLoggedIn => true;

  @override
  UserSession? get session => UserSession(
        userId: '20260001',
        userName: '测试用户',
        schoolName: 'ShanghaiTech',
        createdAt: DateTime(2026, 1, 1),
      );
}

class _TestBoundThirdParty extends ThirdPartyAuthService {
  _TestBoundThirdParty(super.storage, super.http);

  static final ThirdPartyAccount _ids = ThirdPartyAccount(
    platform: ThirdPartyPlatform.ids,
    account: '20260001',
    sid: '20260001',
    name: '测试用户',
    email: 'test@example.edu.cn',
    token: 'mock-token',
    boundAt: DateTime(2026, 1, 1),
  );

  @override
  bool get hasIdsBinding => true;

  @override
  ThirdPartyAccount? get idsAccount => _ids;

  @override
  List<ThirdPartyPlatform> get boundPlatforms => const [ThirdPartyPlatform.ids];
}

Future<({TechPieApp app, StorageService storage})> _pumpWorkbenchApp(
  WidgetTester tester, {
  Size windowSize = const Size(1280, 800),
  Map<String, Object> extraPrefs = const {},
}) async {
  tester.view.physicalSize = windowSize;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  SharedPreferences.setMockInitialValues({
    'privacy_accepted_v1': true,
    ...extraPrefs,
  });
  final storage = StorageService(await SharedPreferences.getInstance());
  final logger = DebugLogger();
  final http = LoggingHttpClient(logger);
  addTearDown(http.close);
  final uniAuth = UniAuthService();
  final auth = _TestSignedInAuth(storage, http, uniAuth);
  final tpAuth = _TestBoundThirdParty(storage, http);
  final schedule = ScheduleService(storage, http, auth, tpAuth);
  await schedule.loadCachedData();
  final assignments = AssignmentService(storage, http, auth, tpAuth, schedule)
    ..loadCached();
  final campusCard = CampusCardService();

  final app = TechPieApp(
    authService: auth,
    debugLogger: logger,
    storageService: storage,
    themeService: ThemeService(storage),
    scheduleService: schedule,
    assignmentService: assignments,
    thirdPartyAuthService: tpAuth,
    oaGymService: OaGymService(auth, storage, tpAuth),
    egateAppService: EgateAppService(auth, storage, tpAuth),
    uniAuthService: uniAuth,
    syncService: SyncService(auth, tpAuth, storage),
    updateService: UpdateService(),
    campusCardService: campusCard,
    ecardBindService: EcardBindService(),
  );
  await tester.pumpWidget(app);
  await tester.pumpAndSettle();
  return (app: app, storage: storage);
}

Future<void> _sendChord(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  LogicalKeyboardKey? modifier,
  bool settle = true,
}) async {
  if (modifier != null) {
    await tester.sendKeyDownEvent(modifier);
  }
  try {
    await tester.sendKeyDownEvent(key);
    await tester.sendKeyUpEvent(key);
  } finally {
    if (modifier != null) {
      await tester.sendKeyUpEvent(modifier);
    }
  }
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
  }
}

void main() {
  testWidgets(
    'macOS native destination actions dismiss an open command palette',
    (tester) async {
      await _pumpWorkbenchApp(tester);
      await tester.tap(find.byKey(const ValueKey('desktop.command-palette-trigger')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('desktop.command-palette')), findsOneWidget);

      final bar = tester.widget<PlatformMenuBar>(find.byType(PlatformMenuBar));
      final navigation = bar.menus.whereType<PlatformMenu>().singleWhere(
        (menu) => menu.label == '前往',
      );
      final courseTab = navigation.menus
          .whereType<PlatformMenuItemGroup>()
          .expand((group) => group.members)
          .singleWhere((item) => item.label == '课表');
      courseTab.onSelected!();
      await tester.pumpAndSettle();

      expect(find.byType(SchedulePage), findsOneWidget);
      expect(find.byKey(const ValueKey('desktop.command-palette')), findsNothing);
    },
    variant: const TargetPlatformVariant({TargetPlatform.macOS}),
  );

  testWidgets(
    'desktop medium width (600-959dp) auto-collapses sidebar rail while mobile stays on MobileShell',
    (tester) async {
      await _pumpWorkbenchApp(tester, windowSize: const Size(760, 800));

      expect(find.byType(DesktopShell), findsOneWidget);
      expect(find.byType(DesktopSidebar), findsOneWidget);
      expect(find.byType(MobileShell), findsNothing);
      expect(
        tester.getSize(find.byType(DesktopSidebar)).width,
        closeTo(DesktopSidebarTokens.collapsedWidth, 0.5),
      );
      expect(
        find.byKey(const ValueKey('desktop.sidebar-toggle')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('home.avatar')), findsNothing);

      // Expanding to >=960dp restores user's non-collapsed sidebar & toggle button.
      tester.view.physicalSize = const Size(1280, 800);
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byType(DesktopSidebar)).width,
        greaterThan(DesktopSidebarTokens.collapsedWidth),
      );
      expect(
        find.byKey(const ValueKey('desktop.sidebar-toggle')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('home.avatar')), findsNothing);

      // Shrinking <600dp falls back cleanly to MobileShell and restores header avatar.
      tester.view.physicalSize = const Size(500, 800);
      await tester.pumpAndSettle();
      expect(find.byType(MobileShell), findsOneWidget);
      expect(find.byType(TgBottomNavBar), findsOneWidget);
      expect(find.byType(DesktopSidebar), findsNothing);
      expect(find.byKey(const ValueKey('home.avatar')), findsOneWidget);
    },
    variant: const TargetPlatformVariant({TargetPlatform.macOS}),
  );

  testWidgets(
    'mobile target at 760dp stays on MobileShell and omits PlatformMenuBar',
    (tester) async {
      await _pumpWorkbenchApp(tester, windowSize: const Size(760, 800));
      expect(
        usesDesktopSidebarShell(tester.element(find.byType(MobileShell))),
        isFalse,
      );
      expect(find.byType(MobileShell), findsOneWidget);
      expect(find.byType(DesktopSidebar), findsNothing);
      expect(find.byType(PlatformMenuBar), findsNothing);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  testWidgets(
    'sidebar exposes command trigger, Campus Services, and compact account summary with PlatformMenuBar on macOS',
    (tester) async {
      await _pumpWorkbenchApp(tester);

      expect(find.byType(PlatformMenuBar), findsOneWidget);
      final commandTrigger =
          find.byKey(const ValueKey('desktop.command-palette-trigger'));
      final toggleButton = find.byKey(const ValueKey('desktop.sidebar-toggle'));
      final brandTile = find.byKey(const ValueKey('desktop.sidebar-brand'));
      final campusServicesItem =
          find.byKey(const ValueKey('desktop.sidebar-campus-services'));
      expect(commandTrigger, findsOneWidget);
      expect(find.text('⌘K'), findsOneWidget);
      expect(brandTile, findsOneWidget);
      expect(
        find.descendant(
          of: brandTile,
          matching: find.byType(TpBrandMark),
        ),
        findsOneWidget,
      );
      expect(campusServicesItem, findsOneWidget);
      expect(campusServicesItem, findsOneWidget);

      // "我的" is merged into the footer account tile, not duplicated in primary nav.
      expect(
        find.descendant(
          of: find.byType(ListView),
          matching: find.text('我的'),
        ),
        findsNothing,
      );

      final accountTile = find.byKey(const ValueKey('desktop.sidebar-account'));
      expect(accountTile, findsOneWidget);
      expect(
        find.descendant(of: accountTile, matching: find.text('测试用户')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: accountTile, matching: find.text('已绑定 1 项服务')),
        findsOneWidget,
      );

      // PieUI sidebar orders brand row -> command trigger -> nav -> account -> bottom toggle.
      expect(
        tester.getTopLeft(brandTile).dy,
        lessThan(tester.getTopLeft(commandTrigger).dy),
      );
      expect(
        tester.getTopLeft(commandTrigger).dy,
        lessThan(tester.getTopLeft(accountTile).dy),
      );
      expect(
        tester.getTopLeft(accountTile).dy,
        lessThan(tester.getTopLeft(toggleButton).dy),
      );

      // Collapsing to 78px rail keeps the centered TpBrandMark clickable above
      // the command trigger while fading out wordmark labels cleanly.
      await tester.tap(toggleButton);
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byType(DesktopSidebar)).width,
        closeTo(DesktopSidebarTokens.collapsedWidth, 0.5),
      );
      expect(brandTile, findsOneWidget);
      expect(
        find.descendant(
          of: brandTile,
          matching: find.byType(TpBrandMark),
        ),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(brandTile).dy,
        lessThan(tester.getTopLeft(commandTrigger).dy),
      );
      expect(
        tester.getSize(toggleButton).width,
        closeTo(tester.getSize(accountTile).width, 0.5),
      );
      await tester.tap(toggleButton);
      await tester.pumpAndSettle();
      expect(brandTile, findsOneWidget);
      expect(
        find.descendant(of: brandTile, matching: find.text('TechPie')),
        findsOneWidget,
      );

      // Tapping account footer opens Settings and highlights the account tile.
      final tp = TpColors.light();
      Color? tileBg(Finder tile) => (tester
              .widget<AnimatedContainer>(
                find.descendant(
                  of: tile,
                  matching: find.byType(AnimatedContainer),
                ),
              )
              .decoration! as BoxDecoration)
          .color;

      await tester.tap(accountTile);
      await tester.pumpAndSettle();
      expect(find.byType(SettingsPage), findsOneWidget);
      expect(tileBg(accountTile), tp.opaqueBrandContainer);

      await _sendChord(
        tester,
        LogicalKeyboardKey.digit1,
        modifier: LogicalKeyboardKey.metaLeft,
      );
      expect(tileBg(accountTile), Colors.transparent);

      // Tapping Campus Services switches to the root destination (no back arrow),
      // highlights the Campus Services nav tile, and opens/pops shortcut editor subpages.
      await tester.tap(campusServicesItem);
      await tester.pumpAndSettle();
      expect(find.byType(CampusServicesPage), findsOneWidget);
      expect(
        find.byKey(const ValueKey('campus_services.header')),
        findsOneWidget,
      );
      expect(find.byType(AppBar), findsNothing);
      expect(tileBg(campusServicesItem), tp.opaqueBrandContainer);

      // Root tab cannot pop further via Cmd+[.
      await _sendChord(
        tester,
        LogicalKeyboardKey.bracketLeft,
        modifier: LogicalKeyboardKey.metaLeft,
      );
      expect(find.byType(CampusServicesPage), findsOneWidget);
      expect(
        find.byKey(const ValueKey('campus_services.header')),
        findsOneWidget,
      );

      // Pushing HomeShortcutEditorPage can pop back via Cmd+[.
      await tester.tap(
        find.byKey(const ValueKey('campus_services.edit-shortcuts')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(HomeShortcutEditorPage), findsOneWidget);

      await _sendChord(
        tester,
        LogicalKeyboardKey.bracketLeft,
        modifier: LogicalKeyboardKey.metaLeft,
      );
      expect(find.byType(HomeShortcutEditorPage), findsNothing);
      expect(
        find.byKey(const ValueKey('campus_services.header')),
        findsOneWidget,
      );

      // Tapping sidebar brand returns to Home, and opening All Services from Quick Actions
      // switches directly to the desktop Campus Services tab.
      await tester.tap(brandTile);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('home.greeting-header')), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('home.quick-actions')),
          matching: find.byKey(const ValueKey('home.quick-actions-all')),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('campus_services.header')),
        findsOneWidget,
      );
      await _sendChord(
        tester,
        LogicalKeyboardKey.bracketLeft,
        modifier: LogicalKeyboardKey.metaLeft,
      );
      expect(
        find.byKey(const ValueKey('campus_services.header')),
        findsOneWidget,
      );
    },
    variant: const TargetPlatformVariant({TargetPlatform.macOS}),
  );

  testWidgets(
    'desktop global shortcuts switch tabs, toggle sidebar, open/filter command palette, and guard R inside TextField',
    (tester) async {
      final built = await _pumpWorkbenchApp(tester);

      // Linux shows Ctrl K shortcut label and does not mount macOS PlatformMenuBar.
      expect(find.byType(PlatformMenuBar), findsNothing);
      expect(find.text('Ctrl K'), findsOneWidget);

      // Ctrl+2 -> Schedule, Ctrl+3 -> Deadlines, Ctrl+4 -> CampusServices,
      // Ctrl+5 -> Settings, Ctrl+1 -> Home.
      await _sendChord(
        tester,
        LogicalKeyboardKey.digit2,
        modifier: LogicalKeyboardKey.controlLeft,
        settle: false,
      );
      expect(find.byType(SchedulePage), findsOneWidget);

      await _sendChord(
        tester,
        LogicalKeyboardKey.digit3,
        modifier: LogicalKeyboardKey.controlLeft,
      );
      expect(find.byType(AssignmentsPage), findsOneWidget);

      await _sendChord(
        tester,
        LogicalKeyboardKey.digit4,
        modifier: LogicalKeyboardKey.controlLeft,
      );
      expect(
        find.byKey(const ValueKey('campus_services.header')),
        findsOneWidget,
      );

      await _sendChord(
        tester,
        LogicalKeyboardKey.digit5,
        modifier: LogicalKeyboardKey.controlLeft,
      );
      expect(find.byType(SettingsPage), findsOneWidget);

      await _sendChord(
        tester,
        LogicalKeyboardKey.digit1,
        modifier: LogicalKeyboardKey.controlLeft,
      );
      expect(find.byType(HomePage), findsOneWidget);

      // Ctrl+\ toggles sidebar collapse state.
      await _sendChord(
        tester,
        LogicalKeyboardKey.backslash,
        modifier: LogicalKeyboardKey.controlLeft,
      );
      expect(built.storage.desktopSidebarCollapsed, isTrue);
      await _sendChord(
        tester,
        LogicalKeyboardKey.backslash,
        modifier: LogicalKeyboardKey.controlLeft,
      );
      expect(built.storage.desktopSidebarCollapsed, isFalse);

      // Plain R refreshes when no text field is focused.
      await _sendChord(tester, LogicalKeyboardKey.keyR, settle: false);
      expect(find.text('正在刷新数据…'), findsOneWidget);
      adaptiveFeedbackHostKey.currentState?.dismiss();
      await tester.pump(const Duration(milliseconds: 250));

      // Ctrl+K opens command palette; typing filters services; Enter launches item.
      await _sendChord(
        tester,
        LogicalKeyboardKey.keyK,
        modifier: LogicalKeyboardKey.controlLeft,
        settle: false,
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(
        find.byKey(const ValueKey('desktop.command-palette')),
        findsOneWidget,
      );

      // Ctrl+K while open toggles it closed.
      await _sendChord(
        tester,
        LogicalKeyboardKey.keyK,
        modifier: LogicalKeyboardKey.controlLeft,
        settle: false,
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(
        find.byKey(const ValueKey('desktop.command-palette')),
        findsNothing,
      );

      // Re-open palette, search 'gpa', verify match and ArrowDown/Enter navigation.
      await _sendChord(
        tester,
        LogicalKeyboardKey.keyK,
        modifier: LogicalKeyboardKey.controlLeft,
        settle: false,
      );
      await tester.pump(const Duration(milliseconds: 250));
      await tester.enterText(
        find.byKey(const ValueKey('desktop.command-palette-input')),
        'gpa',
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('成绩与 GPA'), findsOneWidget);

      await _sendChord(tester, LogicalKeyboardKey.enter, settle: false);
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(GradesPage), findsOneWidget);

      // Pressing Escape pops active pushed route back to Home.
      await _sendChord(tester, LogicalKeyboardKey.escape, settle: false);
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(GradesPage), findsNothing);

      // Also verify ArrowDown navigation inside command palette (default list).
      await _sendChord(
        tester,
        LogicalKeyboardKey.keyK,
        modifier: LogicalKeyboardKey.controlLeft,
        settle: false,
      );
      await tester.pump(const Duration(milliseconds: 250));
      await _sendChord(tester, LogicalKeyboardKey.arrowDown, settle: false);
      await _sendChord(tester, LogicalKeyboardKey.enter, settle: false);
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(SchedulePage), findsOneWidget);

      // Inside CampusServicesPage search field, pressing keyR does NOT trigger refresh.
      await tester.tap(
        find.byKey(const ValueKey('desktop.sidebar-campus-services')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(CampusServicesPage), findsOneWidget);
      await tester.tap(find.byType(TextField));
      await tester.pump();
      await _sendChord(tester, LogicalKeyboardKey.keyR, settle: false);
      expect(find.text('正在刷新数据…'), findsNothing);
    },
    variant: const TargetPlatformVariant({TargetPlatform.linux}),
  );

  testWidgets(
    'DesktopSidebarItem shows Deadlines when wide and falls back to DDL with badge when narrow',
    (tester) async {
      final tp = TpColors.light();
      const destination = AppDestination(
        label: 'Deadlines',
        shortLabel: 'DDL',
        icon: TpIcons.deadlines,
        selectedIcon: TpIcons.deadlines,
        sfSymbol: 'checkmark.circle',
        selectedSfSymbol: 'checkmark.circle.fill',
        page: SizedBox(),
      );

      Widget buildHarness({required double width, SidebarBadgeData? badge}) =>
          MaterialApp(
            theme: ThemeData(
              useMaterial3: true,
              colorScheme: tp.toColorScheme(),
              extensions: [tp],
            ),
            home: Scaffold(
              body: SizedBox(
                width: width,
                child: DesktopSidebarItem(
                  destination: destination,
                  selected: true,
                  collapsed: false,
                  badge: badge,
                  onTap: () {},
                ),
              ),
            ),
          );

      await tester.pumpWidget(buildHarness(width: 260));
      await tester.pumpAndSettle();
      expect(find.text('Deadlines'), findsOneWidget);
      expect(find.text('DDL'), findsNothing);

      await tester.pumpWidget(
        buildHarness(
          width: 160,
          badge: const SidebarBadgeData(count: 12, urgent: true),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('DDL'), findsOneWidget);
      expect(find.text('Deadlines'), findsNothing);
      expect(
        find.byKey(const ValueKey('sidebar-badge-Deadlines')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'TgBottomNavBar falls back to DDL when constrained while preserving full semantics',
    (tester) async {
      final tp = TpColors.light();
      const home = AppDestination(
        label: '首页',
        icon: TpIcons.home,
        selectedIcon: TpIcons.home,
        sfSymbol: 'house',
        selectedSfSymbol: 'house.fill',
        page: SizedBox(),
      );
      const schedule = AppDestination(
        label: '课表',
        icon: TpIcons.schedule,
        selectedIcon: TpIcons.schedule,
        sfSymbol: 'calendar',
        selectedSfSymbol: 'calendar.circle.fill',
        page: SizedBox(),
      );
      const deadlines = AppDestination(
        label: 'Deadlines',
        shortLabel: 'DDL',
        icon: TpIcons.deadlines,
        selectedIcon: TpIcons.deadlines,
        sfSymbol: 'checkmark.circle',
        selectedSfSymbol: 'checkmark.circle.fill',
        page: SizedBox(),
      );
      const me = AppDestination(
        label: '我的',
        icon: TpIcons.profile,
        selectedIcon: TpIcons.profile,
        sfSymbol: 'person',
        selectedSfSymbol: 'person.fill',
        page: SizedBox(),
      );

      Widget buildBar({
        required List<AppDestination> destinations,
        TextScaler textScaler = TextScaler.noScaling,
      }) =>
          MaterialApp(
            theme: ThemeData(
              useMaterial3: true,
              colorScheme: tp.toColorScheme(),
              extensions: [tp],
            ),
            home: Scaffold(
              body: MediaQuery(
                data: MediaQueryData(textScaler: textScaler),
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: TgBottomNavBar(
                    destinations: destinations,
                    selectedIndex: 0,
                    onDestinationSelected: (_) {},
                  ),
                ),
              ),
            ),
          );

      await tester.pumpWidget(buildBar(destinations: const [home, deadlines]));
      await tester.pumpAndSettle();
      expect(find.text('Deadlines'), findsOneWidget);
      expect(find.text('DDL'), findsNothing);

      await tester.pumpWidget(
        buildBar(
          destinations: const [home, schedule, deadlines, me],
          textScaler: const TextScaler.linear(1.5),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('DDL'), findsOneWidget);
      expect(find.text('Deadlines'), findsNothing);
      expect(find.bySemanticsLabel('Deadlines'), findsOneWidget);
    },
  );

  testWidgets(
    'IosNativeTabBar passes Deadlines when wide and falls back to DDL when narrow',
    (tester) async {
      const items = [
        IosNativeTabBarItem(
          label: '首页',
          icon: TpIcons.home,
          selectedIcon: TpIcons.home,
          sfSymbol: 'house',
          selectedSfSymbol: 'house.fill',
        ),
        IosNativeTabBarItem(
          label: '课表',
          icon: TpIcons.schedule,
          selectedIcon: TpIcons.schedule,
          sfSymbol: 'calendar',
          selectedSfSymbol: 'calendar.circle.fill',
        ),
        IosNativeTabBarItem(
          label: 'Deadlines',
          shortLabel: 'DDL',
          icon: TpIcons.deadlines,
          selectedIcon: TpIcons.deadlines,
          sfSymbol: 'checkmark.circle',
          selectedSfSymbol: 'checkmark.circle.fill',
        ),
        IosNativeTabBarItem(
          label: '我的',
          icon: TpIcons.profile,
          selectedIcon: TpIcons.profile,
          sfSymbol: 'person',
          selectedSfSymbol: 'person.fill',
        ),
      ];

      Widget buildNativeBar(double width) => MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: width,
                  child: IosNativeTabBar(
                    selectedIndex: 0,
                    items: items,
                    onSelected: (_) {},
                  ),
                ),
              ),
            ),
          );

      await tester.pumpWidget(buildNativeBar(600));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(tester.widget<CNTabBar>(find.byType(CNTabBar)).items[2].label, 'Deadlines');

      await tester.pumpWidget(buildNativeBar(200));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(tester.widget<CNTabBar>(find.byType(CNTabBar)).items[2].label, 'DDL');
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'DesktopSidebar groups 导航 and 校园服务 (全部服务 + pinned shortcuts) and reacts to pin changes',
    (tester) async {
      final built = await _pumpWorkbenchApp(tester);
      final sidebar = find.byType(DesktopSidebar);

      // Section headers and default items.
      expect(find.descendant(of: sidebar, matching: find.text('导航')), findsOneWidget);
      expect(find.descendant(of: sidebar, matching: find.text('校园服务')), findsOneWidget);
      expect(find.descendant(of: sidebar, matching: find.text('全部服务')), findsOneWidget);

      // Default pinned feature (课程录播) sits under 校园服务 below 全部服务.
      final navHeaderY = tester.getTopLeft(
        find.descendant(of: sidebar, matching: find.text('导航')),
      ).dy;
      final servicesHeaderY = tester.getTopLeft(
        find.descendant(of: sidebar, matching: find.text('校园服务')),
      ).dy;
      final allServicesY = tester.getTopLeft(
        find.byKey(const ValueKey('desktop.sidebar-campus-services')),
      ).dy;
      final elrcPin = find.byKey(const ValueKey('desktop.sidebar-feature-elrc_recordings'));
      expect(elrcPin, findsOneWidget);
      expect(navHeaderY, lessThan(servicesHeaderY));
      expect(servicesHeaderY, lessThan(allServicesY));
      expect(allServicesY, lessThan(tester.getTopLeft(elrcPin).dy));

      // Updating pinned shortcuts updates sidebar reactively and tapping launches the feature.
      await built.storage.setPinnedQuickFeatureIds(const ['grades', 'elrc_recordings']);
      await tester.pumpAndSettle();
      final gradesPin = find.byKey(const ValueKey('desktop.sidebar-feature-grades'));
      expect(gradesPin, findsOneWidget);
      expect(
        tester.getTopLeft(gradesPin).dy,
        lessThan(tester.getTopLeft(elrcPin).dy),
      );

      await tester.tap(gradesPin);
      await tester.pumpAndSettle();
      expect(find.byType(GradesPage), findsOneWidget);
    },
    variant: const TargetPlatformVariant({TargetPlatform.linux}),
  );

  testWidgets(
    'AdaptiveFeedbackHost aligns toasts bottom-right in landscape sidebar UI and bottom-center in compact UI',
    (tester) async {
      await _pumpWorkbenchApp(tester, windowSize: const Size(1280, 800));

      showAdaptiveFeedback(message: '刷新失败', style: AdaptiveFeedbackStyle.error);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final wideRect = tester.getRect(find.text('刷新失败'));
      // Positioned on the right half of the 1280dp window.
      expect(wideRect.center.dx, greaterThan(900));
      adaptiveFeedbackHostKey.currentState?.dismiss();
      await tester.pumpAndSettle();

      // Compact mobile width (<600dp) aligns toast horizontally centered.
      tester.view.physicalSize = const Size(420, 800);
      await tester.pumpAndSettle();
      showAdaptiveFeedback(message: '已刷新', style: AdaptiveFeedbackStyle.success);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final compactRect = tester.getRect(find.text('已刷新'));
      expect(compactRect.center.dx, closeTo(210, 32));
      adaptiveFeedbackHostKey.currentState?.dismiss();
      await tester.pumpAndSettle();
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );
}
