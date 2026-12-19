import 'dart:math';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A habit mark updates the covered days of its own week (or month) only.
/// After any series of marks the result must equal the full count over all
/// days (coveredDaysOf / coveredMonthDaysOf).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime(2026, 12, 3, 12);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    RecordStore.useInMemorySqliteForTest(true);
    LogicalDateHelper.clock = () => now;
  });
  tearDown(() {
    RecordStore.useInMemorySqliteForTest(false);
    LogicalDateHelper.clock = DateTime.now;
  });

  for (final (type, per) in [('Weekly', 3), ('Weekly', 1), ('Monthly', 4)]) {
    test('$type $per: 300 random marks match the full count', () async {
      final store = HabitsStorageService();
      await store.init();
      await store.clearAllHabitsData();
      final today = LogicalDateHelper.currentLogicalDate();
      await store.saveAllHabits([
        StoredHabit(
          id: 'w',
          title: 'W',
          category: '',
          colorHex: '#4f6bff',
          iconCodePoint: 1,
          repeatType: type,
          frequency: per,
          createdAt: LogicalDateHelper.addDays(today, -400),
        ),
      ]);
      final rnd = Random(7);
      // Some history first, so the cache holds many weeks and months.
      await store.saveAllLogs([
        for (var d = 0; d < 400; d++)
          if (rnd.nextInt(10) < 5)
            HabitLogRecord(
              id: 'w_$d',
              habitId: 'w',
              logicalDate: LogicalDateHelper.formatKey(
                  LogicalDateHelper.addDays(today, -d)),
            ),
      ]);
      // The cache is built before the marks.
      expect(store.coveredDateKeysView('w'), isNotNull);

      for (var i = 0; i < 300; i++) {
        final back = rnd.nextInt(120);
        await store.toggleHabitCompletion('w',
            timestamp: LogicalDateHelper.getDayStartTime(
                    LogicalDateHelper.addDays(today, -back))
                .add(const Duration(hours: 1)));
        if (i % 25 == 0 || i == 299) {
          final done = store.getCompletedDateKeys('w');
          final full = type == 'Weekly'
              ? HabitsStorageService.coveredDaysOf(done, per)
              : HabitsStorageService.coveredMonthDaysOf(done, per);
          expect(store.coveredDateKeysView('w').toSet(), full,
              reason: 'after mark $i');
        }
      }
    });
  }

  test('covered days: broken keys are skipped, real ones counted', () {
    // Week of Mon 2026-11-30: 3 of 3 done by Wed, Thu..Sun are covered.
    final done = {
      '2026-11-30', '2026-12-01', '2026-12-02',
      '2026-02-30', // no such day
      '2026-13-01', 'abc', '', '2026-1-05', '1999-12-31',
    };
    expect(HabitsStorageService.coveredDaysOf(done, 3),
        {'2026-12-03', '2026-12-04', '2026-12-05', '2026-12-06'});
    // Month: 2 of 2 done by 2 Feb 2028 (leap year): 3..29 Feb covered.
    final feb = HabitsStorageService.coveredMonthDaysOf(
        {'2028-02-01', '2028-02-02', '2028-02-30'}, 2);
    expect(feb.length, 27);
    expect(feb, contains('2028-02-29'));
    expect(feb, isNot(contains('2028-03-01')));
  });
}
