import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/components/tp_cell.dart';
import 'package:techpie/components/tp_expansion_tile.dart';
import 'package:techpie/pages/debug_log_page.dart';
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

void main() {
  testWidgets('log tiles stay lazy and keep expansion on rollover', (
    tester,
  ) async {
    final logger = DebugLogger()..enabled = true;

    for (var index = 0; index < 500; index++) {
      _appendLog(logger, index);
    }

    await tester.pumpWidget(await _buildHost(logger, const DebugLogPage()));

    expect(tester.widgetList(find.byType(ExpansionTile)).length, lessThan(50));
    await tester.tap(find.text('operation-499'));
    await tester.pumpAndSettle();
    expect(find.text('{"index":499}'), findsOneWidget);

    _appendLog(logger, 500);
    await tester.pumpAndSettle();
    expect(logger.entries.length, 500);
    expect(find.text('operation-500'), findsOneWidget);
    expect(find.text('{"index":499}'), findsOneWidget);
    expect(find.text('{"index":500}'), findsNothing);

    await tester.enterText(
      find.byKey(const ValueKey('diagnostics.filter')),
      'OPERATION-500',
    );
    await tester.pumpAndSettle();
    expect(find.byType(TpExpansionTile), findsOneWidget);
    expect(find.text('operation-500'), findsOneWidget);
    expect(find.text('operation-499'), findsNothing);
  });

  testWidgets('log bursts update only the settings log rows', (tester) async {
    final logger = DebugLogger()..enabled = true;
    await tester.pumpWidget(await _buildHost(logger, const SettingsPage()));
    await tester.pumpAndSettle();

    final diagnostics = find.byKey(const ValueKey('settings.diagnostics-logs'));
    final other = find.byKey(const ValueKey('settings.contributors'));
    final diagnosticsBefore = tester.widget<TpCell>(diagnostics);
    final otherBefore = tester.widget<TpCell>(other);
    expect(diagnosticsBefore.subtitle, contains('0 条'));

    for (var index = 0; index < 20; index++) {
      _appendLog(logger, index);
    }
    await tester.pumpAndSettle();

    expect(tester.widget<TpCell>(diagnostics).subtitle, contains('20 条'));
    expect(tester.widget<TpCell>(other), same(otherBefore));
  });
}

void _appendLog(DebugLogger logger, int index) {
  final oldPrint = debugPrint;
  debugPrint = (String? message, {int? wrapWidth}) {};
  try {
    logger.log(
      method: 'GET',
      operation: 'operation-$index',
      requestSummary: {'index': index},
    );
  } finally {
    debugPrint = oldPrint;
  }
}

Future<Widget> _buildHost(DebugLogger logger, Widget page) async {
  SharedPreferences.setMockInitialValues({});
  final storage = StorageService(await SharedPreferences.getInstance());
  final client = LoggingHttpClient(
    logger,
    inner: MockClient((_) async => http.Response('', 404)),
  );
  final uni = UniAuthService();
  final auth = AuthService(storage, client, uni);
  final thirdParty = ThirdPartyAuthService(storage, client);
  final theme = ThemeService(storage);
  final schedule = ScheduleService(storage, client, auth, thirdParty);
  final campusCard = CampusCardService();
  final allowance = StudentAllowanceService(auth, thirdParty);
  addTearDown(client.close);
  addTearDown(allowance.dispose);
  addTearDown(campusCard.dispose);

  return ServiceProvider(
    authService: auth,
    debugLogger: logger,
    storageService: storage,
    themeService: theme,
    scheduleService: schedule,
    assignmentService:
        AssignmentService(storage, client, auth, thirdParty, schedule),
    thirdPartyAuthService: thirdParty,
    oaGymService: OaGymService(auth, storage, thirdParty),
    egateAppService: EgateAppService(auth, storage, thirdParty),
    studentAllowanceService: allowance,
    uniAuthService: uni,
    syncService: SyncService(auth, thirdParty, storage),
    updateService: UpdateService(),
    campusCardService: campusCard,
    ecardBindService: EcardBindService(),
    child: MaterialApp(theme: theme.lightTheme, home: page),
  );
}
