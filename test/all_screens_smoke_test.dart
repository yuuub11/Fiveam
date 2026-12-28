import 'dart:convert';

import 'package:daily_tracker_app/core/theme/app_theme.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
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
    deadline: DateTime(2026, 12, 9),
    category: 'Вища математика',
    updatedAt: DateTime(2026, 12, 7),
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
/// window, in both languages, on dark and light palettes. A layout overflow or any exception fails the test.
void main() {
  // Window, text scale, language, palette.
  const cases = <String, (Size, double, String, String)>{
    'small phone 320x640': (Size(320, 640), 1.0, 'uk', 'graphite'),
    'phone 412x915': (Size(412, 915), 1.0, 'uk', 'graphite'),
    'phone 412x915, system text 130%': (Size(412, 915), 1.3, 'uk', 'graphite'),
    'desktop 1280x800': (Size(1280, 800), 1.0, 'uk', 'graphite'),
    'phone 375x812, text 120%': (Size(375, 812), 1.2, 'uk', 'graphite'),
    'phone 375x812, text 150%': (Size(375, 812), 1.5, 'en', 'light'),
    'phone 375x812, text 200%': (Size(375, 812), 2.0, 'uk', 'light'),
    'small phone 320x640, text 200%': (Size(320, 640), 2.0, 'en', 'graphite'),
    'phone on its side 812x375': (Size(812, 375), 1.0, 'uk', 'light'),
    'phone on its side 812x375, text 150%': (Size(812, 375), 1.5, 'en', 'graphite'),
    'phone on its side 812x375, text 200%': (Size(812, 375), 2.0, 'uk', 'graphite'),
    'desktop 1280x800, text 150%': (Size(1280, 800), 1.5, 'uk', 'light'),
    'narrow desktop 900x700, text 200%': (Size(900, 700), 2.0, 'en', 'light'),
    'small phone, English, light': (Size(320, 640), 1.0, 'en', 'light'),
    'phone, English, paper': (Size(412, 915), 1.0, 'en', 'paper'),
  };

  // A tap that hits nothing fails the test.
  setUp(() => WidgetController.hitTestWarningShouldBeFatal = true);
  tearDown(() {
    WidgetController.hitTestWarningShouldBeFatal = false;
    LogicalDateHelper.clock = DateTime.now;
    AppTheme.applySettings(palette: 'auto', accent: 'auto');
  });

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
      final list = find.byType(Scrollable).last;
      for (var i = 0; i < 40 && f.evaluate().isEmpty; i++) {
        await t.drag(list, const Offset(0, -250), warnIfMissed: false);
        await t.pump(const Duration(milliseconds: 50));
      }
    }
    expect(f, findsWidgets, reason: 'text "$text" not found');
    await t.ensureVisible(f.first);
    await t.tap(f.first);
    await frames(t);
    expect(t.takeException(), isNull, reason: 'after "$text"');
  }

  for (final e in cases.entries) {
    testWidgets('all screens render without errors: ${e.key}', (t) async {
      final (size, textScale, lang, palette) = e.value;
      String l(String uk, String en) => lang == 'en' ? en : uk;
      // A Monday: the class screen has no Sunday.
      LogicalDateHelper.clock = () => DateTime(2026, 12, 7, 12);
      SharedPreferences.setMockInitialValues({
        SettingsService.settingsKey:
            jsonEncode({'language': lang, 'color_palette_id': palette}),
      });
      SettingsService().forgetCache();
      await t.runAsync(() => SettingsService().getSettings());
      AppTheme.applySettings(palette: palette, accent: 'auto');
      await HabitsStorageService().init();
      await TasksStorageService().init();
      await UiPrefsService().init();
      await _seed();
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
        await t.tap(f.last);
        await frames(t);
        expect(t.takeException(), isNull, reason: 'tab "$name"');
      }

      await tab(l('План', 'Plan'));
      final next = LogicalDateHelper.nextLogicalDate();
      await tapText(t, l('Задачі', 'Tasks'));
      await tapText(t, '${next.day}');
      await tapText(t, l('далі', 'later'));
      // The desktop layout shows the schedule and the tasks side by side:
      // no switch between them.
      if (size.width < 1000) await tapText(t, l('Розклад', 'Schedule'));
      await tab(l('КПІ', 'KPI'));
      await tapText(t, l('Задачі', 'Tasks'));
      await tapText(t, l('Пари', 'Classes'));
      await tab(l('Звички', 'Habits'));
      await tapText(t, l('Тиждень', 'Week'));
      await tapText(t, l('Загалом', 'Overall'));
      await tapText(t, l('Сьогодні', 'Today'));
      await tab('Deep Work');
      await tab(l('Аналітика', 'Analytics'));
      await tab(l('План', 'Plan'));

      // Settings, each section, and every Personalization group.
      // Phone: the gear in the header (a tooltip); desktop: the side
      // navigation item (a label).
      var gear = find.byTooltip(l('Налаштування', 'Settings'));
      if (gear.evaluate().isEmpty) gear = find.text(l('Налаштування', 'Settings'));
      expect(gear, findsWidgets, reason: 'no Settings button');
      {
        await t.tap(gear.first);
        await frames(t, 8);
        for (final section in [
          l('Група та розклад КПІ', 'KPI group & schedule'),
          l('Zoom-посилання', 'Zoom links'),
          l('Мова', 'Language'),
          l('Штучний інтелект', 'AI Assistant'),
          l('Сповіщення', 'Notifications'),
          l('Логічна доба', 'Logical day'),
          l('Синхронізація', 'Sync'),
          l('Резервна копія', 'Backup'),
          l('Про застосунок', 'About'),
        ]) {
          await tapText(t, section);
          // Phone: back to the Settings list. Desktop: the list stays
          // beside the section (back would close Settings).
          if (size.width < 1000) {
            await t.binding.handlePopRoute();
            await frames(t);
          }
        }
        await tapText(t, l('Персоналізація', 'Personalization'));
        for (final group in [
          l('Як відмічати виконане', 'How to mark done'),
          l('Цілі в плані', 'Goals in the plan'),
          l('Вкладки', 'Tabs'),
          l('Вигляд', 'Look'),
          l('Дата і тиждень', 'Date and week'),
          l('План і задачі', 'Plan and tasks'),
          l('Категорії', 'Categories'),
          l('Звички', 'Habits'),
          l('Звук і вібрація', 'Sound and vibration'),
          l('Аналітика', 'Analytics'),
          l('Анімації', 'Animations'),
          l('Експорт та імпорт', 'Export and import'),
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
