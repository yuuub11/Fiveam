import 'package:daily_tracker_app/core/theme/app_theme.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/alarm_service.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/data/services/ui_prefs_service.dart';
import 'package:daily_tracker_app/presentation/screens/daily_tasks_screen.dart';
import 'package:daily_tracker_app/presentation/screens/habits_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    LogicalDateHelper.clock = () => DateTime(2026, 12, 7, 12);
    SharedPreferences.setMockInitialValues({});
    await SettingsService().getSettings();
    await HabitsStorageService().clearAllHabitsData();
    await TasksStorageService().clearAll();
    await UiPrefsService().init();
  });
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  ScheduleSlotItem slot(String day, {String start = '10:00', String end = '11:00'}) =>
      ScheduleSlotItem(
        id: 'slot_77_${day.hashCode}',
        logicalDate: day,
        startTime: start,
        endTime: end,
        title: 'Gym',
        category: '',
        iconCodePoint: 0xe58b,
        colorHex: '#4F6BFF',
        seriesId: '77',
        repeatDays: const [1],
      );

  const days = ['2026-11-30', '2026-12-07', '2026-12-14', '2026-12-21'];

  Future<void> addSeries() => TasksStorageService().addScheduleSlots([
        for (final d in days)
          slot(d).copyWith(
            isDone: d == '2026-12-14',
            calendarEventId: 'event_$d',
          ),
      ]);

  Map<String, ScheduleSlotItem> byDay() =>
      {for (final s in TasksStorageService().allSlots) s.logicalDate: s};

  void phone(WidgetTester t) {
    t.view.physicalSize = const Size(480, 1400) * 2;
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
  }

  Future<void> openPlan(WidgetTester t) async {
    phone(t);
    await t.pumpWidget(MaterialApp(
      theme: AppTheme.darkTheme,
      home: DailyTasksScreen(onOpenVoice: () {}, initialViewMode: 0),
    ));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.text('Gym').first);
    await t.pumpAndSettle();
  }

  test('a change of this and later repeats keeps their own marks', () async {
    await addSeries();
    final today = byDay()['2026-12-07']!;
    await TasksStorageService().updateScheduleSlot(
      today.copyWith(title: 'Pool', startTime: '12:00', endTime: '13:00'),
      following: true,
    );
    final now = byDay();
    expect([for (final d in days) now[d]!.title],
        ['Gym', 'Pool', 'Pool', 'Pool']);
    expect([for (final d in days) now[d]!.startTime],
        ['10:00', '12:00', '12:00', '12:00']);
    expect([for (final d in days) now[d]!.isDone], [false, false, true, false]);
    expect([for (final d in days) now[d]!.calendarEventId],
        [for (final d in days) 'event_$d']);
  });

  testWidgets('a repeat is deleted together with the later ones', (t) async {
    await addSeries();
    await openPlan(t);
    await t.tap(find.byTooltip('Видалити'));
    await t.pumpAndSettle();
    await t.tap(find.text('Цей і наступні (2)'));
    await t.pumpAndSettle();
    expect(byDay().keys, ['2026-11-30']);
    await t.pump(const Duration(seconds: 4));
  });

  testWidgets('only one repeat is deleted when asked', (t) async {
    await addSeries();
    await openPlan(t);
    await t.tap(find.byTooltip('Видалити'));
    await t.pumpAndSettle();
    await t.tap(find.text('Лише цей пункт'));
    await t.pumpAndSettle();
    expect(byDay().keys.toSet(), {...days}..remove('2026-12-07'));
    await t.pump(const Duration(seconds: 4));
  });

  testWidgets('an item cannot end before it starts', (t) async {
    await TasksStorageService().addScheduleSlots(
        [slot('2026-12-07', start: '14:00', end: '12:00')]);
    await openPlan(t);
    await t.enterText(find.byType(TextField).first, 'Changed');
    await t.tap(find.text('Зберегти'));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Кінець має бути пізніше за початок'), findsOneWidget);
    expect(byDay()['2026-12-07']!.title, 'Gym');
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('a night item over midnight is saved', (t) async {
    await TasksStorageService().addScheduleSlots(
        [slot('2026-12-07', start: '23:30', end: '01:00')]);
    await openPlan(t);
    await t.enterText(find.byType(TextField).first, 'Night');
    await t.tap(find.text('Зберегти'));
    await t.pumpAndSettle();
    expect(byDay()['2026-12-07']!.title, 'Night');
    await t.pump(const Duration(seconds: 4));
  });

  StoredHabit habit({
    required int frequency,
    String repeatType = 'Weekly',
    DateTime? createdAt,
  }) =>
      StoredHabit(
        id: 'h_test',
        title: 'Run',
        description: '',
        category: '',
        frequencyLabel: '',
        colorHex: '#4F6BFF',
        iconCodePoint: 0xe58b,
        repeatType: repeatType,
        frequency: frequency,
        activeDays: const [1, 3, 5],
        createdAt: createdAt,
      );

  Future<StoredHabit?> saveEdit(WidgetTester t, StoredHabit h) async {
    phone(t);
    StoredHabit? saved;
    await t.pumpWidget(MaterialApp(
      theme: AppTheme.darkTheme,
      home: Builder(
        builder: (c) => TextButton(
          onPressed: () async => saved = await Navigator.push<StoredHabit>(c,
              MaterialPageRoute(builder: (_) => UpdateHabitScreen(habit: h))),
          child: const Text('open'),
        ),
      ),
    ));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    await t.tap(find.textContaining('Зберегти').last);
    await t.pumpAndSettle();
    return saved;
  }

  testWidgets('a habit keeps its days while the plan fits them', (t) async {
    expect((await saveEdit(t, habit(frequency: 3)))!.activeDays, [1, 3, 5]);
  });

  testWidgets('a daily or more frequent habit counts every day', (t) async {
    const all = [1, 2, 3, 4, 5, 6, 7];
    expect((await saveEdit(t, habit(frequency: 5)))!.activeDays, all);
    await t.pumpWidget(const SizedBox());
    final daily = await saveEdit(t, habit(frequency: 7, repeatType: 'Daily'));
    expect(daily!.activeDays, all);
  });

  testWidgets('a habit that starts later is listed with its date', (t) async {
    phone(t);
    await HabitsStorageService().addHabit(
        habit(frequency: 3, createdAt: DateTime(2026, 12, 9, 5)));
    await t.pumpWidget(MaterialApp(
        theme: AppTheme.darkTheme, home: const HabitsScreen()));
    await t.pumpAndSettle();
    await t.tap(find.text('Почнуться пізніше'));
    await t.pumpAndSettle();
    expect(find.text('Run'), findsOneWidget);
    expect(find.textContaining('9 груд'), findsOneWidget);
  });

  test('the first reminder waits for the start day', () {
    final now = DateTime(2026, 12, 7, 12);
    final from = DateTime(2026, 12, 9, 5);
    expect(firstHabitReminder(now, 13 * 60), DateTime(2026, 12, 7, 13));
    expect(firstHabitReminder(now, 9 * 60), DateTime(2026, 12, 8, 9));
    expect(firstHabitReminder(now, 9 * 60, from: from),
        DateTime(2026, 12, 9, 9));
    expect(firstHabitReminder(now, 2 * 60, from: from),
        DateTime(2026, 12, 10, 2));
    expect(firstHabitReminder(now, 9 * 60, from: from, days: [5]),
        DateTime(2026, 12, 11, 9));
  });
}
