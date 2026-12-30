import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/cupertino.dart' show CupertinoDatePicker;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/components/tp_dialog.dart';
import 'package:techpie/components/tp_text_form_field.dart';
import 'package:techpie/pages/activity_venue_applications_dialog.dart';
import 'package:techpie/pages/activity_venue_booking_dialog.dart';
import 'package:techpie/services/activity_venue_service.dart';
import 'package:techpie/services/campus/campus_errors.dart';
import 'package:techpie/services/campus/emap_client.dart';
import 'package:techpie/services/storage_service.dart';
import 'package:techpie/widgets/adaptive_date_picker.dart';
import 'package:techpie/widgets/adaptive_select.dart';
import 'package:techpie/widgets/schedule_picker_sheet.dart';

import 'campus/campus_fixture.dart';

const _venue = ActivityVenue('venue-1', '电影舒缓室', '活动中心', '');
const _number = 'application-1';
final _localApplication = (
  number: _number,
  day: '2026-12-04',
  venueId: _venue.id,
  venueName: _venue.name,
);
const _saveDetail = 'T_XG_HDCG_XSSQ_MX_SAVE';

ActivityVenueBookingInput _input([List<String> slots = const ['a', 'b']]) =>
    ActivityVenueBookingInput(
      date: DateTime(2026, 12, 4),
      slots: slots,
      department: '99',
      otherDepartment: '活动小组',
      people: 3,
      reason: '小组活动 A&B',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('only a confirmed submit saves and verifies detail before sending the application',
      () async {
    final school = await _School.create();
    expect((await school.service.prepareBooking(_venue)).single.id, '99');
    expect(school.writes, isEmpty);
    final receipt = await school.service.submit(_venue, _input());
    expect(receipt, (number: _number, existing: false));
    expect(school.newService().recentApplications(), isEmpty);
    expect(school.writes, ['detail', 'verified', 'final']);
    expect(school.details?['SDDM'], 'a,b');
    expect(school.details?['BMMC'], '活动小组');
    expect(school.details?['SQLY'], '小组活动 A&B');
    expect(school.header?['SQBH'], _number);
    expect(school.header?['SQRQ'], '2026-12-01');
    expect(school.header?['XH'], 'fixture-student');
    final saved = school.preferences
        .getKeys()
        .where((key) => key.contains('activity_venue_attempts'))
        .map(school.preferences.getString)
        .join();
    expect(saved, contains(_number));
    expect(saved, isNot(contains('fixture-student')));
    expect(saved, isNot(contains('小组活动')));
  });

  test('pending detail resumes by the same number without another detail write', () async {
    final school = await _School.create();
    school.detailTimeout = true;
    await expectLater(school.service.submit(_venue, _input()), fails(CampusErrorKind.rejected));
    expect(school.writes, ['detail']);
    school.details = school.lastDetail;
    final reopened = school.newService();
    expect(reopened.recentApplications(), [_localApplication]);
    expect(await reopened.checkApplication(_number), ActivityVenueApplicationStatus.detailSaved);
    expect(await reopened.submit(_venue, _input()), (number: _number, existing: false));
    expect(school.writes, ['detail', 'verified', 'verified', 'final']);
  });

  test('a saved draft cannot be finalized after one of its slots becomes unavailable', () async {
    final school = await _School.create();
    school.detailTimeout = true;
    await expectLater(school.service.submit(_venue, _input()), fails(CampusErrorKind.rejected));
    school.details = school.lastDetail;
    school.available = false;
    await expectLater(
      school.newService().submit(_venue, _input()),
      fails(CampusErrorKind.rejected),
    );
    expect(school.writes, ['detail', 'verified']);
    expect(school.newService().recentApplications(), [_localApplication]);
  });

  test('an unknown final result blocks an overlapping retry and can be reconciled', () async {
    final school = await _School.create();
    school.finalTimeout = true;
    final pending =
        isA<ActivityVenuePendingApplication>().having((error) => error.number, 'number', _number);
    await expectLater(
      school.service.submit(_venue, _input()),
      throwsA(pending),
    );
    final reopened = school.newService();
    await expectLater(reopened.submit(_venue, _input(['b'])), fails(CampusErrorKind.rejected));
    await expectLater(reopened.submit(_venue, _input()), fails(CampusErrorKind.rejected));
    expect(
      await reopened.checkApplication(_number),
      ActivityVenueApplicationStatus.awaitingConfirmation,
    );
    school.submitted = true;
    expect(await reopened.checkApplication(_number), ActivityVenueApplicationStatus.submitted);
    expect(school.newService().recentApplications(), isEmpty);
    expect(await reopened.submit(_venue, _input()), (number: _number, existing: true));
    expect(school.writes, ['detail', 'verified', 'final']);
  });

  test('authentication expiry after the final POST never triggers a replay', () async {
    final school = await _School.create();
    school.finalAuthExpired = true;
    await expectLater(school.service.submit(_venue, _input()), fails(CampusErrorKind.rejected));
    expect(school.newService().recentApplications(), [_localApplication]);
    await expectLater(
      school.newService().submit(_venue, _input()),
      fails(CampusErrorKind.rejected),
    );
    expect(school.writes, ['detail', 'verified', 'final']);
  });

  test('failure before dispatch leaves the next submission able to continue', () async {
    final beforeDetail = await _School.create();
    beforeDetail.failBootstrapNumber = 2;
    await expectLater(
      beforeDetail.service.submit(_venue, _input()),
      fails(CampusErrorKind.network),
    );
    expect(beforeDetail.writes, isEmpty);
    expect(beforeDetail.service.recentApplications(), isEmpty);
    expect(await beforeDetail.service.submit(_venue, _input()), (number: _number, existing: false));

    final beforeFinal = await _School.create();
    beforeFinal.failBootstrapNumber = 3;
    await expectLater(beforeFinal.service.submit(_venue, _input()), fails(CampusErrorKind.network));
    expect(beforeFinal.writes, ['detail', 'verified']);
    expect(
      await beforeFinal.newService().submit(_venue, _input()),
      (number: _number, existing: false),
    );
    expect(beforeFinal.writes, ['detail', 'verified', 'verified', 'final']);
  });

  test('reauthentication cleanup keeps uncertain writes scoped to the original account', () async {
    final school = await _School.create();
    school.finalTimeout = true;
    await expectLater(school.service.submit(_venue, _input()), fails(CampusErrorKind.rejected));
    final storage = StorageService(school.preferences);
    await storage.writeEmapCache('fixture', 'cached data');
    await storage.clearCampusCaches();
    expect(storage.readEmapCache('fixture'), isNull);

    final owner = school.fixture.identity;
    school.fixture.identity = (user: 'other', ids: 'other');
    expect(school.newService().recentApplications(), isEmpty);
    school.fixture.identity = owner;
    expect(school.newService().recentApplications(), [_localApplication]);
    await expectLater(
      school.newService().submit(_venue, _input()),
      fails(CampusErrorKind.rejected),
    );
    expect(school.writes, ['detail', 'verified', 'final']);
  });

  test('a contradictory server success is treated as uncertain and cannot be replayed', () async {
    final school = await _School.create();
    school.conflictingFinal = true;
    await expectLater(school.service.submit(_venue, _input()), fails(CampusErrorKind.rejected));
    await expectLater(school.service.submit(_venue, _input()), fails(CampusErrorKind.rejected));
    expect(school.writes, ['detail', 'verified', 'final']);
  });

  test('repeated department rows are shown once and conflicting rows fail safely', () async {
    final school = await _School.create();
    school.extraDepartmentName = '其他';
    expect(await school.service.prepareBooking(_venue), [(id: '99', name: '其他')]);
    school.extraDepartmentName = '另一个部门';
    await expectLater(school.service.prepareBooking(_venue), fails(CampusErrorKind.parseFailed));
    expect(school.writes, isEmpty);
  });

  test('a definitive school rejection retries the final stage only', () async {
    final school = await _School.create();
    school.finalReject = true;
    await expectLater(school.service.submit(_venue, _input()), fails(CampusErrorKind.rejected));
    school.finalReject = false;
    expect(await school.newService().submit(_venue, _input()), (number: _number, existing: false));
    expect(school.writes, ['detail', 'verified', 'final', 'verified', 'final']);
  });

  test('changed availability and unsupported school forms never send a write', () async {
    final school = await _School.create();
    school.extraFields = true;
    await expectLater(school.service.prepareBooking(_venue), fails(CampusErrorKind.rejected));
    school.extraFields = false;
    school.available = false;
    await expectLater(school.service.submit(_venue, _input()), fails(CampusErrorKind.rejected));
    expect(school.writes, isEmpty);
    expect(school.fixture.requests.where((r) => r.uri.path.contains('zdscwid')), isEmpty);
  });

  test('a date that becomes too early while the form is open cannot be submitted', () async {
    final school = await _School.create();
    await school.service.prepareBooking(_venue);
    school.bookingDelay = 4;
    await expectLater(school.service.submit(_venue, _input()), fails(CampusErrorKind.rejected));
    expect(school.writes, isEmpty);
    expect(school.fixture.requests.where((r) => r.uri.path.contains('zdscwid')), isEmpty);
  });

  test('account change while the detail request is in flight stops final submission', () async {
    final school = await _School.create();
    school.saveStarted = Completer<void>();
    school.resumeSave = Completer<void>();
    final request = school.service.submit(_venue, _input());
    await school.saveStarted!.future;
    final failed = expectLater(request, fails(CampusErrorKind.sessionExpired));
    school.fixture.identity = (user: 'changed-user', ids: 'changed-ids');
    school.resumeSave!.complete();
    await failed;
    expect(school.writes, ['detail']);
  });

  test('submitting through two form instances only sends one application', () async {
    final school = await _School.create();
    school.saveStarted = Completer<void>();
    school.resumeSave = Completer<void>();
    final original = school.service.submit(_venue, _input());
    await school.saveStarted!.future;
    try {
      await expectLater(
        school.newService().submit(_venue, _input()),
        fails(CampusErrorKind.rejected),
      );
    } finally {
      school.resumeSave!.complete();
    }
    expect(await original, (number: _number, existing: false));
    expect(school.writes, ['detail', 'verified', 'final']);
  });

  test('a pending number remains visible after its date passes even when Egate is offline',
      () async {
    final school = await _School.create();
    school.finalTimeout = true;
    await expectLater(school.service.submit(_venue, _input()), fails(CampusErrorKind.rejected));
    school.now = DateTime.utc(2026, 12, 4, 16, 5);
    school.historyUnavailable = true;
    final reopened = school.newService();
    expect((await school.newVenueService().loadDateWindow()).first, DateTime(2026, 12, 6));
    expect(reopened.recentApplications(), [_localApplication]);
    await expectLater(reopened.checkApplication(_number), fails(CampusErrorKind.network));
    expect(reopened.recentApplications(), [_localApplication]);
    school.historyUnavailable = false;
    school.submitted = true;
    expect(await reopened.checkApplication(_number), ActivityVenueApplicationStatus.submitted);
    school.now = DateTime.utc(2026, 12, 12);
    expect(reopened.recentApplications(), isEmpty);
    expect(school.writes, ['detail', 'verified', 'final']);
  });

  testWidgets('the check dialog reveals a labeled number on demand and hides it on account change',
      (tester) async {
    final school = await _School.create();
    await tester.runAsync(() async {
      school.finalTimeout = true;
      await expectLater(school.service.submit(_venue, _input()), fails(CampusErrorKind.rejected));
      final key = school.preferences.getKeys().singleWhere(
            (key) => key.contains('activity_venue_attempts'),
          );
      final saved = jsonDecode(school.preferences.getString(key)!) as List;
      (saved.single as Map).remove('venueName'); // Simulate an older local record.
      await school.preferences.setString(key, jsonEncode(saved));
    });
    school.historyUnavailable = true;
    final requestCount = school.fixture.requests.length;
    final accountChanges = ChangeNotifier();
    addTearDown(accountChanges.dispose);
    final app = MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showActivityVenueApplicationsDialog(
              context,
              school.service,
              accountChanges,
              knownVenueNames: {_venue.id: _venue.name},
            ),
            child: const Text('打开核对'),
          ),
        ),
      ),
    );
    await tester.pumpWidget(app);
    await tester.tap(find.text('打开核对'));
    await tester.pumpAndSettle();
    expect(find.text(_venue.name), findsOneWidget);
    expect(find.text('预约日期 2026年12月4日'), findsOneWidget);
    expect(find.text(_number), findsNothing);
    await tester.tap(find.text('查看编号'));
    await tester.pumpAndSettle();
    expect(find.text('Egate 申请编号'), findsOneWidget);
    expect(find.text(_number), findsOneWidget);
    await tester.tap(find.text('收起编号'));
    await tester.pumpAndSettle();
    expect(find.text(_number), findsNothing);
    await tester.tap(find.text('查看编号'));
    await tester.pumpAndSettle();
    expect(school.fixture.requests, hasLength(requestCount));
    expect(find.text('查询学校记录'), findsOneWidget);
    school.fixture.identity = (user: 'other', ids: 'other');
    accountChanges.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text(_number), findsNothing);
  });

  testWidgets('the form requires confirmation and going back creates no school request',
      variant: const TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.iOS,
        TargetPlatform.macOS,
        TargetPlatform.linux,
        TargetPlatform.windows,
      }), (tester) async {
    final school = await _School.create();
    ActivityVenueReceipt? receipt;
    tester.view.physicalSize = const Size(380, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.3)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              child: const Text('打开原生表单'),
              onPressed: () async {
                receipt = await showActivityVenueBookingDialog(
                  context,
                  venue: _venue,
                  date: _input().date,
                  slots: const [
                    ActivityVenueSlot('a', '08:00 ~ 09:00', true),
                    ActivityVenueSlot('b', '09:00 ~ 10:00', true),
                  ],
                  initialSlot: 'a',
                  service: school.service,
                  onOpenWeb: () {},
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开原生表单'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('09:00 ~ 10:00'));
    final departments = find.byType(AdaptiveSelect);
    await tester.ensureVisible(departments);
    if (defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.macOS) {
      tester.widget<AdaptiveSelect>(departments).onChanged('99');
    } else {
      await tester.tap(departments);
      await tester.pumpAndSettle();
      await tester.tap(find.text('其他').last);
    }
    await tester.pumpAndSettle();
    final fields = find.byType(TpTextFormField);
    expect(find.text('请输入有效人数'), findsNothing);
    await tester.tap(find.text('核对申请'));
    await tester.pumpAndSettle();
    expect(find.text('请填写部门名称').hitTestable(), findsOneWidget);
    await tester.enterText(fields.at(0), '活动小组');
    await tester.ensureVisible(fields.at(1));
    await tester.enterText(fields.at(1), ' ３ ');
    tester.view.viewInsets = const FakeViewPadding(bottom: 215);
    await tester.pumpAndSettle();
    await tester.ensureVisible(fields.at(2));
    await tester.enterText(fields.at(2), '小组活动${'安排' * 1400}');
    await tester.pumpAndSettle();
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(find.text('请填写部门名称'), findsNothing);
    expect(find.text('请输入有效人数'), findsNothing);
    expect(find.text('请填写申请理由'), findsNothing);
    await tester.tap(find.text('核对申请'));
    await tester.pumpAndSettle();
    final reviewTitle = find.text('确认提交场馆申请？');
    expect(reviewTitle, findsOneWidget);
    final review = find.ancestor(of: reviewTitle, matching: find.byType(TpDialog));
    expect(find.descendant(of: review, matching: find.textContaining('小组活动')), findsOneWidget);
    final reviewScroll = find.descendant(of: review, matching: find.byType(Scrollable));
    final scrollPosition = tester.state<ScrollableState>(reviewScroll).position;
    expect(scrollPosition.maxScrollExtent, greaterThan(0));
    await tester.drag(reviewScroll, const Offset(0, -120));
    await tester.pumpAndSettle();
    expect(scrollPosition.pixels, greaterThan(0));
    expect(school.writes, isEmpty);
    await tester.tap(find.text('返回修改'));
    await tester.pumpAndSettle();
    expect(school.writes, isEmpty);
    await tester.tap(find.text('核对申请'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认提交'));
    await tester.pumpAndSettle();
    expect(receipt, (number: _number, existing: false));
    expect(school.writes, ['detail', 'verified', 'final']);
    expect(school.details?['HDRS'], '3');
  });

  testWidgets('an uncertain booking offers a read-only check in the form', (tester) async {
    final school = await _School.create();
    school.finalTimeout = true;
    ActivityVenueReceipt? receipt;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                receipt = await showActivityVenueBookingDialog(
                  context,
                  venue: _venue,
                  date: _input().date,
                  slots: const [
                    ActivityVenueSlot('a', '08:00 ~ 09:00', true),
                  ],
                  initialSlot: 'a',
                  service: school.service,
                  onOpenWeb: () {},
                );
              },
              child: const Text('打开原生表单'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开原生表单'));
    await tester.pumpAndSettle();
    final select = tester.widget<AdaptiveSelect>(find.byType(AdaptiveSelect));
    select.onChanged('99');
    await tester.pump();
    final fields = find.byType(TpTextFormField);
    await tester.enterText(fields.at(0), '活动小组');
    await tester.enterText(fields.at(1), '3');
    await tester.enterText(fields.at(2), '小组活动');
    await tester.tap(find.text('核对申请'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认提交'));
    await tester.pumpAndSettle();

    final check = find.text('查询学校记录');
    expect(check, findsOneWidget);
    expect(find.text('核对申请'), findsNothing);
    await tester.tap(check);
    await tester.pumpAndSettle();
    expect(find.textContaining('暂未显示提交结果'), findsOneWidget);
    expect(receipt, isNull);

    school.submitted = true;
    await tester.tap(check);
    await tester.pumpAndSettle();
    expect(receipt, (number: _number, existing: true));
    expect(school.writes, ['detail', 'verified', 'final']);
  });

  testWidgets('the booking calendar is Chinese even in an English app',
      variant: const TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.iOS,
        TargetPlatform.macOS,
        TargetPlatform.windows,
      }), (tester) async {
    final first = DateTime(2026, 12, 2);
    DateTime? picked;
    if (defaultTargetPlatform == TargetPlatform.macOS) {
      tester.view.physicalSize = const Size(560, 360);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
    }
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                picked = await showAdaptiveDatePicker(
                  context: context,
                  title: '查询日期',
                  locale: const Locale('zh', 'CN'),
                  initialDate: first,
                  firstDate: first,
                  lastDate: DateTime(2026, 12, 31),
                );
              },
              child: const Text('打开日期'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开日期'));
    await tester.pumpAndSettle();
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      final pickerContext = tester.element(find.byType(CupertinoDatePicker));
      expect(Localizations.localeOf(pickerContext), const Locale('zh', 'CN'));
      tester.widget<IosSheetHeader>(find.byType(IosSheetHeader)).onConfirm!();
    } else {
      expect(find.text('2026年12月'), findsOneWidget);
      expect(find.text('取消'), findsOneWidget);
      expect(find.text('确定'), findsOneWidget);
      await tester.tap(find.text('确定'));
    }
    await tester.pumpAndSettle();
    expect(picked, first);
  });

  test('overlapping submitted slots and cancelled or rejected bookings do not lock out retries',
      () async {
    final school = await _School.create();
    school.multiNumber = true;
    final first = await school.service.submit(_venue, _input(['a', 'b']));
    expect(first, (number: _number, existing: false));

    // Different overlapping slots {b, c} must not falsely resolve via {a, b}.
    final second = await school.newService().submit(
          _venue,
          ActivityVenueBookingInput(
            date: DateTime.utc(2027, 1, 1, 23, 59),
            slots: const ['b', 'c'],
            department: '99',
            otherDepartment: '活动小组',
            people: 3,
            reason: '小组活动',
          ),
        );
    expect(second, (number: 'application-2', existing: false));

    // When a confirmed record disappears on school side, checkApplication queries
    // Egate instead of short-circuiting, clears local cache, and unblocks retry.
    school.submitted = false;
    final reopened = school.newService();
    expect(
      await reopened.checkApplication(_number),
      ActivityVenueApplicationStatus.notFound,
    );
    final retried = await reopened.submit(_venue, _input(['a', 'b']));
    expect(retried, (number: 'application-3', existing: false));

    // Withdrawn/rejected rows in wdyyjl must also allow rebooking same slots.
    school.submitted = true;
    school.submittedStatus = '已撤销';
    final afterWithdraw = await school.newService().submit(_venue, _input(['a', 'b']));
    expect(afterWithdraw, (number: 'application-4', existing: false));
  });

  test('editing fields after rejection or failed detail save replaces the unsubmitted draft',
      () async {
    final rejectedSchool = await _School.create();
    rejectedSchool.multiNumber = true;
    rejectedSchool.finalReject = true;
    await expectLater(
      rejectedSchool.service.submit(_venue, _input()),
      fails(CampusErrorKind.rejected),
    );
    rejectedSchool.finalReject = false;
    final edited = ActivityVenueBookingInput(
      date: DateTime(2026, 12, 4),
      slots: const ['a', 'b'],
      department: '99',
      otherDepartment: '活动小组',
      people: 5,
      reason: '修改人数后的申请',
    );
    expect(
      await rejectedSchool.newService().submit(_venue, edited),
      (number: 'application-2', existing: false),
    );

    final failedSaveSchool = await _School.create();
    failedSaveSchool.multiNumber = true;
    failedSaveSchool.detailSaveCode = '1';
    await expectLater(
      failedSaveSchool.service.submit(_venue, _input()),
      fails(CampusErrorKind.rejected),
    );
    expect(failedSaveSchool.service.recentApplications(), isEmpty);
    failedSaveSchool.detailSaveCode = null;
    expect(
      await failedSaveSchool.newService().submit(_venue, _input()),
      (number: 'application-2', existing: false),
    );
  });

  test('departments renew on login HTML, _wasSubmitted handles malformed rows, and logout wipes attempts',
      () async {
    final school = await _School.create();
    school.departmentsLoginHtmlOnce = true;
    school.wdyyjlMalformedRow = true;
    school.finalTimeout = true;
    await expectLater(school.service.submit(_venue, _input()), fails(CampusErrorKind.rejected));
    expect(school.fixture.renewals, greaterThanOrEqualTo(1));

    school.submitted = true;
    expect(
      await school.newService().checkApplication(_number),
      ActivityVenueApplicationStatus.submitted,
    );

    final storage = StorageService(school.preferences);
    await storage.clearActivityVenueAttempts();
    expect(
      school.preferences.getKeys().where((k) => k.contains('activity_venue_attempts')),
      isEmpty,
    );
  });

  testWidgets('booking dialog auto-pops on account change', (tester) async {
    final school = await _School.create();
    final accountChanges = ChangeNotifier();
    addTearDown(accountChanges.dispose);

    var openedWeb = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showActivityVenueBookingDialog(
                context,
                venue: _venue,
                date: _input().date,
                slots: const [ActivityVenueSlot('a', '08:00 ~ 09:00', true)],
                initialSlot: 'a',
                service: school.service,
                accountChanges: accountChanges,
                onOpenWeb: () => openedWeb = true,
              ),
              child: const Text('打开表单'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开表单'));
    await tester.pumpAndSettle();
    expect(find.text('预约${_venue.name}'), findsOneWidget);
    school.fixture.identity = (user: 'other-user', ids: 'other-ids');
    accountChanges.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('预约${_venue.name}'), findsNothing);
    expect(openedWeb, isFalse);
  });

  testWidgets('check dialog ignores stale results and disables Egate on account change',
      (tester) async {
    final school = await _School.create();
    final checkGate = Completer<void>();
    await tester.runAsync(() async {
      school.finalTimeout = true;
      await expectLater(school.service.submit(_venue, _input()), fails(CampusErrorKind.rejected));
    });
    final accountChanges = ChangeNotifier();
    addTearDown(accountChanges.dispose);

    school.submitted = true;
    school.wdyyjlGate = checkGate;
    final staleService = school.newService();
    var submittedCallbacks = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showActivityVenueApplicationsDialog(
                context,
                staleService,
                accountChanges,
                onSubmitted: (_) => submittedCallbacks++,
              ),
              child: const Text('打开核对'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开核对'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('查询学校记录'));
    await tester.pump();
    school.fixture.identity = (user: 'switched', ids: 'switched');
    accountChanges.notifyListeners();
    checkGate.complete();
    await tester.pumpAndSettle();
    expect(submittedCallbacks, 0);
    final openEgate = tester
        .widget<TpDialog>(find.byType(TpDialog))
        .actions
        .singleWhere((action) => action.label == '打开 Egate');
    expect(openEgate.enabled, isFalse);
  });
}

class _School {
  _School(this.preferences);

  final SharedPreferences preferences;
  late final fixture = CampusFixture('https://egate.shanghaitech.edu.cn', _reply);
  late final service = newService();
  final writes = <String>[];
  Map<String, dynamic>? details, lastDetail, header;
  int bootstraps = 0;
  int issuedNumbers = 0;
  int bookingDelay = 1;
  DateTime now = DateTime.utc(2026, 12, 1);
  int? failBootstrapNumber;
  String? extraDepartmentName;
  String? detailSaveCode;
  String submittedStatus = '已通过';
  bool available = true,
      detailTimeout = false,
      finalTimeout = false,
      finalAuthExpired = false,
      historyUnavailable = false,
      submitted = false,
      extraFields = false,
      conflictingFinal = false,
      finalReject = false,
      multiNumber = false,
      departmentsLoginHtmlOnce = false,
      wdyyjlMalformedRow = false;
  Completer<void>? saveStarted, resumeSave, wdyyjlGate;

  static Future<_School> create() async {
    SharedPreferences.setMockInitialValues({});
    return _School(await SharedPreferences.getInstance());
  }

  ActivityVenueService newVenueService() => ActivityVenueService(
        EmapClient(fixture.session),
        now: () => now,
      );

  ActivityVenueBookingService newService() =>
      ActivityVenueBookingService(newVenueService(), StorageService(preferences));

  Future<ResponseBody> _reply(RequestOptions request) async {
    final action = request.uri.pathSegments.last.split('.').first;
    final form = request.data as Map<String, String>?;
    switch (action) {
      case 'hdcgapp_shanghaitech-4908513335153842':
        if (++bootstraps == failBootstrapNumber) return respond('backend timeout', status: 502);
        return respond({});
      case 'getCurSjjs':
        expect(form, {'requestParamStr': '{}'});
        return respond({
          'returnCode': '#E000000000000',
          'data': {'ISSTU': true},
        });
      case 'T_XG_HDCGB-DATAMODEL-QUERY':
        return _query([
          {'FBWID': _venue.id, 'CGMC': _venue.name, 'CGSX': 'facility-type'},
        ]);
      case 'cxhdcgsx-MINE-QUERY':
        return _query([
          {'SFTXHDLX': extraFields ? '1' : '0'},
        ]);
      case 'cxsfyzdlsshjd-MINE-QUERY':
        return _query([
          {'ZS': '0'},
        ]);
      case 'cxxssjhhgrxx-MINE-QUERY':
        return _query([
          {'XH': 'fixture-student', 'XM': 'fixture-name', 'DWDM': 'school', 'SJH': '10000000000'},
        ]);
      case 'SQBM':
        expect(request.method, 'GET');
        expect(request.headers['Referer'], contains('/hdcgapp_shanghaitech/'));
        if (departmentsLoginHtmlOnce) {
          departmentsLoginHtmlOnce = false;
          return respond('<html><body>统一身份认证</body></html>');
        }
        return _model('code', [
          {'id': '99', 'name': '其他'},
          if (extraDepartmentName case final name?) {'id': '99', 'name': name},
        ]);
      case 'T_XG_HDCG_SZ-DATAMODEL-QUERY':
        return _query([
          {'YYYS': bookingDelay, 'KYYSC': 30},
        ]);
      case 'arqcxcgkfsdydd-MINE-QUERY':
        return _query([
          {'SDDM': 'a', 'SDDM_DISPLAY': '08:00 ~ 09:00', 'SFKYY': available ? '1' : '0'},
          {'SDDM': 'b', 'SDDM_DISPLAY': '09:00 ~ 10:00', 'SFKYY': '1'},
          {'SDDM': 'c', 'SDDM_DISPLAY': '10:00 ~ 11:00', 'SFKYY': '1'},
        ]);
      case 'zdscwid-MINE-QUERY':
        final wid = multiNumber
            ? 'application-${++issuedNumbers}'
            : _number;
        return _query([
          {'WID': wid},
        ]);
      case _saveDetail:
        writes.add('detail');
        lastDetail = (jsonDecode(form![_saveDetail]!) as Map).cast<String, dynamic>();
        if (!multiNumber) expect(lastDetail?['SQBH'], _number);
        saveStarted?.complete();
        await resumeSave?.future;
        if (detailTimeout) return respond('backend timeout', status: 502);
        if (detailSaveCode case final code?) {
          return respond({'code': code});
        }
        details = lastDetail;
        return respond({'code': '0'});
      case 'yysdmx':
        final target = form?['SQBH'];
        if (!multiNumber) expect(target, _number);
        final matched = details != null && details!['SQBH'] == target;
        if (matched) writes.add('verified');
        return _model(action, [if (matched) details!]);
      case 'saveStudentApplyInfo':
        writes.add('final');
        header = (jsonDecode(form!['requestParamStr']!) as Map).cast<String, dynamic>();
        if (!multiNumber) expect(header?['SQBH'], _number);
        if (finalTimeout) return respond('backend timeout', status: 502);
        if (finalAuthExpired) return respond({}, status: 401);
        if (conflictingFinal) return respond({'code': '1', 'returnCode': '#E000000000000'});
        if (finalReject) return respond({'returnCode': '#E000000000001', 'description': '学校拒绝'});
        submitted = true;
        return respond({'returnCode': '#E000000000000'});
      case 'wdyyjl':
        final number = form?['SQBH'];
        if (!multiNumber) expect(number, _number);
        await wdyyjlGate?.future;
        if (historyUnavailable) return respond('backend timeout', status: 502);
        return _model(action, [
          if (wdyyjlMalformedRow) null,
          if (submitted && number != null) {'SQBH': number, 'SHZT_DISPLAY': submittedStatus},
        ]);
      default:
        throw StateError('Unexpected school action $action');
    }
  }
}

ResponseBody _query(List<Map<String, dynamic>> rows) =>
    respond({'resultCode': '00000', 'data': rows});

ResponseBody _model(String model, List<Object?> rows) => respond({
      'code': '0',
      'datas': {
        model: {'rows': rows, 'totalSize': rows.length},
      },
    });
