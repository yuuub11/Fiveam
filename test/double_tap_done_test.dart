import 'dart:async';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/subject_tasks_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/data/services/ui_prefs_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:daily_tracker_app/presentation/screens/daily_tasks_screen.dart';
import 'package:daily_tracker_app/presentation/screens/habit_detail_screen.dart';
import 'package:daily_tracker_app/presentation/screens/habits_screen.dart';
import 'package:daily_tracker_app/presentation/widgets/df_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const day = '2026-12-07';
  final tasks = TasksStorageService();
  final habits = HabitsStorageService();

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 10; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  void phone(WidgetTester t) {
    t.view.physicalSize = const Size(480, 1400) * 2;
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
  }

  Future<void> close(WidgetTester t) async {
    expect(t.takeException(), isNull);
    await settle(t);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
    await settle(t);
  }

  Future<BuildContext> openSecondScreen(WidgetTester t) async {
    phone(t);
    await t.pumpWidget(const MaterialApp(home: Text('first screen')));
    unawaited(Navigator.of(t.element(find.text('first screen'))).push(
        MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('second screen')))));
    await settle(t);
    return t.element(find.text('second screen'));
  }

  setUp(() async {
    LogicalDateHelper.clock = () => DateTime(2026, 12, 7, 12);
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({'ui_complete_preset_v1': 'tap'});
    KpiScheduleService.httpForTest =
        MockClient((_) async => http.Response('error', 500));
    SettingsService().forgetCache();
    await SettingsService().getSettings();
    await habits.clearAllHabitsData();
    await tasks.clearAll();
    await SubjectTasksService().clearAllTasks();
    await UiPrefsService().init();
  });
  tearDown(() {
    LogicalDateHelper.clock = DateTime.now;
    KpiScheduleService.httpForTest = null;
  });

  void tapFirstCheckboxTwice(WidgetTester t) {
    final onTap = t.widget<DfCheckbox>(find.byType(DfCheckbox).first).onTap!;
    onTap();
    onTap();
  }

  Future<void> addTask(WidgetTester t) => t.runAsync(() => tasks.addTask(
      TaskItem(
          id: 'task',
          title: 'Task',
          logicalDate: day,
          updatedAt: DateTime(2026, 12, 7, 11))));

  bool taskDone() => tasks.allTasks.single.isCompleted;

  testWidgets('two fast taps on a task leave it done', (t) async {
    phone(t);
    await addTask(t);
    await t.pumpWidget(MaterialApp(
        home: DailyTasksScreen(onOpenVoice: () {}, initialViewMode: 1)));
    await settle(t);
    tapFirstCheckboxTwice(t);
    await settle(t);
    expect(taskDone(), isTrue);
    await close(t);
  });

  testWidgets('a tap counts when the screen closes during the animation',
      (t) async {
    phone(t);
    await addTask(t);
    await t.pumpWidget(MaterialApp(
        home: DailyTasksScreen(onOpenVoice: () {}, initialViewMode: 1)));
    await settle(t);
    await t.tap(find.byType(DfCheckbox).first);
    await t.pump(const Duration(milliseconds: 50));
    await t.pumpWidget(const SizedBox());
    await settle(t);
    expect(taskDone(), isTrue);
    await close(t);
  });

  testWidgets('two fast taps on a plan item leave it done', (t) async {
    phone(t);
    await t.runAsync(() => tasks.applyRemoteSlot(ScheduleSlotItem(
          id: 'slot',
          logicalDate: day,
          startTime: '14:00',
          endTime: '15:00',
          title: 'Plan item',
          category: '',
          iconCodePoint: 0,
          colorHex: '#4F6BFF',
        )));
    await t.pumpWidget(MaterialApp(
        home: DailyTasksScreen(onOpenVoice: () {}, initialViewMode: 0)));
    await settle(t);
    tapFirstCheckboxTwice(t);
    await settle(t);
    expect(tasks.allSlots.single.isDone, isTrue);
    await close(t);
  });

  Future<StoredHabit> addHabit(WidgetTester t) async {
    final habit = StoredHabit(
      id: 'habit',
      title: 'Run',
      category: '',
      colorHex: '#4f6bff',
      iconCodePoint: 1,
      createdAt: DateTime(2026, 12, 1, 12),
    );
    await t.runAsync(() => habits.addHabit(habit));
    return habit;
  }

  testWidgets('two fast taps on a habit change it once', (t) async {
    phone(t);
    await addHabit(t);
    await t.pumpWidget(const MaterialApp(home: HabitsScreen()));
    await settle(t);
    tapFirstCheckboxTwice(t);
    await settle(t);
    expect(habits.isCompletedToday('habit'), isTrue);
    await close(t);
  });

  testWidgets('a deleted habit closes its screen and not the one below',
      (t) async {
    final context = await openSecondScreen(t);
    final habit = await addHabit(t);
    if (!context.mounted) return;
    unawaited(Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => HabitDetailScreen(
            habit: habit,
            onEdit: (_) async {},
            onDelete: (_) async => false))));
    await settle(t);
    expect(find.byType(HabitDetailScreen), findsOneWidget);
    await t.runAsync(() async {
      await habits.deleteHabitPermanently('habit');
      await habits.reloadFromStorage();
    });
    await settle(t);
    expect(find.byType(HabitDetailScreen), findsNothing);
    expect(find.text('second screen'), findsOneWidget);
    await close(t);
  });
}
