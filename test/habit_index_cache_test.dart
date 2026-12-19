import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/core/utils/year_bits.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/sync_service.dart';

/// Audit 2, run 2: a mark writes one row and updates the day index and the
/// streak cache of one habit. These checks compare the kept values with a
/// fresh read from storage after every change (the oracle).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SyncService().resetTombstonesForTest();
    RecordStore.useInMemorySqliteForTest(true);
    LogicalDateHelper.clock = () => DateTime(2026, 12, 6, 12);
  });
  tearDown(() {
    RecordStore.useInMemorySqliteForTest(false);
    LogicalDateHelper.clock = DateTime.now;
  });

  StoredHabit habit(String id, {String type = 'Daily', int per = 7}) =>
      StoredHabit(
        id: id,
        title: 'Habit $id',
        category: 'Health',
        colorHex: '#00E676',
        iconCodePoint: 1,
        repeatType: type,
        frequency: per,
        createdAt: DateTime(2026, 6, 1),
      );

  Map<String, Object> snapshot(HabitsStorageService s, List<String> ids) => {
        for (final id in ids)
          id: [
            (s.getCompletedDateKeys(id).toList()..sort()).join(','),
            s.calculateCurrentStreak(id),
            s.calculateBestStreak(id),
            (s.getCoveredDateKeys(id).toList()..sort()).join(','),
            s.isCompletedToday(id),
            s.calculateCompletedWeekDays(id).join(','),
          ],
      };

  test('kept index and streaks equal a fresh read after random marks',
      () async {
    final s = HabitsStorageService();
    await s.reloadFromStorage();
    final ids = ['d', 'w3', 'm4'];
    await s.saveAllHabits([
      habit('d'),
      habit('w3', type: 'Weekly', per: 3),
      habit('m4', type: 'Monthly', per: 4),
    ]);
    final rnd = Random(7);
    for (var step = 0; step < 120; step++) {
      final id = ids[rnd.nextInt(ids.length)];
      final back = rnd.nextInt(70);
      await s.toggleHabitCompletion(
        id,
        timestamp: LogicalDateHelper.getDayStartTime(
          LogicalDateHelper.addDays(
            LogicalDateHelper.currentLogicalDate(),
            -back,
          ),
        ),
      );
      if (step % 10 != 9) continue;
      final kept = snapshot(s, ids);
      await s.reloadFromStorage();
      expect(snapshot(s, ids), kept, reason: 'step $step');
    }
  });

  test('a mark writes its year row only, and an unmark removes it', () async {
    final s = HabitsStorageService();
    await s.reloadFromStorage();
    await s.saveAllHabits([habit('h')]);
    await s.toggleHabitCompletion('h');
    var rows = jsonDecode(await RecordStore.readJson(RecordStore.habitYears) ??
        '[]') as List;
    final bits = YearBits.fromDays(2026, ['2026-12-06']);
    expect(rows, [
      {'id': 'h_y2026', 'habit_id': 'h', 'year': 2026, 'bits': YearBits.encode(bits)},
    ]);
    // The habit row carries no streak or "done today" (made in memory).
    final habits = jsonDecode(await RecordStore.readJson(RecordStore.habits) ??
        '[]') as List;
    expect((habits.single as Map).containsKey('streakDays'), isFalse);
    expect(s.activeHabits.single.streakDays, 1);

    await s.toggleHabitCompletion('h');
    rows = jsonDecode(await RecordStore.readJson(RecordStore.habitYears) ??
        '[]') as List;
    expect(rows, isEmpty);
    expect(s.activeHabits.single.streakDays, 0);
  });

  test('old one-row-per-day marks move into year rows once', () async {
    SharedPreferences.setMockInitialValues({});
    RecordStore.useInMemorySqliteForTest(true);
    await RecordStore.writeList(RecordStore.habitLogs, [
      {'id': 'x1', 'habit_id': 'h', 'logical_date': '2025-12-31', 'completed_count': 1},
      {'id': 'h_2026-01-01', 'habit_id': 'h', 'logical_date': '2026-01-01'},
      {'id': 'z', 'habit_id': 'h', 'logical_date': '2026-01-02', 'completed_count': 0},
    ]);
    final s = HabitsStorageService();
    await s.reloadFromStorage();
    expect(s.getCompletedDateKeys('h'), {'2025-12-31', '2026-01-01'});
    expect(await RecordStore.readJson(RecordStore.habitLogs), isNull);
    final rows = jsonDecode(await RecordStore.readJson(RecordStore.habitYears) ??
        '[]') as List;
    expect(rows.map((r) => (r as Map)['id']).toSet(), {'h_y2025', 'h_y2026'});
    // A second start reads the year rows only.
    await s.reloadFromStorage();
    expect(s.getCompletedDateKeys('h'), {'2025-12-31', '2026-01-01'});
  });

  test('YearBits: 31 Dec of a leap year, empty bytes, the Postgres order', () {
    final bits = YearBits.fromDays(2024, ['2024-01-01', '2024-02-29', '2024-12-31']);
    expect(YearBits.days(2024, bits), ['2024-01-01', '2024-02-29', '2024-12-31']);
    // Day index 9 (10 January) is byte 1, bit 1 counted from the lowest.
    final b = YearBits.fromDays(2026, ['2026-01-10']);
    expect(b[1], 2);
    expect(YearBits.decode(YearBits.encode(b)), b);
    expect(YearBits.decode('broken'), isNull);
    expect(YearBits.encode(YearBits.empty()).length, 64);
  });

  test('YearBits: every day of 2023, 2024, 2100 matches DateTime', () {
    for (final year in [2023, 2024, 2100]) {
      final keys = <String>[];
      for (var d = DateTime.utc(year); d.year == year;
          d = d.add(const Duration(days: 1))) {
        final key = LogicalDateHelper.formatKey(d);
        keys.add(key);
        expect(YearBits.indexOfKey(key, year), YearBits.indexOf(d));
      }
      expect(YearBits.days(year, YearBits.fromDays(year, keys)), keys);
    }
    expect(YearBits.indexOfKey('2023-02-29', 2023), isNull);
    expect(YearBits.indexOfKey('2024-13-01', 2024), isNull);
    expect(YearBits.indexOfKey('2024-1-01', 2024), isNull);
    expect(YearBits.indexOfKey('2025-01-01', 2024), isNull);
  });

  test('days older than a year are kept on load and from the cloud',
      () async {
    final s = HabitsStorageService();
    await s.reloadFromStorage();
    await s.saveAllHabits([habit('old')]);
    final days = [
      for (var i = 0; i < 600; i++)
        LogicalDateHelper.formatKey(
          LogicalDateHelper.addDays(DateTime(2026, 12, 6), -i * 2),
        ),
    ];
    await s.applyRemoteLogs([
      for (final d in days)
        HabitLogRecord(
          id: HabitLogRecord.idFor('old', d),
          habitId: 'old',
          logicalDate: d,
        ),
    ]);
    await s.reloadFromStorage();
    expect(s.getCompletedDateKeys('old').length, days.length);
    expect(s.getCompletedDateKeys('old'), contains(days.last));
  });

  test('RecordStore.writeRows keeps places and removes rows', () async {
    await RecordStore.writeList(RecordStore.habitLogs, [
      {'id': 'a'},
      {'id': 'b'},
    ]);
    await RecordStore.writeRows(
      RecordStore.habitLogs,
      upserts: [
        {'id': 'a', 'x': 1},
        {'id': 'c'},
      ],
      deleteIds: ['b'],
      all: () => throw StateError('SQLite writes rows'),
    );
    expect(
      jsonDecode(await RecordStore.readJson(RecordStore.habitLogs) ?? ''),
      [
        {'id': 'a', 'x': 1},
        {'id': 'c'},
      ],
    );
  });
}
