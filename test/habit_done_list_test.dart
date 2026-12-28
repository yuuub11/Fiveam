import 'package:daily_tracker_app/core/localization/app_strings.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/ui_prefs_service.dart';
import 'package:daily_tracker_app/presentation/screens/habits_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  testWidgets('a met weekly goal without a mark today is not in "Done"',
      (t) async {
    SharedPreferences.setMockInitialValues({});
    LogicalDateHelper.clock = () => DateTime(2026, 12, 19, 12);
    final s = HabitsStorageService();
    await t.runAsync(() async {
      await SettingsService().getSettings();
      await UiPrefsService().init();
      await s.init();
      await s.clearAllHabitsData();
      await s.addHabit(StoredHabit(
        id: 'w',
        title: 'Біг',
        category: '',
        colorHex: '#4f6bff',
        iconCodePoint: 1,
        repeatType: 'Weekly',
        frequency: 3,
        createdAt: DateTime(2026, 12, 1, 12),
      ));
      for (final d in [15, 16, 18]) {
        await s.toggleHabitCompletion('w', timestamp: DateTime(2026, 12, d, 12));
      }
    });
    await t.pumpWidget(const MaterialApp(home: HabitsScreen()));
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 60));
    }
    expect(find.text('Біг'), findsOneWidget);
    expect(find.textContaining(RegExp('^${tr('Виконано', 'Done')}')),
        findsNothing);

    await t.runAsync(() => s.toggleHabitCompletion('w'));
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 60));
    }
    expect(find.textContaining(RegExp('^${tr('Виконано', 'Done')}')),
        findsWidgets);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  });
}
