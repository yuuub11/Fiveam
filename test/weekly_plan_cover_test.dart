import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

HabitLogRecord _log(String habitId, String day) => HabitLogRecord(
      id: '${habitId}_$day',
      habitId: habitId,
      logicalDate: day,
    );

StoredHabit _habit(String id, {int frequency = 3, String repeatType = 'Weekly'}) =>
    StoredHabit(
      id: id,
      title: 'Run',
      category: '',
      colorHex: '#4f6bff',
      iconCodePoint: 1,
      repeatType: repeatType,
      frequency: frequency,
      createdAt: DateTime(2026, 11, 1),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  group('coveredDaysOf', () {
    // Week Mon 2026-11-23 .. Sun 2026-11-29.
    test('covers only the unticked days after the plan is met', () {
      final done = {'2026-11-23', '2026-11-25', '2026-11-26'};
      expect(HabitsStorageService.coveredDaysOf(done, 3),
          {'2026-11-27', '2026-11-28', '2026-11-29'});
    });

    test('days before the plan was met stay misses', () {
      // Tue 24 is between ticks: not covered.
      final done = {'2026-11-23', '2026-11-25', '2026-11-26'};
      expect(HabitsStorageService.coveredDaysOf(done, 3),
          isNot(contains('2026-11-24')));
    });

    test('a week below the plan covers nothing', () {
      expect(
          HabitsStorageService.coveredDaysOf({'2026-11-23', '2026-11-24'}, 3),
          isEmpty);
    });

    test('a 7-per-week plan covers nothing', () {
      final done = {for (var d = 23; d <= 28; d++) '2026-11-$d'};
      expect(HabitsStorageService.coveredDaysOf(done, 7), isEmpty);
    });

    test('works for every past week, not only this one', () {
      final done = {'2026-11-02', '2026-11-03', '2026-11-23', '2026-11-24'};
      final c = HabitsStorageService.coveredDaysOf(done, 2);
      expect(c, contains('2026-11-04'));
      expect(c, contains('2026-11-08'));
      expect(c, contains('2026-11-25'));
      expect(c, hasLength(10));
    });

    test('ignores broken keys', () {
      expect(HabitsStorageService.coveredDaysOf({'x', '0001-01-01'}, 1),
          isEmpty);
    });
  });

  group('streak with a weekly plan', () {
    Future<HabitsStorageService> setUpStore(
        DateTime now, StoredHabit h, List<String> days) async {
      SharedPreferences.setMockInitialValues({});
      LogicalDateHelper.clock = () => now;
      final s = HabitsStorageService();
      await s.init();
      await s.clearAllHabitsData();
      await s.saveAllHabits([h]);
      await s.saveAllLogs([for (final d in days) _log(h.id, d)]);
      return s;
    }

    test('covered days neither break nor add to the streak', () async {
      // Friday 2026-11-27; Mon..Wed ticked with a plan of 3.
      final s = await setUpStore(DateTime(2026, 11, 27, 12), _habit('h_w'),
          ['2026-11-23', '2026-11-24', '2026-11-25']);
      expect(s.calculateCurrentStreak('h_w'), 3);
      expect(s.calculateBestStreak('h_w'), 3);
    });

    test('a real tick on a covered day adds to the streak', () async {
      final s = await setUpStore(DateTime(2026, 11, 27, 12), _habit('h_w'),
          ['2026-11-23', '2026-11-24', '2026-11-25', '2026-11-27']);
      expect(s.calculateCurrentStreak('h_w'), 4);
      expect(s.getCoveredDateKeys('h_w'), isNot(contains('2026-11-27')));
      expect(s.getCoveredDateKeys('h_w'), contains('2026-11-26'));
    });

    test('a day missed before the plan is met still breaks it', () async {
      // Mon, Wed, Thu ticked: Tue is a miss.
      final s = await setUpStore(DateTime(2026, 11, 27, 12), _habit('h_w'),
          ['2026-11-23', '2026-11-25', '2026-11-26']);
      expect(s.calculateCurrentStreak('h_w'), 2);
    });

    test('a 7-per-week habit keeps the old rule', () async {
      final s = await setUpStore(DateTime(2026, 11, 27, 12),
          _habit('h_d', frequency: 7),
          ['2026-11-23', '2026-11-24', '2026-11-25']);
      expect(s.getCoveredDateKeys('h_d'), isEmpty);
      expect(s.calculateCurrentStreak('h_d'), 0);
    });

    test('a monthly plan met covers the rest of that month', () async {
      // Audit 2026-12-04: "2 times a month" done on the 23rd and 24th is
      // met; the other days of November are not misses.
      final s = await setUpStore(DateTime(2026, 11, 27, 12),
          _habit('h_m', frequency: 2, repeatType: 'Monthly'),
          ['2026-11-23', '2026-11-24']);
      final covered = s.getCoveredDateKeys('h_m');
      expect(covered, contains('2026-11-25'));
      expect(covered, contains('2026-11-30'));
      expect(covered, isNot(contains('2026-11-22')));
      expect(covered, isNot(contains('2026-12-01')));
    });

    test('a monthly plan not met covers nothing', () async {
      final s = await setUpStore(DateTime(2026, 11, 27, 12),
          _habit('h_m', frequency: 4, repeatType: 'Monthly'),
          ['2026-11-23', '2026-11-24']);
      expect(s.getCoveredDateKeys('h_m'), isEmpty);
    });
  });
}
