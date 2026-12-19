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
      streakDays: 5, // Should be reconciled to 0 when no logs exist
      completedWeekDays: [1, 2, 3], // Should be reconciled to [] when no logs exist
      isCompletedToday: true, // Should be reconciled to false when no logs exist
    );

    await service.saveAllHabits([habit]);
    final loaded = service.activeHabits.firstWhere((h) => h.id == 'test_habit_zero');

    expect(loaded.streakDays, 0);
    expect(loaded.completedWeekDays, isEmpty);
    expect(loaded.isCompletedToday, isFalse);
    expect(service.calculateCurrentStreak('test_habit_zero'), 0);

    // Toggle Monday (dayIndex = 0) and verify completedWeekDays updates to [0]
    await service.toggleHabitCompletionForWeekdayIndex('test_habit_zero', 0);
    final afterMonday = service.activeHabits.firstWhere((h) => h.id == 'test_habit_zero');
    expect(afterMonday.completedWeekDays, [0]);
  });
}
