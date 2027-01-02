import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/components/components.dart';
import 'package:techpie/features/campus_card/app/demo_runtime_factory.dart';
import 'package:techpie/features/campus_card/data/mock/in_memory_ports.dart';
import 'package:techpie/pages/schedule_page.dart';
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
import 'package:techpie/widgets/adaptive_popup_menu_button.dart';
import 'package:techpie/widgets/blurred_app_bar.dart';

class _SignedInAuth extends AuthService {
  _SignedInAuth(super.storage, super.http, super.uniAuth);

  @override
  bool get isLoggedIn => true;
}

class _BoundThirdParty extends ThirdPartyAuthService {
  _BoundThirdParty(super.storage, super.http);

  @override
  bool get hasIdsBinding => true;
}

void main() {
  Future<ThemeService> createThemeService(AppThemeMode mode) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final themeService = ThemeService(StorageService(prefs));
    await themeService.setMode(mode);
    return themeService;
  }

  testWidgets(
    'Dark mode TpCard has no outer border while internal TpCell dividers still render',
    (WidgetTester tester) async {
      final themeService = await createThemeService(AppThemeMode.dark);
      final darkTheme = themeService.darkTheme;

      await tester.pumpWidget(
        MaterialApp(
          theme: darkTheme,
          home: const Scaffold(
            body: Center(
              child: TpCard(
                key: ValueKey('grouped-cell-card'),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TpCell(title: '第一项', showDivider: true),
                    TpCell(title: '第二项'),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

      final cardMaterial = tester.widget<Material>(
        find
            .descendant(
              of: find.byKey(const ValueKey('grouped-cell-card')),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(cardMaterial.color, TpTokens.darkSurface);
      final shape = cardMaterial.shape! as RoundedRectangleBorder;
      expect(shape.side, BorderSide.none);

      // Internal row divider stays visible inside the borderless dark card.
      final divider = tester.widget<Divider>(find.byType(Divider));
      expect(divider.color, TpTokens.darkBorder);
      expect(divider.color!.a, greaterThan(0));
    },
  );

  testWidgets(
    'AMOLED mode renders pure black canvas, pure black cells & top bar, and visible card border',
    (WidgetTester tester) async {
      final themeService = await createThemeService(AppThemeMode.amoled);
      final amoledTheme = themeService.darkTheme;

      await tester.pumpWidget(
        MaterialApp(
          theme: amoledTheme,
          home: const Scaffold(
            appBar: BlurredAppBar(
              title: Text('纯黑顶栏'),
              scrollProgress: 1.0,
            ),
            body: Center(
              child: TpCard(
                key: ValueKey('amoled-card'),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TpCell(title: '纯黑项一', showDivider: true),
                    TpCell(title: '纯黑项二'),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

      // Canvas is pure black.
      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
      expect(
        scaffold.backgroundColor ?? amoledTheme.scaffoldBackgroundColor,
        Colors.black,
      );

      // Card surface is pure black AND carries a crisp visible border.
      final cardMaterial = tester.widget<Material>(
        find
            .descendant(
              of: find.byKey(const ValueKey('amoled-card')),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(cardMaterial.color, Colors.black);
      final shape = cardMaterial.shape! as RoundedRectangleBorder;
      expect(shape.side.color, TpTokens.amoledBorder);
      expect(shape.side.width, greaterThan(0));

      // Top bar is pure black with subtle bottom border and no frosted gray BackdropFilter.
      expect(find.byType(BackdropFilter), findsNothing);
      final barBox = tester.widget<DecoratedBox>(
        find.byKey(TpFrostedBarSurface.amoledSurfaceKey),
      );
      final barDecoration = barBox.decoration as BoxDecoration;
      expect(barDecoration.color, Colors.black);
      expect(barDecoration.border, isNotNull);
      expect(barDecoration.boxShadow, isNull);
    },
  );

  testWidgets(
    'BlurredAppBar(flat: true) renders flat canvas surface with no frosted blur or shadow',
    (WidgetTester tester) async {
      final themeService = await createThemeService(AppThemeMode.light);
      final progress = ValueNotifier<double>(1.0);
      addTearDown(progress.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: themeService.lightTheme,
          home: TpAppBarScrollProgress(
            progress: progress,
            child: const Scaffold(
              appBar: BlurredAppBar(
                title: Text('平坦顶栏'),
                flat: true,
              ),
              body: SizedBox.expand(),
            ),
          ),
        ),
      );

      expect(find.byType(TpFrostedBarSurface), findsNothing);
      expect(find.byType(BackdropFilter), findsNothing);
      final flatMaterial = tester.widget<Material>(
        find.byKey(BlurredAppBar.flatSurfaceKey),
      );
      expect(flatMaterial.color, TpTokens.lightCanvas);
      expect(flatMaterial.elevation, 0);
    },
  );

  testWidgets(
    'SchedulePage uses flat AppBar with no shadow/gradient and icons on every menu item',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues({
        'schedule_show_saturday': false,
        'schedule_show_sunday': true,
        'schedule_show_ghost_courses': false,
      });
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      final logger = DebugLogger();
      final http = LoggingHttpClient(logger);
      final uniAuth = UniAuthService();
      final auth = _SignedInAuth(storage, http, uniAuth);
      final tpAuth = _BoundThirdParty(storage, http);
      final schedule = ScheduleService(storage, http, auth, tpAuth);
      final assignments = AssignmentService(storage, http, auth, tpAuth, schedule);
      final themeService = ThemeService(storage);
      await themeService.setMode(AppThemeMode.amoled);
      final runtime = await buildDemoRuntime();
      addTearDown(runtime.dispose);
      final campusCard = CampusCardService.withStore(
        InMemorySecureCredentialStore(),
        runtimeFactory: () => runtime,
      );

      await tester.pumpWidget(
        ServiceProvider(
          authService: auth,
          debugLogger: logger,
          storageService: storage,
          themeService: themeService,
          scheduleService: schedule,
          assignmentService: assignments,
          thirdPartyAuthService: tpAuth,
          oaGymService: OaGymService(auth, storage, tpAuth),
          egateAppService: EgateAppService(auth, storage, tpAuth),
          studentAllowanceService: StudentAllowanceService(auth, tpAuth),
          uniAuthService: uniAuth,
          syncService: SyncService(auth, tpAuth, storage),
          updateService: UpdateService(),
          ecardBindService: EcardBindService(),
          campusCardService: campusCard,
          child: MaterialApp(
            theme: themeService.darkTheme,
            home: const SchedulePage(),
          ),
        ),
      );
      await tester.pump();

      // AppBar is flat: no frosted bar surface, no BackdropFilter, no shadow,
      // and matches AMOLED pure-black canvas seamlessly with _ScheduleViewBar.
      final appBar = tester.widget<BlurredAppBar>(find.byType(BlurredAppBar));
      expect(appBar.flat, isTrue);
      expect(find.byType(TpFrostedBarSurface), findsNothing);
      expect(find.byType(BackdropFilter), findsNothing);
      final flatMaterial = tester.widget<Material>(
        find.byKey(BlurredAppBar.flatSurfaceKey),
      );
      expect(flatMaterial.color, Colors.black);
      expect(flatMaterial.elevation, 0);

      // Every non-divider item in SchedulePage's top-right menu has an explicit icon,
      // and toggleable items use distinct ON/OFF icons.
      final menuButton = tester.widget<AdaptivePopupMenuButton<String>>(
        find.byType(AdaptivePopupMenuButton<String>),
      );
      final nonDividers =
          menuButton.items.where((item) => !item.isDivider).toList();
      expect(nonDividers, isNotEmpty);
      for (final item in nonDividers) {
        expect(
          item.icon,
          isNotNull,
          reason: 'Menu item "${item.label}" must specify a PieUI icon',
        );
        expect(
          item.sfSymbol,
          isNotNull,
          reason: 'Menu item "${item.label}" must specify an SF Symbol',
        );
      }

      final byValue = {
        for (final item in nonDividers) item.value: item,
      };
      expect(byValue['saturday']!.icon, TpIcons.circle);
      expect(byValue['sunday']!.icon, TpIcons.checkCircle);
      expect(byValue['ghost']!.icon, TpIcons.eyeOff);
    },
  );
}
