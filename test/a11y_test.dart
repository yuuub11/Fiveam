import 'dart:convert';

import 'package:daily_tracker_app/core/theme/app_theme.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/data/services/ui_prefs_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:daily_tracker_app/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  tearDown(() {
    LogicalDateHelper.clock = DateTime.now;
    KpiScheduleService.httpForTest = null;
    RecordStore.useInMemorySqliteForTest(false);
    AppTheme.applySettings(palette: 'auto', accent: 'auto');
  });

  Future<void> frames(WidgetTester t, [int n = 8]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 150));
    }
  }

  Future<void> seedPopulatedData() async {
    final now = DateTime(2026, 12, 7, 12);
    final tasks = TasksStorageService();
    await tasks.saveTasks([
      TaskItem(
        id: 'a11y_t1',
        title: 'Підготувати звіт',
        logicalDate: '2026-12-07',
        updatedAt: now,
      ),
      TaskItem(
        id: 'a11y_t2',
        title: 'Перевірити пошту',
        logicalDate: '2026-12-07',
        isCompleted: true,
        updatedAt: now,
      ),
    ]);
    await tasks.saveScheduleSlots([
      ScheduleSlotItem(
        id: 'a11y_s1',
        logicalDate: '2026-12-07',
        startTime: '09:00',
        endTime: '10:30',
        title: 'Лекція з механіки',
        category: 'Study',
        iconCodePoint: 0xe58b,
        colorHex: '#4F6BFF',
      ),
      ScheduleSlotItem(
        id: 'a11y_s2',
        logicalDate: '2026-12-07',
        startTime: '14:00',
        endTime: '15:00',
        title: 'Тренування',
        category: 'Health',
        iconCodePoint: 0xe5f9,
        colorHex: '#22C55E',
      ),
    ]);

    final habits = HabitsStorageService();
    await habits.clearAllHabitsData();
    await habits.saveAllHabits([
      StoredHabit(
        id: 'a11y_h1',
        title: 'Ранкова зарядка',
        category: 'Health',
        colorHex: '#4F6BFF',
        iconCodePoint: 0xe5f9,
        createdAt: DateTime(2026, 11, 1),
        updatedAt: now,
      ),
      StoredHabit(
        id: 'a11y_h2',
        title: 'Читання книги',
        category: 'Study',
        colorHex: '#22C55E',
        iconCodePoint: 0xe58b,
        createdAt: DateTime(2026, 11, 2),
        updatedAt: now,
      ),
    ]);
    await habits.saveAllLogs([
      for (final day in [
        '2026-12-03',
        '2026-12-04',
        '2026-12-05',
        '2026-12-06',
        '2026-12-07',
      ])
        HabitLogRecord(
          id: HabitLogRecord.idFor('a11y_h1', day),
          habitId: 'a11y_h1',
          logicalDate: day,
        ),
    ]);

    final kpi = KpiScheduleService();
    for (final w in [1, 2]) {
      await kpi.addCustomLesson(KpiLesson(
        id: 'custom_a11y_$w',
        name: 'Теоретична механіка',
        type: 'Лек',
        time: '08:30',
        endTime: '10:05',
        dates: const [],
        week: w,
        day: 'Пн',
        location: '7-101',
        lecturer: 'Іваненко О. В.',
      ));
    }
  }

  Future<void> checkApp(
    WidgetTester t,
    String palette, {
    required bool populated,
  }) async {
    final semantics = t.ensureSemantics();
    LogicalDateHelper.clock = () => DateTime(2026, 12, 7, 12);
    RecordStore.useInMemorySqliteForTest(true);
    KpiScheduleService.httpForTest = MockClient((r) async => http.Response(
        r.url.path.contains('current') ? '{"currentWeek": 1}' : '[]', 200));
    SharedPreferences.setMockInitialValues({
      SettingsService.settingsKey:
          jsonEncode({'language': 'uk', 'color_palette_id': palette}),
    });
    SettingsService().forgetCache();
    await t.runAsync(() async {
      await SettingsService().getSettings();
      AppTheme.applySettings(palette: palette, accent: 'auto');
      await HabitsStorageService().reloadFromStorage();
      await TasksStorageService().reloadFromStorage();
      await UiPrefsService().init();
      if (populated) {
        await seedPopulatedData();
      }
    });
    t.view.physicalSize = const Size(412, 915) * 2;
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(const DailyTrackerApp());
    await frames(t);

    final wrong = <String>[];
    for (final tab in ['План', 'КПІ', 'Звички', 'Deep Work', 'Аналітика']) {
      await t.tap(find.text(tab).last);
      await frames(t);
      for (final g in [
        labeledTapTargetGuideline,
        textContrastGuideline,
        const MinimumTapTargetGuideline(size: Size(44, 44), link: ''),
      ]) {
        final r = await g.evaluate(t);
        if (!r.passed) wrong.add('$tab: ${g.description}\n${r.reason}');
      }
    }
    expect(wrong, isEmpty, reason: wrong.join('\n'));
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 2));
    semantics.dispose();
  }

  for (final palette in ['graphite', 'light', 'paper']) {
    testWidgets('empty app, $palette', (t) => checkApp(t, palette, populated: false));
    testWidgets('populated app, $palette', (t) => checkApp(t, palette, populated: true));
  }
}
