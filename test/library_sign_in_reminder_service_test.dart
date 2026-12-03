import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/services/library_reservation_service.dart';
import 'package:techpie/services/library_sign_in_reminder_service.dart';

void main() {
  LibraryReservationRecord record({
    String id = '42',
    LibrarySpaceType type = LibrarySpaceType.study,
    String start = '09:30',
    String status = 'WAIT_SIGN',
    String? signInEnd,
    List<String> dates = const [],
  }) =>
      LibraryReservationRecord(
        id: id,
        name: '测试房间',
        typeLabel: type.label,
        date: '2026-11-30',
        startTime: start,
        endTime: '23:00',
        statusLabel: status,
        status: status,
        spaceType: type,
        signInEnd: signInEnd,
        dates: dates,
      );

  test('uses the school deadline and schedules 15 minutes before it in campus time', () {
    final reminders = buildLibrarySignInNotifications(
      [record(signInEnd: '10:20')],
      DateTime.utc(2026, 11, 30, 1),
    );
    final reminder = reminders.single;
    expect(reminder['fireAt'], DateTime.utc(2026, 11, 30, 2, 5).millisecondsSinceEpoch);
    expect(reminder['expiresAt'], DateTime.utc(2026, 11, 30, 2, 20).millisecondsSinceEpoch);
    expect(reminder['body'], contains('10:20 前签到'));
    expect(reminder['body'], contains('校园一卡通'));
  });

  test('updates only future pending check-ins and deduplicates the same reservation', () {
    final reminders = buildLibrarySignInNotifications(
      [
        record(id: 'archived', status: 'DONE'),
        record(id: 'cancelled', status: 'CANCELLED'),
        record(id: 'late', start: '08:00'),
        record(id: 'queued'),
        record(id: 'queued'),
      ],
      DateTime.utc(2026, 11, 30, 1, 15),
    );
    expect(reminders.map((reminder) => reminder['id']), ['queued:2026-11-30']);
  });

  test('moves a fallback deadline crossing midnight onto the next campus day', () {
    final reminders = buildLibrarySignInNotifications(
      [record(start: '23:30', type: LibrarySpaceType.study)],
      DateTime.utc(2026, 11, 30, 14),
    );
    expect(reminders.single['fireAt'], DateTime.utc(2026, 11, 30, 16, 15).millisecondsSinceEpoch);
    expect(reminders.single['body'], contains('次日 00:30'));
  });

  test('continuous study reservations schedule each known day separately', () {
    final reminders = buildLibrarySignInNotifications(
      [
        record(
          dates: ['2026-11-30', '2026-12-01', '2026-12-02'],
          signInEnd: '10:20',
        ),
      ],
      DateTime.utc(2026, 11, 30, 1),
    );
    expect(reminders.map((item) => item['id']), [
      '42:2026-11-30',
      '42:2026-12-01',
      '42:2026-12-02',
    ]);
    expect(reminders.map((item) => item['fireAt']), [
      DateTime.utc(2026, 11, 30, 2, 5).millisecondsSinceEpoch,
      DateTime.utc(2026, 12, 1, 2, 15).millisecondsSinceEpoch,
      DateTime.utc(2026, 12, 2, 2, 15).millisecondsSinceEpoch,
    ]);
  });

  test('continuous study reservations deduplicate identical campus deadline dates', () {
    final reminders = buildLibrarySignInNotifications(
      [
        record(
          dates: ['2026-11-30', '2026-12-01'],
          signInEnd: '2026-12-01 09:00',
        ),
      ],
      DateTime.utc(2026, 11, 30, 1),
    );
    expect(reminders.map((item) => item['id']), ['42:2026-12-01']);
    expect(reminders.map((item) => item['fireAt']), [
      DateTime.utc(2026, 12, 1, 0, 45).millisecondsSinceEpoch,
    ]);
  });
}
