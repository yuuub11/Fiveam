import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/month_stats.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

HabitLogRecord _log(String habitId, String day) => HabitLogRecord(
      id: '${habitId}_$day',
      habitId: habitId,
      logicalDate: day,
    );

StoredHabit _habit(String id,
        {int frequency = 7,
        String repeatType = 'Daily',
        bool archived = false,
        DateTime? updatedAt}) =>
    StoredHabit(
      id: id,
      title: 'H',
      category: '',
      colorHex: '#4f6bff',
      iconCodePoint: 1,
      repeatType: repeatType,
      frequency: frequency,
      isArchived: archived,
      updatedAt: updatedAt,
      createdAt: DateTime(2026, 11, 1),
    );

Future<HabitsStorageService> _store(
    DateTime now, List<StoredHabit> habits, List<HabitLogRecord> logs) async {
  SharedPreferences.setMockInitialValues({});
  LogicalDateHelper.clock = () => now;
  final s = HabitsStorageService();
  await s.init();
  await s.clearAllHabitsData();
  await s.saveAllHabits(habits);
  await s.saveAllLogs(logs);
  return s;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  test('"4 times a month" done on the 1st..4th is 100 % on the 10th', () async {
    await _store(DateTime(2026, 12, 10, 12),
        [_habit('m', frequency: 4, repeatType: 'Monthly')], [
      for (final d in ['01', '02', '03', '04']) _log('m', '2026-12-$d'),
    ]);
    final st = MonthStats.compute(DateTime(2026, 12, 10), withPlan: false);
    expect(st.habitDone, 4);
    expect(st.habitPossible, 4);
  });

  test('weekly-plan covered days are not misses in the month stats', () async {
    await _store(DateTime(2026, 12, 6, 12),
        [_habit('w', frequency: 3, repeatType: 'Weekly')], [
      for (final d in ['01', '02']) _log('w', '2026-12-$d'),
      _log('w', '2026-11-30'),
    ]);
    final st = MonthStats.compute(DateTime(2026, 12, 6), withPlan: false);
    expect(st.habitDone, 3);
    expect(st.habitPossible, 3);
  });

  test('an archived habit stays in past months', () async {
    await _store(DateTime(2026, 12, 10, 12), [
      _habit('a', archived: true, updatedAt: DateTime(2026, 12, 1, 12)),
    ], [
      _log('a', '2026-11-10'),
    ]);
    final nov = MonthStats.compute(DateTime(2026, 11, 1), withPlan: false);
    expect(nov.habitDone, 1);
    expect(nov.habitPossible, 30, reason: 'all November days still count');
  });
}
