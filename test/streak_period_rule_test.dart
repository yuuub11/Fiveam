import 'dart:math';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final s = HabitsStorageService();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    RecordStore.useInMemorySqliteForTest(true);
  });
  tearDown(() {
    RecordStore.useInMemorySqliteForTest(false);
    LogicalDateHelper.clock = DateTime.now;
  });

  Future<void> store(
    String type,
    int goal,
    List<String> days, {
    required DateTime today,
    List<String> pauses = const [],
    String? archivedOn,
  }) async {
    LogicalDateHelper.clock = () => today;
    await s.init();
    await s.clearAllHabitsData();
    await s.saveAllHabits([
      StoredHabit(
        id: 'h',
        title: 'Run',
        category: '',
        colorHex: '#4f6bff',
        iconCodePoint: 1,
        repeatType: type,
        frequency: goal,
        createdAt: DateTime(2025, 1, 1, 12),
        pauses: pauses,
        isArchived: archivedOn != null,
        archivedOn: archivedOn,
      ),
    ]);
    await s.saveAllLogs([
      for (final d in days)
        HabitLogRecord(id: 'h_$d', habitId: 'h', logicalDate: d),
    ]);
  }

  (int, int) streaks() =>
      (s.calculateCurrentStreak('h'), s.calculateBestStreak('h'));

  test('Tue, Wed, Fri with a goal of 3 is a streak of 3', () async {
    const days = ['2026-12-15', '2026-12-16', '2026-12-18'];
    for (final today in [DateTime(2026, 12, 19, 12), DateTime(2026, 12, 21, 12)]) {
      await store('Weekly', 3, days, today: today);
      expect(streaks(), (3, 3), reason: '$today');
    }
    expect(s.getCoveredDateKeys('h'),
        {'2026-12-14', '2026-12-17', '2026-12-19', '2026-12-20'});
  });

  test('the running week does not break the streak', () async {
    await store('Weekly', 3, [
      '2026-12-15', '2026-12-16', '2026-12-18',
      '2026-12-22', '2026-12-25',
    ], today: DateTime(2026, 12, 27, 12));
    expect(streaks(), (5, 5));
    expect(s.getCoveredDateKeys('h'), isNot(contains('2026-12-23')));
  });

  test('a finished week below the goal breaks it, the record stays', () async {
    await store('Weekly', 3, [
      '2026-12-15', '2026-12-16', '2026-12-18',
      '2026-12-22', '2026-12-25',
    ], today: DateTime(2026, 12, 28, 12));
    expect(streaks(), (0, 5));
  });

  test('marks after the last miss of a failed week go on', () async {
    await store('Weekly', 3, ['2026-12-26', '2026-12-27', '2026-12-28'],
        today: DateTime(2026, 12, 28, 12));
    expect(streaks(), (3, 3));
  });

  test('weeks over a month and a year border', () async {
    await store('Weekly', 3, [
      '2026-12-22', '2026-12-24', '2026-12-26',
      '2026-12-29', '2026-12-31', '2027-01-03',
      '2027-01-05',
    ], today: DateTime(2027, 1, 7, 12));
    expect(streaks(), (7, 7));
  });

  test('a monthly goal: misses inside, month and year borders', () async {
    await store('Monthly', 4, [
      '2026-11-03', '2026-11-10', '2026-11-20', '2026-11-29',
      '2026-12-01', '2026-12-09', '2026-12-17', '2026-12-31',
      '2027-01-15',
    ], today: DateTime(2027, 1, 20, 12));
    expect(streaks(), (9, 9));
    expect(s.getCoveredDateKeys('h'), contains('2026-12-02'));

    await store('Monthly', 4, [
      '2026-11-03', '2026-11-10', '2026-11-20', '2026-11-29',
      '2026-12-01', '2026-12-09', '2026-12-17',
      '2027-01-15',
    ], today: DateTime(2027, 1, 20, 12));
    expect(streaks(), (1, 7));
  });

  test('archive days are not misses', () async {
    await store('Weekly', 3, ['2026-12-08', '2026-12-10', '2026-12-12',
      '2026-12-14', '2027-01-07'],
        today: DateTime(2027, 1, 8, 12), pauses: ['2026-12-16/2027-01-07']);
    expect(streaks(), (5, 5));
    await store('Weekly', 4, ['2026-12-15'],
        today: DateTime(2026, 12, 22, 12), pauses: ['2026-12-17/2026-12-18']);
    expect(streaks(), (0, 1));
  });

  test('a habit in the archive keeps its streak', () async {
    await store('Daily', 7, ['2026-12-01', '2026-12-02', '2026-12-03'],
        today: DateTime(2026, 12, 28, 12), archivedOn: '2026-12-04');
    expect(streaks(), (3, 3));
  });

  test('the best streak of a month equals the rule on all marks', () async {
    final rnd = Random(3);
    for (final (type, goal) in [('Weekly', 3), ('Monthly', 12), ('Daily', 7)]) {
      final first = DateTime(2025, 11, 5);
      await store(type, goal, [
        for (var i = 0; i < 420; i++)
          if (rnd.nextDouble() < 0.6)
            LogicalDateHelper.formatKey(LogicalDateHelper.addDays(first, i)),
      ], today: DateTime(2026, 12, 28, 12));
      for (var m = 11; m <= 24; m++) {
        final month = DateTime(2025, m);
        final last = DateTime(2025, m + 1, 0);
        final today = DateTime(2026, 12, 28);
        expect(
          s.bestStreakInMonth('h', month),
          HabitsStorageService.streaksOf(
            s.getCompletedDateKeys('h'),
            const [1, 2, 3, 4, 5, 6, 7],
            last.isBefore(today) ? last : today,
            planType: type,
            goal: goal,
            from: month,
          ).best,
          reason: '$type $month',
        );
      }
    }
  });

  test('the record is the highest streak ever shown, random years', () async {
    final rnd = Random(11);
    for (final (type, goal) in [
      ('Weekly', 1), ('Weekly', 3), ('Weekly', 6),
      ('Monthly', 4), ('Monthly', 20), ('Daily', 7),
    ]) {
      final first = DateTime(2025, 11, 5);
      final days = <String>[];
      var shown = 0;
      final chance = type == 'Monthly' ? 0.4 : 0.6;
      for (var i = 0; i < 420; i++) {
        final day = LogicalDateHelper.addDays(first, i);
        if (rnd.nextDouble() < chance) {
          days.add(LogicalDateHelper.formatKey(day));
        }
        final r = HabitsStorageService.streaksOf(
          days.toSet(),
          const [1, 2, 3, 4, 5, 6, 7],
          day,
          planType: type,
          goal: goal,
        );
        shown = max(shown, r.current);
        expect(r.best, shown, reason: '$type $goal, $day');
        expect(r.best, greaterThanOrEqualTo(r.current));
      }
    }
  });
}
