import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

StoredHabit _habit(String id, String title) => StoredHabit(
      id: id,
      title: title,
      category: 'Health',
      colorHex: '#4F6BFF',
      iconCodePoint: 1,
      isArchived: false,
      updatedAt: DateTime(2026, 11, 1),
    );

HabitLogRecord _day(String habitId, String day) =>
    HabitLogRecord(
      id: 'log_${habitId}_$day',
      habitId: habitId,
      logicalDate: day,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final s = HabitsStorageService();
    await s.init();
    await s.clearAllHabitsData();
  });

  test('cloud twin with the smaller id wins and takes the local days', () async {
    final s = HabitsStorageService();
    await s.saveAllHabits([_habit('h_b', 'Read')]);
    await s.saveAllLogs([_day('h_b', '2026-11-01'), _day('h_b', '2026-11-02')]);

    await s.applyRemoteHabits([_habit('h_a', ' read ')]);

    expect(s.allHabits.map((h) => h.id), ['h_a']);
    expect(s.getCompletedDateKeys('h_a'), {'2026-11-01', '2026-11-02'});
    expect(s.getCompletedDateKeys('h_b'), isEmpty);
  });

  test('local twin with the smaller id wins; cloud days are moved to it',
      () async {
    final s = HabitsStorageService();
    await s.saveAllHabits([_habit('h_a', 'Read')]);
    await s.saveAllLogs([_day('h_a', '2026-11-01')]);

    await s.applyRemoteHabits([_habit('h_b', 'Read')]);
    await s.applyRemoteLogs([_day('h_b', '2026-11-03')]);

    expect(s.allHabits.map((h) => h.id), ['h_a']);
    expect(s.getCompletedDateKeys('h_a'), {'2026-11-01', '2026-11-03'});
  });

  test('similar but different titles stay two habits', () async {
    final s = HabitsStorageService();
    await s.saveAllHabits([_habit('h_b', 'Read news')]);
    await s.applyRemoteHabits([_habit('h_a', 'Read books')]);
    expect(s.allHabits.map((h) => h.id).toSet(), {'h_a', 'h_b'});
  });
}
