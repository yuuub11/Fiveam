import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_tracker_app/main.dart';
import 'package:daily_tracker_app/presentation/widgets/personalization_panel.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/data/services/ui_prefs_service.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';

const _long =
    'Розрахунково-графічна робота з диференціальних рівнянь і звіт до неї';

/// Real-looking data with long titles, so cards are tested full.
Future<void> _seed() async {
  final tasks = TasksStorageService();
  final today =
      LogicalDateHelper.formatKey(LogicalDateHelper.currentLogicalDate());
  await tasks.applyRemoteSlot(ScheduleSlotItem(
    id: 'smoke_slot_1',
    logicalDate: today,
    startTime: '09:00',
    endTime: '10:30',
    title: _long,
    category: 'Навчання',
    iconCodePoint: 0,
    colorHex: '#4C7EFF',
    description: _long,
  ));
  await tasks.applyRemoteSlot(ScheduleSlotItem(
    id: 'smoke_slot_2',
    logicalDate: today,
    startTime: '20:00',
    endTime: '21:00',
    title: 'Погуляти з собакою',
    category: '',
    iconCodePoint: 0,
    colorHex: '#34D399',
    isDone: true,
  ));
  await tasks.applyRemoteTask(TaskItem(
    id: 'smoke_task_1',
    title: _long,
    description: _long,
    logicalDate: today,
    deadline: DateTime.now().add(const Duration(days: 2)),
    category: 'Вища математика',
    updatedAt: DateTime.now(),
  ));
  await HabitsStorageService().upsertHabitWithDeduplication(StoredHabit(
    id: 'smoke_habit_1',
    title: _long,
    category: 'Навчання',
    colorHex: '#8B5CF6',
    iconCodePoint: 0,
  ));
}

/// Opens every tab, sub-tab, Settings section and Personalization group on a
/// small phone, a normal phone (also with large system text) and a desktop
/// window. A layout overflow or any exception fails the test.
void main() {
  const cases = <String, (Size, double)>{
    'small phone 320x640': (Size(320, 640), 1.0),
    'phone 412x915': (Size(412, 915), 1.0),
    'phone 412x915, system text 130%': (Size(412, 915), 1.3),
    'desktop 1280x800': (Size(1280, 800), 1.0),
  };

  Future<void> frames(WidgetTester t, [int n = 6]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 150));
    }
  }

  // A label that is missing fails the test (a renamed or broken screen
  // used to pass silently).
  Future<void> tapText(WidgetTester t, String text, {Finder? within}) async {
    final f = within == null
        ? find.text(text)
        : find.descendant(of: within, matching: find.text(text));
    // A lazy list builds only what is on screen: scroll the innermost
    // list to it first.
    if (f.evaluate().isEmpty) {
      try {
        await t.scrollUntilVisible(f, 250,
            scrollable: find.byType(Scrollable).last, maxScrolls: 40);
      } catch (_) {}
    }
    expect(f, findsWidgets, reason: 'text "$text" not found');
    await t.ensureVisible(f.first);
    await t.tap(f.first, warnIfMissed: false);
    await frames(t);
  }

  for (final e in cases.entries) {
    testWidgets('all screens render without errors: ${e.key}', (t) async {
      SharedPreferences.setMockInitialValues({});
      await HabitsStorageService().init();
      await TasksStorageService().init();
      await UiPrefsService().init();
      await _seed();
      final (size, textScale) = e.value;
      t.view.physicalSize = size * 2;
      t.view.devicePixelRatio = 2;
      t.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(t.view.reset);
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);

      await t.pumpWidget(const DailyTrackerApp());
      await frames(t, 8);

      Future<void> tab(String name) async {
        final f = find.text(name);
        // A main tab that is missing is a broken screen, not a skip.
        expect(f, findsWidgets, reason: 'tab "$name" not found');
        await t.tap(f.last, warnIfMissed: false);
        await frames(t);
      }

      await tab('План');
      final next = LogicalDateHelper.nextLogicalDate();
      await tapText(t, 'Задачі');
      await tapText(t, '${next.day}');
      await tapText(t, 'далі');
      // The desktop layout shows the schedule and the tasks side by side:
      // no switch between them.
      if (size.width < 1000) await tapText(t, 'Розклад');
      await tab('КПІ');
      await tapText(t, 'Задачі');
      await tapText(t, 'Пари');
      await tab('Звички');
      await tapText(t, 'Тиждень');
      await tapText(t, 'Загалом');
      await tapText(t, 'Сьогодні');
      await tab('Deep Work');
      await tab('Аналітика');
      await tab('План');

      // Settings, each section, and every Personalization group.
      // Phone: the gear in the header (a tooltip); desktop: the side
      // navigation item (a label).
      var gear = find.byTooltip('Налаштування');
      if (gear.evaluate().isEmpty) gear = find.text('Налаштування');
      expect(gear, findsWidgets, reason: 'no Settings button');
      {
        await t.tap(gear.first, warnIfMissed: false);
        await frames(t, 8);
        for (final section in [
          'Група та розклад КПІ',
          'Zoom-посилання',
          'Мова',
          'Штучний інтелект',
          'Сповіщення',
          'Логічна доба',
          'Синхронізація',
        ]) {
          await tapText(t, section);
          // Phone: back to the Settings list. Desktop: the list stays
          // beside the section (back would close Settings).
          if (size.width < 1000) {
            await t.binding.handlePopRoute();
            await frames(t);
          }
        }
        await tapText(t, 'Персоналізація');
        for (final group in [
          'Як відмічати виконане',
          'Цілі в плані',
          'Вкладки',
          'Вигляд',
          'Дата і тиждень',
          'План і задачі',
          'Категорії',
          'Звички',
          'Звук і вібрація',
          'Аналітика',
          'Анімації',
          'Експорт та імпорт',
        ]) {
          // Inside the panel: "Звички" and "Аналітика" are tab names too.
          final panel = find.byType(PersonalizationPanel);
          await tapText(t, group, within: panel); // open
          await tapText(t, group, within: panel); // close
        }
        await t.binding.handlePopRoute();
        await frames(t);
      }
      expect(t.takeException(), isNull);
    });
  }
}
