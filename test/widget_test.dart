import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_tracker_app/main.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';

void main() {
  testWidgets('DailyTrackerApp loads smoke test', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    await HabitsStorageService().init();

    await tester.pumpWidget(const DailyTrackerApp());
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byType(DailyTrackerApp), findsOneWidget);
  });

  test('New habit starts with zeroed statistics and reconciles completedWeekDays from real logs', () async {
    SharedPreferences.setMockInitialValues({});
    final service = HabitsStorageService();
    await service.init();

    final habit = StoredHabit(
      id: 'test_habit_zero',
      title: 'Читання',
      category: 'Розвиток',
      colorHex: '#4F46E5',
      iconCodePoint: 0xe838,
      streakDays: 5,
      completedWeekDays: [1, 2, 3],
      isCompletedToday: true,
    );

    await service.saveAllHabits([habit]);
    final loaded = service.activeHabits.firstWhere((h) => h.id == 'test_habit_zero');

    expect(loaded.streakDays, 0);
    expect(loaded.completedWeekDays, isEmpty);
    expect(loaded.isCompletedToday, isFalse);
    expect(service.calculateCurrentStreak('test_habit_zero'), 0);

    await service.toggleHabitCompletionForWeekdayIndex('test_habit_zero', 0);
    final afterMonday = service.activeHabits.firstWhere((h) => h.id == 'test_habit_zero');
    expect(afterMonday.completedWeekDays, [0]);
  });
}
