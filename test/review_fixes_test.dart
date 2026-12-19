import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/backup_service.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

HabitLogRecord _day(String habitId, String day) => HabitLogRecord(
      id: 'l_$day',
      habitId: habitId,
      logicalDate: day,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  test('streak skips days the habit is not planned for', () async {
    SharedPreferences.setMockInitialValues({});
    // Wednesday 2026-11-25; the habit is planned Mon / Wed / Fri.
    LogicalDateHelper.clock = () => DateTime(2026, 11, 25, 12);
    final s = HabitsStorageService();
    await s.init();
    await s.clearAllHabitsData();
    await s.saveAllHabits([
      StoredHabit(
        id: 'h_mwf',
        title: 'Gym',
        category: '',
        colorHex: '#4f6bff',
        iconCodePoint: 1,
        activeDays: const [1, 3, 5],
        createdAt: DateTime(2026, 11, 1),
      ),
    ]);
    // Fri 20, Mon 23 done; Sat, Sun, Tue are not planned; today not yet.
    await s.saveAllLogs([_day('h_mwf', '2026-11-20'), _day('h_mwf', '2026-11-23')]);
    expect(s.calculateCurrentStreak('h_mwf'), 2);
  });

  test('a backup with nothing to restore keeps the current data', () async {
    SharedPreferences.setMockInitialValues({'app_user_habits_v3': '[1]'});
    final p = await SharedPreferences.getInstance();
    final n = await BackupService.restore(p, {
      'app_user_habits_v3': {'t': 'x', 'v': 1},
    });
    expect(n, 0);
    expect(p.getString('app_user_habits_v3'), '[1]');
  });

  test('pair end times include the 7th pair and unknown starts', () {
    expect(KpiScheduleService.pairEndTime('19:50:00'), '21:25:00');
    expect(KpiScheduleService.pairEndTime('08:30:00'), '10:05:00');
    expect(KpiScheduleService.pairEndTime('09:00:00'), '10:35:00');
  });
}
