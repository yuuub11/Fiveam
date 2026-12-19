import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_tracker_app/main.dart';
import 'package:daily_tracker_app/data/services/alarm_service.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/presentation/screens/settings_screen.dart';

/// System "back" on a phone: Settings section -> Settings list -> app.
/// It must never show the Deep Work "emergency exit" dialog.
void main() {
  testWidgets('back goes one level up in Settings, no focus-exit dialog',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await HabitsStorageService().init();
    tester.view.physicalSize = const Size(400 * 3, 860 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const DailyTrackerApp());
    await tester.pump(const Duration(seconds: 1));

    // Open Settings from the Plan header.
    await tester.tap(find.byTooltip('Налаштування').first);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(SettingsScreen), findsOneWidget);

    // Open a section (Personalization).
    await tester.tap(find.text('Персоналізація').first);
    await tester.pump(const Duration(seconds: 1));
    expect(SettingsScreen.backHandler, isNotNull);

    // Back #1: to the Settings list, Settings stays open.
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(find.text('Мова'), findsWidgets); // a row of the Settings list
    expect(find.textContaining('Аварійний вихід'), findsNothing);

    // Back #2: Settings closes (the close animation ends, then a rebuild).
    await tester.binding.handlePopRoute();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.byType(SettingsScreen), findsNothing);
    expect(find.textContaining('Аварійний вихід'), findsNothing);
  });

  testWidgets('a tapped reminder opens its tab; back goes to the Plan',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await HabitsStorageService().init();
    tester.view.physicalSize = const Size(400 * 3, 860 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const DailyTrackerApp());
    await tester.pump(const Duration(seconds: 1));
    // The shell's stack of the five tabs.
    int tab() => tester
        .widget<IndexedStack>(find
            .byWidgetPredicate(
                (w) => w is IndexedStack && w.children.length == 5)
            .first)
        .index!;
    expect(tab(), 0);

    // A habit reminder was tapped.
    AlarmService.openTab.value = 2;
    await tester.pump(const Duration(seconds: 1));
    expect(tab(), 2);
    expect(AlarmService.openTab.value, isNull);

    // Back on Habits: to the Plan, the app stays open.
    final handled = await tester.binding.handlePopRoute();
    await tester.pump(const Duration(seconds: 1));
    expect(handled, isTrue);
    expect(tab(), 0);
  });

  testWidgets('the open tab comes back after the system killed the app',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await HabitsStorageService().init();
    await tester.pumpWidget(const DailyTrackerApp());
    await tester.pump(const Duration(seconds: 1));
    int? tab() => tester
        .widgetList<IndexedStack>(find.byType(IndexedStack))
        .firstWhere((s) => s.children.length == 5)
        .index;
    expect(tab(), 0);
    AlarmService.openTab.value = 2;
    await tester.pump(const Duration(seconds: 1));
    expect(tab(), 2);

    await tester.restartAndRestore();
    await tester.pump(const Duration(seconds: 1));
    expect(tab(), 2);
  });
}
