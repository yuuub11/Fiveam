import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_tracker_app/core/utils/clock_age.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/sync_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('change times in UTC', () {
    test('a task stores its change time with Z and reads it as local', () {
      final at = DateTime(2026, 11, 17, 14, 0);
      final t = TaskItem(
        id: 't',
        title: 'T',
        logicalDate: '2026-11-17',
        updatedAt: at,
      );
      final raw = t.toMap()['updated_at'] as String;
      expect(raw.endsWith('Z'), isTrue);
      final back = TaskItem.fromMap(t.toMap());
      expect(back.updatedAt.isUtc, isFalse);
      expect(back.updatedAt, at);
    });

    test('an edit made later in another zone wins over an older one', () {
      // Kyiv 14:00 = 12:00Z; New York 10:30 = 15:30Z (the newer one).
      final kyiv = DateTime.utc(2026, 11, 17, 12);
      final newYork = DateTime.utc(2026, 11, 17, 15, 30);
      final a = StoredHabit.fromMap(
        StoredHabit(
          id: 'h',
          title: 'A',
          category: 'c',
          colorHex: '#000000',
          iconCodePoint: 1,
          updatedAt: kyiv,
        ).toMap(),
      );
      final b = StoredHabit.fromMap(
        StoredHabit(
          id: 'h',
          title: 'B',
          category: 'c',
          colorHex: '#000000',
          iconCodePoint: 1,
          updatedAt: newYork,
        ).toMap(),
      );
      expect(b.updatedAt!.isAfter(a.updatedAt!), isTrue);
    });

    test('old data without an offset still reads as local time', () {
      final m = ScheduleSlotItem(
        id: 's',
        logicalDate: '2026-11-17',
        startTime: '10:00',
        endTime: '11:00',
        title: 'x',
        category: 'c',
        iconCodePoint: 1,
        colorHex: '#000000',
      ).toMap()..['updatedAt'] = '2026-11-17T14:00:00.000';
      expect(ScheduleSlotItem.fromMap(m).updatedAt, DateTime(2026, 11, 17, 14));
    });
  });

  test('a time in the future counts as old (clock set back)', () {
    final now = DateTime(2026, 11, 17, 12);
    expect(
      olderThan(
        now.add(const Duration(hours: 3)),
        const Duration(seconds: 60),
        now: now,
      ),
      isTrue,
    );
    expect(
      olderThan(
        now.subtract(const Duration(seconds: 10)),
        const Duration(seconds: 60),
        now: now,
      ),
      isFalse,
    );
    expect(
      olderThan(
        now.subtract(const Duration(minutes: 5)),
        const Duration(seconds: 60),
        now: now,
      ),
      isTrue,
    );
  });

  test('an unread cloud row is read again after an app update', () async {
    SharedPreferences.setMockInitialValues({});
    final s = SyncService();
    s.unparsedForTest.clear();
    s.cursorsForTest['task'] = '2026-11-20T00:00:00.000Z';
    s.noteUnparsedForTest('task', '2026-11-18T10:00:00.000Z');
    s.noteUnparsedForTest('task', '2026-11-19T10:00:00.000Z');
    expect(s.unparsedForTest['task'], '2026-11-18T10:00:00.000Z');
    await Future<void>.delayed(Duration.zero);
    // Same build (tests run with build "0"): nothing moves.
    await s.loadUnparsedForTest();
    expect(s.cursorsForTest['task'], '2026-11-20T00:00:00.000Z');
  });

  group('day start change', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      SyncService().resetTombstonesForTest();
      LogicalDateHelper.clock = () => DateTime(2026, 11, 17, 12);
      await TasksStorageService().init();
      // The singleton keeps the last test's items: read the empty store.
      await TasksStorageService().reloadFromStorage();
    });
    tearDown(() {
      LogicalDateHelper.clock = DateTime.now;
      LogicalDateHelper.dayStartHour = 5;
      LogicalDateHelper.dayStartMinute = 0;
    });

    ScheduleSlotItem slot(String id, String start) => ScheduleSlotItem(
      id: id,
      logicalDate: '2026-11-20',
      startTime: start,
      endTime: start,
      title: id,
      category: 'c',
      iconCodePoint: 1,
      colorHex: '#000000',
      updatedAt: DateTime(2026, 11, 17, 10),
    );

    test('05:00 -> 04:00: an item at 04:30 keeps its moment', () async {
      final store = TasksStorageService();
      await store.applyRemoteSlots([
        slot('night', '04:30'),
        slot('day', '10:00'),
        slot('early', '03:00'),
      ]);
      LogicalDateHelper.dayStartHour = 4;
      final n = await store.keepSlotMomentsForDayStart(5 * 60, 4 * 60);
      expect(n, 1);
      String dayOf(String id) =>
          store.allSlots.firstWhere((s) => s.id == id).logicalDate;
      // 04:30 of logical 20 Nov was 21 Nov 04:30; now it starts 21 Nov.
      expect(dayOf('night'), '2026-11-21');
      expect(dayOf('day'), '2026-11-20');
      expect(dayOf('early'), '2026-11-20');
    });

    test('04:00 -> 05:00 moves the other way', () async {
      final store = TasksStorageService();
      await store.applyRemoteSlots([slot('night2', '04:30')]);
      final n = await store.keepSlotMomentsForDayStart(4 * 60, 5 * 60);
      expect(n, 1);
      expect(
        store.allSlots.firstWhere((s) => s.id == 'night2').logicalDate,
        '2026-11-19',
      );
    });
  });
  test('the cloud limit message follows the server status', () {
    Map<String, dynamic> st({
      int bytes = 1000,
      int day = 0,
      bool blocked = false,
      bool full = false,
    }) => {
      'bytes': bytes,
      'limit': 1048576,
      'day_bytes': day,
      'day_limit': 204800,
      'blocked': blocked,
      'db_full': full,
    };
    expect(SyncService.quotaReason(st()), isNull);
    expect(SyncService.quotaReason(st(blocked: true)), 'blocked');
    expect(SyncService.quotaReason(st(bytes: 1048000)), 'full');
    expect(SyncService.quotaReason(st(day: 204000)), 'day');
    expect(SyncService.quotaReason(st(full: true)), 'server');
    expect(SyncService.quotaReason(null), isNull);
  });
}
