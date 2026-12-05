import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/models/course_table.dart';
import 'package:techpie/services/auth_service.dart';
import 'package:techpie/services/debug_logger.dart';
import 'package:techpie/services/http_client.dart';
import 'package:techpie/services/schedule_service.dart';
import 'package:techpie/services/storage_service.dart';
import 'package:techpie/services/third_party_auth_service.dart';
import 'package:techpie/services/uni_auth_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a superseded semester cannot publish a different table or overwrite the selection',
      () async {
    SharedPreferences.setMockInitialValues({});
    final storage = _PausedSelectionStorage(await SharedPreferences.getInstance());
    await storage.setSelectedSemester('previous');
    for (final semester in ['previous', 'spring', 'fall']) {
      await storage.saveCourseTable(
        semester,
        CourseTable(
          periods: const [],
          courses: [
            EamsCourse(name: semester, classroom: '', teachers: '', weeks: '01', times: const {}),
          ],
        ),
      );
    }
    final client = LoggingHttpClient(
      DebugLogger(),
      inner:
          MockClient((request) async => http.Response('Unexpected request: ${request.url}', 500)),
    );
    final auth = AuthService(storage, client, UniAuthService());
    final accounts = ThirdPartyAuthService(storage, client);
    addTearDown(accounts.dispose);
    final schedule = ScheduleService(storage, client, auth, accounts);
    addTearDown(schedule.dispose);
    await schedule.loadCachedData();

    final publications = <(String?, String?)>[];
    schedule.addListener(() {
      publications.add((schedule.selectedSemesterId, schedule.courseTable?.courses.single.name));
    });

    final earlier = schedule.selectSemester('spring');
    await storage.springWriteStarted.future;
    final latest = schedule.selectSemester('fall');
    await Future<void>.delayed(Duration.zero);
    storage.finishSpringWrite.complete();
    await Future.wait([earlier, latest]);

    expect(schedule.selectedSemesterId, 'fall');
    expect(schedule.courseTable?.courses.single.name, 'fall');
    expect(storage.selectedSemester, 'fall');
    expect(publications, [('fall', 'fall')]);
  });
}

class _PausedSelectionStorage extends StorageService {
  _PausedSelectionStorage(super.prefs);

  final springWriteStarted = Completer<void>();
  final finishSpringWrite = Completer<void>();

  @override
  Future<void> setSelectedSemester(String id) async {
    if (id == 'spring') {
      springWriteStarted.complete();
      await finishSpringWrite.future;
    }
    await super.setSelectedSemester(id);
  }
}
