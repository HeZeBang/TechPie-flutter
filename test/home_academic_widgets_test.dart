import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage_ohos/flutter_secure_storage_ohos.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/models/academic_certificate.dart';
import 'package:techpie/models/grade_record.dart';
import 'package:techpie/models/home_layout.dart';
import 'package:techpie/models/pnp_and_minor.dart';
import 'package:techpie/models/study_plan.dart';
import 'package:techpie/models/user_session.dart';
import 'package:techpie/services/academic_certificate_service.dart';
import 'package:techpie/services/assignment_service.dart';
import 'package:techpie/services/auth_service.dart';
import 'package:techpie/services/campus/campus_clients.dart';
import 'package:techpie/services/campus_card_service.dart';
import 'package:techpie/services/debug_logger.dart';
import 'package:techpie/services/ecard_bind_service.dart';
import 'package:techpie/services/egate_app_service.dart';
import 'package:techpie/services/grade_service.dart';
import 'package:techpie/services/http_client.dart';
import 'package:techpie/services/oa_gym_service.dart';
import 'package:techpie/services/pnp_minor_service.dart';
import 'package:techpie/services/schedule_service.dart';
import 'package:techpie/services/service_provider.dart';
import 'package:techpie/services/storage_service.dart';
import 'package:techpie/services/student_allowance_service.dart';
import 'package:techpie/services/study_plan_service.dart';
import 'package:techpie/services/sync_service.dart';
import 'package:techpie/services/theme_service.dart';
import 'package:techpie/services/third_party_auth_service.dart';
import 'package:techpie/services/uni_auth_service.dart';
import 'package:techpie/services/update_service.dart';
import 'package:techpie/widgets/home/home_campus_service_widgets.dart';

import 'support/fake_ids_client.dart';

const _ids = [
  HomeWidgetId.campusGrades,
  HomeWidgetId.campusStudyPlan,
  HomeWidgetId.campusCertificates,
  HomeWidgetId.campusPnpMinor,
];

void main() {
  testWidgets('small academic cards prioritize recent and actionable results', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService(await SharedPreferences.getInstance());
    await storage.saveSession(
      UserSession(
        userId: 'student',
        userName: 'Student',
        schoolName: 'ShanghaiTech',
        createdAt: DateTime(2026),
      ),
    );
    await storage.saveThirdPartyAccount(FakeIdsClient.account('bound'));
    final owner = jsonEncode(['student', 'bound']);
    await storage.saveGradeCache(
      owner,
      GradeScope.all.name,
      jsonEncode({
        'updated': '2026-11-28T10:00:00Z',
        'courses': [
          _grade('旧学期课程', '2025-2026 秋').toJson(),
          _grade('新学期课程', '2025-2026 春').toJson(),
        ],
      }),
    );
    await storage.saveStudyPlanCache(false, {
      'version': StudyPlanService.cacheVersion,
      'owner': owner,
      'snapshot': StudyPlanSnapshot(
        [
          PlanCategoryProgress('已达标分类', 0, met: true, completed: 10, requiredCredits: 10),
          PlanCategoryProgress('待达标分类', 0, met: false, completed: 2, requiredCredits: 10),
        ],
        20,
        12,
        DateTime(2026, 11, 28),
      ).toJson(),
    });
    final logger = DebugLogger();
    final http = LoggingHttpClient(logger);
    final uniAuth = UniAuthService();
    final auth = AuthService(storage, http, uniAuth);
    await auth.loadSession();
    final bindings = ThirdPartyAuthService(storage, http, idsClient: FakeIdsClient());
    await bindings.initialize();
    final clients = CampusClients(auth, bindings, storage: storage);
    final schedule = ScheduleService(storage, http, auth, bindings);
    final assignments = AssignmentService(storage, http, auth, bindings, schedule);
    final theme = ThemeService(storage);
    final gym = OaGymService(auth, storage, bindings);
    final activities = EgateAppService(auth, storage, bindings);
    final allowance = StudentAllowanceService(auth, bindings);
    final card = CampusCardService(storage: storage);
    final grades = GradeService(clients.eams, storage, auth, bindings);
    final plan = StudyPlanService(
      clients.eams,
      storage,
      () => (user: auth.session?.userId, ids: bindings.idsAccount?.account),
      Listenable.merge([auth, bindings]),
    );
    final certificates = AcademicCertificateService(clients.eams, storage, auth, bindings)
      ..records.addAll({
        CertificateKind.transcript: [
          const AcademicCertificate({'申请日期': '2026-03-01'}),
        ],
        CertificateKind.ranking: [
          const AcademicCertificate(
            {'申请时间': '2026年11月9日 08:10', '审核结果': '审核通过'},
            [CertificateDownload('PDF', '/download', 'GET', {})],
          ),
        ],
      });
    final applications = PnpMinorService(clients.eams, storage, auth, bindings)
      ..windows.addAll({
        AcademicApplicationTab.pnp: ApplicationWindow.closed,
        AcademicApplicationTab.minor: ApplicationWindow.open,
      })
      ..sections.addAll({
        '可报名专业': [const AcademicApplicationRow('仅可报名的专业', {})],
        '我的辅修申请': [
          const AcademicApplicationRow('近期申请的辅修', {'申请时间': '2026-11-28', '审核状态': '待审核'}),
        ],
      });

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 1000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    try {
      await tester.pumpWidget(
        ServiceProvider(
          authService: auth,
          debugLogger: logger,
          storageService: storage,
          themeService: theme,
          scheduleService: schedule,
          assignmentService: assignments,
          thirdPartyAuthService: bindings,
          oaGymService: gym,
          egateAppService: activities,
          studentAllowanceService: allowance,
          uniAuthService: uniAuth,
          syncService: SyncService(auth, bindings, storage, ecard: card),
          updateService: UpdateService(),
          campusCardService: card,
          ecardBindService: EcardBindService(),
          gradeService: grades,
          studyPlanService: plan,
          certificates: certificates,
          pnpMinor: applications,
          child: MaterialApp(
            theme: theme.darkTheme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(1.4),
              ),
              child: child!,
            ),
            home: Scaffold(
              body: SingleChildScrollView(
                child: Column(children: [
                  for (final id in _ids)
                    Builder(
                        builder: (context) => buildCampusServiceHomeWidget(
                              context,
                              id,
                              size: HomeWidgetSize.small,
                            ),),
                ],),
              ),
            ),
          ),
        ),
      );

      expect(find.text('GPA 4.00'), findsOneWidget);
      expect(find.text('平均绩点'), findsNothing);
      expect(find.text('新学期课程'), findsOneWidget);
      expect(find.text('旧学期课程'), findsNothing);
      expect(find.text('待达标分类'), findsOneWidget);
      expect(find.text('已达标分类'), findsNothing);
      expect(find.text('绩点与排名'), findsOneWidget);
      expect(find.text('PDF 可用'), findsOneWidget);
      expect(find.text('成绩单'), findsNothing);
      expect(find.text('P/NP 未开放'), findsOneWidget);
      expect(find.text('辅修 开放中'), findsOneWidget);
      expect(find.text('近期申请的辅修'), findsOneWidget);
      expect(find.text('仅可报名的专业'), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      applications.dispose();
      certificates.dispose();
      plan.dispose();
      grades.dispose();
      card.dispose();
      allowance.dispose();
      activities.dispose();
      gym.dispose();
      assignments.dispose();
      schedule.dispose();
      clients.dispose();
      http.close();
    }
  });
}

CourseGrade _grade(String name, String semester) => CourseGrade(
      semester: semester,
      courseCode: name,
      courseName: name,
      courseType: '必修',
      credits: 2,
      scoreText: 'A',
      gradePoint: 4,
      passed: true,
      isRetake: false,
    );
