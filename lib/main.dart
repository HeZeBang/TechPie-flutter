import 'dart:async';

import 'package:cupertino_native_better/cupertino_native_better.dart';
import 'package:desktop_webview_window/desktop_webview_window.dart' show runWebViewTitleBarWidget;
import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/utils/platform.dart';

import 'features/campus_card/app/app_providers.dart';
import 'island_background_refresh.dart';
import 'models/assignment.dart';
import 'models/third_party_account.dart';
import 'pages/campus_card_page.dart';
import 'services/academic_certificate_service.dart';
import 'services/announcement_service.dart';
import 'services/assignment_service.dart';
import 'services/auth_service.dart';
import 'services/campus/campus_clients.dart';
import 'services/campus/campus_file_share.dart';
import 'services/campus_card_service.dart';
import 'services/class_reminder_service.dart';
import 'services/course_catalog_service.dart';
import 'services/coursebench_service.dart';
import 'services/deadline_reminder_service.dart';
import 'services/deadline_widget_service.dart';
import 'services/debug_logger.dart';
import 'services/ecard_bind_service.dart';
import 'services/ecard_widget_service.dart';
import 'services/egate_app_service.dart';
import 'services/glance_settings_service.dart';
import 'services/grade_service.dart';
import 'services/holiday_travel_service.dart';
import 'services/home_widgets_service.dart';
import 'services/http_client.dart';
import 'services/ids/ids_client.dart';
import 'services/island_service.dart';
import 'services/library_sign_in_reminder_service.dart';
import 'services/oa_gym_service.dart';
import 'services/pnp_minor_service.dart';
import 'services/schedule_service.dart';
import 'services/screen_form_factor_service.dart';
import 'services/service_provider.dart';
import 'services/spending_alert_service.dart';
import 'services/spotlight_service.dart';
import 'services/startup_trace.dart';
import 'services/storage_service.dart';
import 'services/student_allowance_service.dart';
import 'services/student_leave_service.dart';
import 'services/study_plan_service.dart';
import 'services/sync_service.dart';
import 'services/theme_service.dart';
import 'services/third_party_auth_service.dart';
import 'services/uni_auth_service.dart';
import 'services/update_service.dart';
import 'services/usage_telemetry.dart';
import 'services/wear/android_wear_transport.dart';
import 'services/wear/techpie_wear_data_source.dart';
import 'services/wear/wear_engine_service.dart';
import 'services/wear/wear_protocol.dart';
import 'services/window_service.dart';
import 'spending_background_refresh.dart';
import 'widgets/adaptive_feedback.dart';
import 'widgets/announcement_host.dart';
import 'widgets/app_shell/app_shell.dart';
import 'widgets/glance/glance_gate.dart';
import 'widgets/privacy_consent.dart';
import 'widgets/update_dialogs.dart';

@pragma('vm:entry-point')
Future<void> spendingBackgroundRefresh() => runSpendingBackgroundRefresh();

@pragma('vm:entry-point')
Future<void> islandTimelineRebuild() => runIslandTimelineRebuild();

void main(List<String> args) async {
  StartupTrace.mark('main');
  // If this Flutter engine is a desktop_webview_window title bar (secondary
  // engine inside the webview popup), render the navigation controls and
  // return early — do not start the full TechPie app.
  if (runWebViewTitleBarWidget(args)) return;

  WidgetsFlutterBinding.ensureInitialized();
  StartupTrace.mark('binding');
  await initializePlatformCapabilities();
  StartupTrace.mark('platform_capabilities');
  WindowService.instance.ensureInitialized();
  if (isAndroid()) {
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
  }
  await initializeCampusUserAgent();
  StartupTrace.mark('campus_user_agent');
  // OHOS white-screen probe disabled to speed up startup. Re-enable by
  // restoring the runApp(_BootProbe...) calls and wrapping init in try/catch.
  // runApp(const _BootProbe(message: '启动中…'));
  // final SharedPreferences prefs;
  // try {
  //   prefs = await SharedPreferences.getInstance();
  // } catch (e, st) {
  //   runApp(_BootProbe(message: 'SharedPreferences 失败:\n$e\n\n$st'));
  //   return;
  // }
  // try {
  //   await _realMain(prefs);
  // } catch (e, st) {
  //   runApp(_BootProbe(message: '初始化失败:\n$e\n\n$st'));
  // }

  final prefs = await SharedPreferences.getInstance();
  StartupTrace.mark('preferences');
  await _realMain(prefs);
}

Future<void> _realMain(SharedPreferences prefs) async {
  StartupTrace.mark('real_main');
  final storageService = StorageService(prefs);
  final ScreenFormFactorService? screenFormFactorService =
      isAndroid() ? ScreenFormFactorService() : null;
  final GlanceSettings? glanceSettings = isAndroid() ? GlanceSettings(storageService) : null;
  final (package, _) = await (
    PackageInfo.fromPlatform().then((info) {
      StartupTrace.mark('package_info');
      return info;
    }),
    storageService.migrateLegacyDefaultColorScheme().then((_) {
      StartupTrace.mark('color_scheme_migration');
    }),
  ).wait;
  const collector = String.fromEnvironment(
    'TECHPIE_TELEMETRY_URL',
    defaultValue: 'https://techpie.services.geekpie.club/api/telemetry',
  );
  final telemetry = UsageTelemetry(
    prefs,
    endpoint: Uri.parse(collector),
    version:
        package.buildNumber.isEmpty ? package.version : '${package.version}+${package.buildNumber}',
    platform: kIsWeb ? 'web' : defaultTargetPlatform.name.toLowerCase(),
    existingInstall: storageService.privacyAccepted,
  );
  StartupTrace.mark('telemetry_constructed');
  final configuredProxy = supportsInAppProxy() && storageService.appProxyEnabled
      ? normalizeAppProxy(storageService.appProxyUrl)
      : '';
  final activeProxy = isValidAppProxy(configuredProxy) ? configuredProxy : '';
  configureAppProxy(activeProxy);
  final debugLogger = DebugLogger()..enabled = storageService.effectiveDiagnosticsEnabled;
  final httpClient = LoggingHttpClient(debugLogger);
  final uniAuthService = UniAuthService(
    logger: debugLogger,
    proxyUrl: activeProxy,
  );
  final authService = AuthService(
    storageService,
    httpClient,
    uniAuthService,
    logger: debugLogger,
  );
  final themeService = ThemeService(storageService);
  final campusCardService = CampusCardService(debugLogger: debugLogger, storage: storageService);
  final spendingAlertService = SpendingAlertService(storageService);
  final ecardBindService = EcardBindService();
  final ecardWidgetService = EcardWidgetService();
  final thirdPartyAuthService = ThirdPartyAuthService(
    storageService,
    httpClient,
    idsClient: IdsClient(logger: debugLogger),
  );
  final campusClients = CampusClients(
    authService,
    thirdPartyAuthService,
    storage: storageService,
    onAccountChanged: () => unawaited(CampusFileShare.clearScopedFiles()),
  );
  final scheduleService = ScheduleService(
    storageService,
    httpClient,
    authService,
    thirdPartyAuthService,
    eamsQueue: campusClients.eams.queue,
  );
  final oaGymService = OaGymService(
    authService,
    storageService,
    thirdPartyAuthService,
  );
  final egateAppService = EgateAppService.withClient(
    campusClients.emap,
    storageService,
    Listenable.merge([authService, thirdPartyAuthService]),
    () => thirdPartyAuthService.idsStudentId,
  );
  final isApple = !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS);
  final assignmentService = AssignmentService(
    storageService,
    httpClient,
    authService,
    thirdPartyAuthService,
    scheduleService,
    blackboardDeadlines: () => campusClients.blackboard.deadlines(),
    syncReminders: isApple,
  );
  final wearSource = isAndroid()
      ? TechPieWearDataSource(
          auth: authService,
          accounts: thirdPartyAuthService,
          assignments: assignmentService,
          campusCard: campusCardService,
          timetable: scheduleService,
        )
      : null;
  final wearEngineService = wearSource == null
      ? null
      : WearEngineService(
          transport: AndroidWearTransport(),
          metadata: PreferencesWearMetadata(prefs),
          source: wearSource,
          offlineCredential: wearSource.offlineCredential,
          adoptCurrentSchedule: wearSource.adoptCurrentSchedule,
        );
  final islandService = IslandService(storageService, scheduleService, assignmentService);
  final classReminderService = ClassReminderService(
    storageService,
    authService,
    scheduleService,
    assignmentService,
  );
  final librarySignInReminderService = LibrarySignInReminderService(
    storageService,
    authService,
    thirdPartyAuthService,
  );
  final deadlineWidgetService = DeadlineWidgetService(
    assignmentService,
    enabled: kIsWeb ||
        defaultTargetPlatform != TargetPlatform.linux ||
        storageService.deadlineWidgetsEnabled,
  );
  final homeWidgetsService = HomeWidgetsService(
    storageService,
    scheduleService,
    assignmentService,
    campusCardService,
  );
  final deadlineReminderService = isApple ? DeadlineReminderService(assignmentService) : null;
  final spotlightService = SpotlightService();
  final syncService = SyncService(
    authService,
    thirdPartyAuthService,
    storageService,
    ecard: campusCardService,
    logger: debugLogger,
  );
  campusCardService.onBindingChanged = syncService.forcePush;
  // It talks to GitHub rather than our backend, so it keeps its own client
  // instead of the logging one the API services share.
  final updateService = UpdateService();
  var loggingOut = false;

  authService.onLogout = () async {
    loggingOut = true;
    try {
      await spotlightService.clearDeadlines();
      if (wearEngineService != null) {
        unawaited(
          wearEngineService.clear(reason: 'logout').catchError((Object error) {
            if (error is! WearFailure) throw error;
          }),
        );
      }
      // Reset local cloud-sync key/state so another user never inherits them.
      await syncService.clearLocalStateOnLogout();
      // Queue Reminder reverts before clearing _remoteAssignments!
      await assignmentService.clearAllOverrides();
      await assignmentService.clearCache();
      scheduleService.clearOnLogout();
      await storageService.clearCampusCaches();
      await storageService.clearActivityVenueAttempts();
      await islandService.clearOnLogout();
      await classReminderService.clearOnLogout();
      await librarySignInReminderService.clearOnLogout();
      debugLogger.clear();
      await CampusFileShare.clearScopedFiles();
      oaGymService.clearSession();
      await homeWidgetsService.clearSchedule();
      await spotlightService.clearDeadlines();
      await thirdPartyAuthService.campusWebSession.prepare();
    } finally {
      loggingOut = false;
    }
  };

  // Cloud-sync push hook: after any binding mutation, best-effort push the new
  // state (throttled). Wired via post-construction setter to avoid a circular
  // dependency between ThirdPartyAuthService and SyncService.
  thirdPartyAuthService.onBindingsChanged = ({force = false}) {
    scheduleService.requestFetch();
    return force ? syncService.forcePush() : syncService.pushIfDue();
  };
  // Cloud-sync tombstone hook: record a deletion so the next LWW merge does
  // not resurrect an older remote copy of the unbound platform.
  thirdPartyAuthService.onUnbind = syncService.recordTombstone;

  // Cloud-sync pull hook: after a fresh SSO login, pull cloud bindings onto
  // this device (or probe Casdoor and surface the master-password restore prompt).
  authService.onLogin = () async {
    telemetry.firstLogin();
    if (!syncService.enabled) {
      try {
        await syncService.probeRemoteBackup();
      } catch (_) {}
      return;
    }
    try {
      await syncService.pull();
    } catch (_) {}
  };

  // Boot timings are opt-in (`--dart-define=BOOT_TRACE=true`); the marks are
  // compiled in but cost a constant check in normal builds.
  StartupTrace.mark('services_built');

  // -- Boot critical path: local I/O only --
  // Hydrate everything from caches so the first frame paints with data.
  thirdPartyAuthService.armDeferredHydration();
  final primarySession = authService.loadSession().then((_) {
    StartupTrace.mark('auth_session');
  });
  // Read independent keys together; notify about IDS after the primary
  // identity is in place so identity-scoped listeners see the right owner.
  await thirdPartyAuthService.initializeCritical(publishAfter: primarySession);
  StartupTrace.mark('third_party_critical');
  // Identity ordering: webview pages may read the owner as soon as they are
  // reachable, so attach before runApp. This only registers listeners and
  // triggers prefs/native WebView cleanup; it does not read secure storage.
  thirdPartyAuthService.campusWebSession.attachAuth(authService);
  StartupTrace.mark('web_session_attach');
  assignmentService.loadCached();
  StartupTrace.mark('assignment_cache');
  await scheduleService.loadCachedData();
  StartupTrace.mark('schedule_cache');

  // Register widget deep-link / shortcut channel handlers before runApp so a
  // cold launch from Payment Code does not flash Home before navigating; this
  // performs zero secure-storage reads.
  if (isIos() ||
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.macOS) ||
      isAndroid() ||
      isOhos()) {
    ecardWidgetService.initialize();
    StartupTrace.mark('ecard_widget_init');
  }
  if (isApple || isAndroid() || (!kIsWeb && defaultTargetPlatform == TargetPlatform.linux)) {
    deadlineWidgetService.initializeRoutes();
    StartupTrace.mark('deadline_widget_routes');
  }
  if (spotlightService.enabled) {
    spotlightService.initialize();
    StartupTrace.mark('spotlight_init');
  }

  runApp(
    TechPieApp(
      announcements: AnnouncementService(authService, prefs),
      courseBenchService: CourseBenchService(authService, prefs),
      telemetry: telemetry,
      authService: authService,
      debugLogger: debugLogger,
      storageService: storageService,
      themeService: themeService,
      scheduleService: scheduleService,
      assignmentService: assignmentService,
      thirdPartyAuthService: thirdPartyAuthService,
      oaGymService: oaGymService,
      egateAppService: egateAppService,
      uniAuthService: uniAuthService,
      syncService: syncService,
      updateService: updateService,
      campusClients: campusClients,
      campusCardService: campusCardService,
      ecardBindService: ecardBindService,
      ecardWidgetService: ecardWidgetService,
      screenFormFactorService: screenFormFactorService,
      glanceSettings: glanceSettings,
      wearEngineService: wearEngineService,
      deadlineWidgetService: deadlineWidgetService,
      homeWidgetsService: homeWidgetsService,
      deadlineReminderService: deadlineReminderService,
      spendingAlertService: spendingAlertService,
      spotlightService: spotlightService,
      islandService: islandService,
      classReminderService: classReminderService,
      librarySignInReminderService: librarySignInReminderService,
    ),
  );

  StartupTrace.mark('run_app');
  var deferredBootStarted = false;
  void startDeferredBootWork() {
    if (deferredBootStarted) return;
    deferredBootStarted = true;
    StartupTrace.mark('deferred_boot_start');
    // Everything below can touch secure storage or platform channels. Start
    // it only after the first frame has actually been rasterized, so the
    // pre-raster secure I/O is exactly the four critical reads above.
    unawaited(thirdPartyAuthService.hydrateDeferred());

    spendingAlertService.start(authService, campusCardService);
    StartupTrace.mark('spending_alert_start');
    if (isApple || isAndroid() || (!kIsWeb && defaultTargetPlatform == TargetPlatform.linux)) {
      deadlineWidgetService.initialize();
      StartupTrace.mark('deadline_widget_init');
    }
    if (homeWidgetsService.enabled) {
      homeWidgetsService.initialize();
      StartupTrace.mark('home_widgets_init');
    }
    if (spotlightService.enabled) {
      bool isSpotlightDeadlinesAllowed() =>
          !loggingOut &&
          storageService.privacyAccepted &&
          (authService.isLoggedIn ||
              thirdPartyAuthService.boundPlatforms.isNotEmpty ||
              assignmentService.visibleAssignments
                  .any((item) => item.kind == DeadlineKind.custom));
      spotlightService.attachAssignments(
        assignmentService,
        isAllowed: isSpotlightDeadlinesAllowed,
      );
      authService.addListener(spotlightService.refreshDeadlines);
      thirdPartyAuthService.addListener(spotlightService.refreshDeadlines);
    }

    islandService.start();
    StartupTrace.mark('island_start');
    classReminderService.start();
    librarySignInReminderService.start();
    StartupTrace.mark('class_reminder_start');
    unawaited(campusCardService.refreshAccount());

    // Build the campus-card runtime now that the first frame is up, so tapping
    // the pass does not pay for it. This used to run before the frame even
    // though it touches the credential store and the native channel.
    campusCardService.prepare();
    StartupTrace.mark('campus_card_prepare');
    if (wearEngineService != null) {
      unawaited(wearEngineService.reconcileAccount());
    }
  }

  var tracedFrames = 0;
  var firstFrameRasterized = false;
  late final void Function(List<FrameTiming>) onTimings;
  onTimings = (timings) {
    if (timings.isEmpty) return;
    if (!firstFrameRasterized) {
      firstFrameRasterized = true;
      StartupTrace.mark('first_frame_rasterized');
      startDeferredBootWork();
    }
    if (startupTraceEnabled) {
      for (final timing in timings) {
        if (tracedFrames >= 3) break;
        tracedFrames++;
        StartupTrace.mark(
          'frame_$tracedFrames '
          'build=${timing.buildDuration.inMicroseconds / 1000}ms '
          'raster=${timing.rasterDuration.inMicroseconds / 1000}ms',
        );
      }
    }
    if (!startupTraceEnabled || tracedFrames >= 3) {
      SchedulerBinding.instance.removeTimingsCallback(onTimings);
    }
  };
  SchedulerBinding.instance.addTimingsCallback(onTimings);

  WidgetsBinding.instance.addPostFrameCallback((_) {
    StartupTrace.mark('first_frame');
    // Safety net for platforms that do not report frame timings. The normal
    // path is first_frame_rasterized; this only avoids a permanently closed
    // network gate, and is never the signal used for acceptance metrics.
    Timer(const Duration(seconds: 2), () {
      if (!deferredBootStarted) {
        StartupTrace.mark('first_frame_fallback');
        if (!startupTraceEnabled) {
          SchedulerBinding.instance.removeTimingsCallback(onTimings);
        }
        startDeferredBootWork();
      }
    });
  });

  if (wearEngineService != null) {
    void accountChanged() => unawaited(wearEngineService.reconcileAccount());
    void deadlinesChanged() {
      if (wearEngineService.ready &&
          !assignmentService.loading &&
          (wearEngineService.getStatus()['capabilities'] as List).contains('ddl.display')) {
        unawaited(
          wearEngineService.refresh(resources: ['ddl']).catchError(
            (Object error) {
              if (error is! WearFailure) throw error;
            },
          ),
        );
      }
    }

    void scheduleChanged() {
      if (wearEngineService.ready &&
          !scheduleService.loading &&
          wearEngineService.supports('schedule.display')) {
        unawaited(
          wearEngineService.refresh(resources: ['schedule']).catchError((Object error) {
            if (error is! WearFailure) throw error;
          }),
        );
      }
    }

    scheduleService.addListener(scheduleChanged);
    assignmentService.addListener(scheduleChanged);
    authService.addListener(accountChanged);
    thirdPartyAuthService.addListener(accountChanged);
    campusCardService.addListener(accountChanged);
    assignmentService.addListener(deadlinesChanged);
  }

  // -- Background: renew tokens first (main SSO session + third-party in
  // parallel — they touch independent state), then fan out fetches that
  // depend on those tokens. The whole block is unawaited so the splash
  // never blocks. --
  unawaited(() async {
    // Derived cookies are optional for the first frame but every campus
    // request needs them. Wait for the post-frame hydration (or its failure)
    // before the first renewal/fetch; SessionNode also gates direct callers.
    await thirdPartyAuthService.deferredHydration;
    oaGymService.startProfileSync();
    StartupTrace.mark('oa_gym_profile_sync');
    // Primary SSO renewal uses Casdoor's refresh-token grant. Only an explicit
    // grant rejection (`invalid_grant` / `invalid_token`) means the user's
    // login expired; legacy sessions without a refresh token and transient
    // offline/timeout/5xx errors must not trigger a re-login prompt.
    final renewMain = authService.isLoggedIn
        ? authService.tryRenewSession()
        : Future.value(SessionRenewalResult.skipped);
    final renewThirdParty = thirdPartyAuthService.autoRenewIfNeeded();

    final results = await Future.wait([renewMain, renewThirdParty]);
    final mainResult = results[0] as SessionRenewalResult;
    final failedTp = results[1] as List<ThirdPartyPlatform>;

    if (mainResult.isExpired && !isIos()) {
      showAdaptiveFeedback(
        message: '登录已过期，请重新登录',
        style: AdaptiveFeedbackStyle.error,
        duration: const Duration(seconds: 4),
      );
    }
    if (failedTp.isNotEmpty && !isIos()) {
      showAdaptiveFeedback(
        message: '${failedTp.map((p) => p.label).join('、')} 续期失败',
        style: AdaptiveFeedbackStyle.error,
        duration: const Duration(seconds: 4),
      );
    }

    if (thirdPartyAuthService.hasIdsBinding) {
      // Through the funnel: the token renewals just above fire the same trigger,
      // and this used to be a second round on top of theirs.
      scheduleService.requestFetch(force: true);
    }
    if (authService.isLoggedIn || thirdPartyAuthService.boundPlatforms.isNotEmpty) {
      await assignmentService.fetchAssignments();
    }

    // Cloud-sync pull: if sync is enabled and this device has a cached master
    // key, silently pull the latest cloud bindings before any feature fetch
    // fires. If the device is enabled but has no key (new device with a cloud
    // backup), set the needsRestore flag so the UI can prompt for the master
    // password. All best-effort — sync failures never block boot.
    await syncService.loadCachedKey();

    if (authService.isLoggedIn) {
      if (syncService.enabled) {
        try {
          await syncService.pull();
        } catch (_) {
          // Network/Casdoor hiccup — next manual sync retries.
        }
      } else {
        try {
          await syncService.probeRemoteBackup();
        } catch (_) {}
      }
    }

    // All initial fetches done — now allow listener-triggered auto-refetch
    // so subsequent auth/binding changes don't double-fire.
    assignmentService.enableAutoRefetch();
  }());
}

// Disabled along with the boot probe above. Restore if the white-screen
// diagnostic is needed again.
// class _BootProbe extends StatelessWidget {
//   final String message;
//   const _BootProbe({required this.message});
//
//   @override
//   Widget build(BuildContext context) {
//     return MaterialApp(
//       home: Scaffold(
//         body: SafeArea(
//           child: Padding(
//             padding: const EdgeInsets.all(16),
//             child: SingleChildScrollView(
//               child: SelectableText(
//                 message,
//                 style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
//               ),
//             ),
//           ),
//         ),
//       ),
//     );
//   }
// }
class TechPieApp extends StatefulWidget {
  final UsageTelemetry? telemetry;
  final AnnouncementService? announcements;
  final CourseBenchService? courseBenchService;
  final AuthService authService;
  final DebugLogger debugLogger;
  final StorageService storageService;
  final ThemeService themeService;
  final ScheduleService scheduleService;
  final AssignmentService assignmentService;
  final ThirdPartyAuthService thirdPartyAuthService;
  final OaGymService oaGymService;
  final EgateAppService egateAppService;
  final UniAuthService uniAuthService;
  final SyncService syncService;
  final UpdateService updateService;
  final CampusClients? campusClients;
  final CampusCardService campusCardService;
  final EcardBindService ecardBindService;
  final EcardWidgetService? ecardWidgetService;
  final ScreenFormFactorService? screenFormFactorService;
  final GlanceSettings? glanceSettings;
  final WearEngineService? wearEngineService;
  final DeadlineWidgetService? deadlineWidgetService;
  final HomeWidgetsService? homeWidgetsService;
  final DeadlineReminderService? deadlineReminderService;
  final SpendingAlertService? spendingAlertService;
  final SpotlightService? spotlightService;
  final IslandService? islandService;
  final ClassReminderService? classReminderService;
  final LibrarySignInReminderService? librarySignInReminderService;

  const TechPieApp({
    super.key,
    this.telemetry,
    this.announcements,
    this.courseBenchService,
    required this.authService,
    required this.debugLogger,
    required this.storageService,
    required this.themeService,
    required this.scheduleService,
    required this.assignmentService,
    required this.thirdPartyAuthService,
    required this.oaGymService,
    required this.egateAppService,
    required this.uniAuthService,
    required this.syncService,
    required this.updateService,
    this.campusClients,
    required this.campusCardService,
    required this.ecardBindService,
    this.ecardWidgetService,
    this.screenFormFactorService,
    this.glanceSettings,
    this.wearEngineService,
    this.deadlineWidgetService,
    this.homeWidgetsService,
    this.deadlineReminderService,
    this.spendingAlertService,
    this.spotlightService,
    this.islandService,
    this.classReminderService,
    this.librarySignInReminderService,
  });

  @override
  State<TechPieApp> createState() => _TechPieAppState();
}

class _TechPieAppState extends State<TechPieApp> with WidgetsBindingObserver {
  final _navigatorKey = GlobalKey<NavigatorState>();
  final _nativeChromeObserver = CNTabBarRouteObserver();
  late CampusClients _campusClients;
  bool _ownsCampusClients = false;
  late AcademicCertificateService _certificates;
  AcademicCertificateService _createAcademicCertificateService() => AcademicCertificateService(
        _campusClients.eams,
        widget.storageService,
        widget.authService,
        widget.thirdPartyAuthService,
      );
  late PnpMinorService _pnpMinor;
  PnpMinorService _createPnpMinorService() => PnpMinorService(
        _campusClients.eams,
        widget.storageService,
        widget.authService,
        widget.thirdPartyAuthService,
      );
  late CourseCatalogService _courseCatalog;
  CourseCatalogService _createCourseCatalogService() => CourseCatalogService(
        _campusClients.eams,
        widget.storageService,
        widget.authService,
        widget.thirdPartyAuthService,
      );
  late GradeService _grades;
  GradeService _createGrades() => GradeService(
        _campusClients.eams,
        widget.storageService,
        widget.authService,
        widget.thirdPartyAuthService,
      );
  late HolidayTravelService _holidayTravel;
  HolidayTravelService _createHolidayTravel() => HolidayTravelService(
        _campusClients.emap,
        widget.storageService,
        Listenable.merge([widget.authService, widget.thirdPartyAuthService]),
      );
  late StudentLeaveService _studentLeave;
  StudentLeaveService _createStudentLeave() => StudentLeaveService(
        _campusClients.emap,
        widget.storageService,
        Listenable.merge([widget.authService, widget.thirdPartyAuthService]),
      );
  late StudentAllowanceService _studentAllowanceService;

  void _initCampusClients() {
    final external = widget.campusClients;
    if (external != null) {
      _campusClients = external;
      _ownsCampusClients = false;
    } else {
      _campusClients = CampusClients(
        widget.authService,
        widget.thirdPartyAuthService,
        storage: widget.storageService,
        eamsQueue: widget.scheduleService.eams.queue,
      );
      _ownsCampusClients = true;
    }
  }

  StudentAllowanceService _createStudentAllowanceService() => StudentAllowanceService(
        widget.authService,
        widget.thirdPartyAuthService,
        logger: widget.debugLogger,
      );

  late StudyPlanService _studyPlanService;
  StudyPlanService _createStudyPlanService() => StudyPlanService(
        _campusClients.eams,
        widget.storageService,
        _campusClients.eams.session.identity,
        Listenable.merge([widget.authService, widget.thirdPartyAuthService]),
      );

  /// The silent check runs at launch and whenever the app comes back to the
  /// foreground, but not more often than this: a resume is not a reason to hit
  /// the network, and the answer does not change that fast.
  static const _autoCheckInterval = Duration(minutes: 30);

  DateTime? _lastAutoCheck;
  bool _promptedThisLaunch = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initCampusClients();
    _pnpMinor = _createPnpMinorService();
    _courseCatalog = _createCourseCatalogService();
    _grades = _createGrades();
    _holidayTravel = _createHolidayTravel();
    _studentLeave = _createStudentLeave();
    widget.wearEngineService?.resumeSync();
    _studentAllowanceService = _createStudentAllowanceService();
    unawaited(_checkForUpdatesQuietly());
    _certificates = _createAcademicCertificateService();
    widget.ecardWidgetService?.setOpenPayHandler(_openEcardPayCode);
    widget.deadlineWidgetService?.setOpenHandler(_openDeadlines);
    widget.homeWidgetsService?.setOpenScheduleHandler(_openSchedule);
    widget.spotlightService?.setCommandHandler(_openSpotlightCommand);
    _studyPlanService = _createStudyPlanService();
    widget.deadlineReminderService?.initialize();
  }

  @override
  void didUpdateWidget(covariant TechPieApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    var clientsChanged = false;
    if (oldWidget.campusClients != widget.campusClients) {
      if (_ownsCampusClients) _campusClients.dispose();
      _initCampusClients();
      clientsChanged = true;
    } else if (_ownsCampusClients &&
        (oldWidget.authService != widget.authService ||
            oldWidget.thirdPartyAuthService != widget.thirdPartyAuthService ||
            oldWidget.storageService != widget.storageService)) {
      _campusClients.dispose();
      _initCampusClients();
      clientsChanged = true;
    } else if (_ownsCampusClients && oldWidget.scheduleService != widget.scheduleService) {
      _campusClients.eams.shareQueueWith(widget.scheduleService.eams);
    }
    if (clientsChanged ||
        oldWidget.authService != widget.authService ||
        oldWidget.thirdPartyAuthService != widget.thirdPartyAuthService ||
        oldWidget.storageService != widget.storageService) {
      _certificates.dispose();
      _certificates = _createAcademicCertificateService();
      _pnpMinor.dispose();
      _pnpMinor = _createPnpMinorService();
      _holidayTravel.dispose();
      _holidayTravel = _createHolidayTravel();
      _studentLeave.dispose();
      _studentLeave = _createStudentLeave();
    }
    if (clientsChanged ||
        oldWidget.authService != widget.authService ||
        oldWidget.thirdPartyAuthService != widget.thirdPartyAuthService ||
        oldWidget.storageService != widget.storageService) {
      _grades.dispose();
      _grades = _createGrades();
    }
    if (clientsChanged ||
        oldWidget.authService != widget.authService ||
        oldWidget.thirdPartyAuthService != widget.thirdPartyAuthService ||
        oldWidget.storageService != widget.storageService) {
      _courseCatalog.dispose();
      _courseCatalog = _createCourseCatalogService();
    }
    if (oldWidget.authService != widget.authService ||
        oldWidget.thirdPartyAuthService != widget.thirdPartyAuthService ||
        oldWidget.debugLogger != widget.debugLogger) {
      _studentAllowanceService.dispose();
      _studentAllowanceService = _createStudentAllowanceService();
    }
    if (clientsChanged ||
        oldWidget.authService != widget.authService ||
        oldWidget.thirdPartyAuthService != widget.thirdPartyAuthService ||
        oldWidget.storageService != widget.storageService) {
      _studyPlanService.dispose();
      _studyPlanService = _createStudyPlanService();
    }
    if (oldWidget.deadlineWidgetService != widget.deadlineWidgetService) {
      oldWidget.deadlineWidgetService?.clearOpenHandler();
      widget.deadlineWidgetService?.setOpenHandler(_openDeadlines);
    }
    if (oldWidget.homeWidgetsService != widget.homeWidgetsService) {
      oldWidget.homeWidgetsService?.clearOpenScheduleHandler();
      widget.homeWidgetsService?.setOpenScheduleHandler(_openSchedule);
    }
    if (oldWidget.spotlightService != widget.spotlightService) {
      oldWidget.spotlightService?.setCommandHandler(null);
      widget.spotlightService?.setCommandHandler(_openSpotlightCommand);
    }
    if (oldWidget.deadlineReminderService != widget.deadlineReminderService) {
      oldWidget.deadlineReminderService?.dispose();
      widget.deadlineReminderService?.initialize();
    }
    if (oldWidget.ecardWidgetService == widget.ecardWidgetService) return;
    oldWidget.ecardWidgetService?.clearOpenPayHandler();
    widget.ecardWidgetService?.setOpenPayHandler(_openEcardPayCode);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.ecardWidgetService?.clearOpenPayHandler();
    widget.screenFormFactorService?.dispose();
    widget.glanceSettings?.dispose();
    widget.deadlineWidgetService?.dispose();
    widget.homeWidgetsService?.dispose();
    widget.spotlightService?.dispose();
    widget.deadlineReminderService?.dispose();
    widget.spendingAlertService?.dispose();
    _studyPlanService.dispose();
    widget.islandService?.dispose();
    widget.classReminderService?.dispose();
    widget.librarySignInReminderService?.dispose();
    _holidayTravel.dispose();
    _studentLeave.dispose();
    _studentAllowanceService.dispose();
    _certificates.dispose();
    _pnpMinor.dispose();
    _courseCatalog.dispose();
    _grades.dispose();
    if (_ownsCampusClients) _campusClients.dispose();
    widget.telemetry?.dispose();
    widget.announcements?.dispose();
    widget.courseBenchService?.dispose();
    widget.campusCardService.dispose();
    widget.wearEngineService?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      widget.telemetry?.opened();
      // Coming back is a cheap moment to top the SSO token up, and it is
      // guarded: a token with time left is left alone.
      widget.wearEngineService?.resumeSync();
      unawaited(widget.authService.tryRenewSession());
      unawaited(widget.spendingAlertService?.synchronize());
      unawaited(widget.islandService?.onAppResumed());
      unawaited(widget.classReminderService?.synchronize());
      unawaited(_checkForUpdatesQuietly());
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      widget.wearEngineService?.suspendSync();
    }
  }

  /// The check nobody asked for.
  ///
  /// It may raise the update dialog, and says nothing else: a network the user
  /// cannot do anything about is not worth interrupting them over, and the manual
  /// check — the one they did ask for — reports all of it, with a way out.
  Future<void> _checkForUpdatesQuietly() async {
    final now = DateTime.now();
    final last = _lastAutoCheck;
    if (last != null && now.difference(last) < _autoCheckInterval) return;
    _lastAutoCheck = now;
    // One prompt per launch: a dialog that reappears on every resume is worse
    // than not mentioning the update at all.
    if (_promptedThisLaunch) return;

    final current = await UpdateService.currentProductVersion();
    if (current == null || !mounted) return;

    final ReleaseInfo? release;
    try {
      release = await widget.updateService.checkForUpdate(current);
    } on UpdateCheckException {
      return;
    }
    if (release == null || !mounted) return;

    // This State sits above the MaterialApp, so its own context has no
    // MaterialLocalizations and no navigator to put a dialog on; ask the app's
    // navigator instead.
    final dialogContext = _navigatorKey.currentContext;
    if (dialogContext == null || !dialogContext.mounted) return;
    _promptedThisLaunch = true;
    Future<void> show() async {
      if (mounted && dialogContext.mounted) {
        await showUpdateAvailableDialog(dialogContext, release!);
      }
    }

    final announcements = widget.announcements;
    await (announcements == null ? show() : announcements.duringUpdatePrompt(show));
  }

  Future<void> _openSchedule() async {
    if (widget.announcements?.readerClosed case final reader?) {
      await reader;
      if (!mounted) return;
    }
    _navigatorKey.currentState?.popUntil((route) => route is! PopupRoute);
    appShellPendingSchedule.value = true;
  }

  Future<void> _openDeadlines() async {
    if (widget.announcements?.readerClosed case final reader?) {
      await reader;
      if (!mounted) return;
    }
    // Only dialogs and sheets are dismissed: a login or player covering the
    // shell stays, and back from it lands on the Deadlines tab.
    _navigatorKey.currentState?.popUntil((route) => route is! PopupRoute);
    appShellPendingDeadlines.value = true;
  }

  Future<void> _openEcardPayCode() async {
    if (widget.announcements?.readerClosed case final reader?) {
      await reader;
      if (!mounted) return;
    }
    // The shell performs the push: it knows which stack the entry belongs in —
    // the Home tab's on iOS — and it is still there after a cold start.
    _navigatorKey.currentState?.popUntil((route) => route is! PopupRoute);
    appShellPendingEcardEntry.value = CampusCardEntry.paymentCode;
  }

  void _openSpotlightCommand(String commandId) {
    if (widget.announcements?.readerClosed case final reader?) {
      unawaited(
        reader.then((_) {
          if (mounted) _openSpotlightCommand(commandId);
        }),
      );
      return;
    }
    if (commandId.startsWith('tab.') ||
        commandId == 'action.edit_home' ||
        commandId.startsWith('deadline.')) {
      _navigatorKey.currentState?.popUntil((route) => route.isFirst);
    } else {
      _navigatorKey.currentState?.popUntil((route) => route is! PopupRoute);
    }
    appShellPendingCommandId.value = commandId;
  }

  @override
  Widget build(BuildContext context) => CampusCardProviders(
        key: ObjectKey(widget.campusCardService),
        loadRuntime: () => widget.campusCardService.runtime,
        homeWidgetPort: widget.ecardWidgetService,
        spendingAlertPort: widget.spendingAlertService,
        child: _buildApp(),
      );

  Widget _withSystemPalette(Widget child) {
    if (!supportsSystemDynamicColor()) return child;
    return DynamicColorBuilder(
      builder: (lightDynamic, darkDynamic) {
        // The palette plugin reports null while its platform lookup is pending.
        if (lightDynamic != null || darkDynamic != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              widget.themeService.updateSystemSchemes(lightDynamic, darkDynamic);
            }
          });
        }
        return child;
      },
    );
  }

  Widget _buildApp() {
    return ListenableBuilder(
      listenable: widget.themeService,
      builder: (context, _) => ServiceProvider(
        announcements: widget.announcements,
        courseBenchService: widget.courseBenchService,
        authService: widget.authService,
        debugLogger: widget.debugLogger,
        storageService: widget.storageService,
        telemetry: widget.telemetry,
        studyPlanService: _studyPlanService,
        themeService: widget.themeService,
        scheduleService: widget.scheduleService,
        assignmentService: widget.assignmentService,
        thirdPartyAuthService: widget.thirdPartyAuthService,
        oaGymService: widget.oaGymService,
        egateAppService: widget.egateAppService,
        campusClients: _campusClients,
        certificates: _certificates,
        pnpMinor: _pnpMinor,
        courseCatalog: _courseCatalog,
        gradeService: _grades,
        studentLeaveService: _studentLeave,
        studentAllowanceService: _studentAllowanceService,
        uniAuthService: widget.uniAuthService,
        syncService: widget.syncService,
        updateService: widget.updateService,
        campusCardService: widget.campusCardService,
        ecardBindService: widget.ecardBindService,
        ecardWidgetService: widget.ecardWidgetService,
        screenFormFactorService: widget.screenFormFactorService,
        glanceSettings: widget.glanceSettings,
        wearEngineService: widget.wearEngineService,
        deadlineWidgetService: widget.deadlineWidgetService,
        homeWidgetsService: widget.homeWidgetsService,
        deadlineReminderService: widget.deadlineReminderService,
        spendingAlertService: widget.spendingAlertService,
        spotlightService: widget.spotlightService,
        holidayTravelService: _holidayTravel,
        islandService: widget.islandService,
        classReminderService: widget.classReminderService,
        librarySignInReminderService: widget.librarySignInReminderService,
        child: MaterialApp(
          navigatorKey: _navigatorKey,
          scaffoldMessengerKey: rootMessengerKey,
          navigatorObservers: [FeedbackRouteObserver(), _nativeChromeObserver],
          builder: (context, child) {
            final host = GlanceGate(
              child: AdaptiveFeedbackHost(
                key: adaptiveFeedbackHostKey,
                child: child ?? const SizedBox.shrink(),
              ),
            );
            if (!isAndroid()) return _withSystemPalette(host);
            final isDark = Theme.of(context).brightness == Brightness.dark;
            final iconBrightness = isDark ? Brightness.light : Brightness.dark;
            return AnnotatedRegion<SystemUiOverlayStyle>(
              value: SystemUiOverlayStyle(
                statusBarColor: Colors.transparent,
                statusBarIconBrightness: iconBrightness,
                statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
                systemNavigationBarColor: Colors.transparent,
                systemNavigationBarDividerColor: Colors.transparent,
                systemNavigationBarIconBrightness: iconBrightness,
                systemNavigationBarContrastEnforced: false,
              ),
              child: _withSystemPalette(host),
            );
          },
          title: 'TechPie',
          theme: widget.themeService.lightTheme,
          darkTheme: widget.themeService.darkTheme,
          themeMode: widget.themeService.themeMode,
          home: PrivacyGate(
            onAccepted: () {
              if (mounted) setState(() {});
            },
            child: widget.announcements == null
                ? const AppShell()
                : AnnouncementHost(service: widget.announcements!, child: const AppShell()),
          ),
        ),
      ),
    );
  }
}
