import 'package:daily_tracker_app/core/theme/app_theme.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/subject_tasks_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/data/services/ui_prefs_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:daily_tracker_app/presentation/screens/daily_tasks_screen.dart';
import 'package:daily_tracker_app/presentation/screens/kpi_hub_screen.dart';
import 'package:daily_tracker_app/presentation/screens/tasks_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => LogicalDateHelper.clock = () => DateTime(2026, 12, 7, 12));
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  Future<void> initServices() async {
    SharedPreferences.setMockInitialValues({});
    await SettingsService().getSettings();
    await HabitsStorageService().clearAllHabitsData();
    await TasksStorageService().clearAll();
    await UiPrefsService().init();
  }

  testWidgets(
      'HP-PLAN-001: moving edited task to schedule preserves edited description',
      (t) async {
    await initServices();
    final today =
        LogicalDateHelper.formatKey(LogicalDateHelper.currentLogicalDate());
    await TasksStorageService().applyRemoteTask(TaskItem(
      id: 'hp_plan_task_1',
      title: 'Original Title',
      description: 'Old description',
      logicalDate: today,
      updatedAt: DateTime.now(),
    ));

    t.view.physicalSize = const Size(480, 1200) * 2;
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);

    await t.pumpWidget(MaterialApp(
      theme: AppTheme.darkTheme,
      home: DailyTasksScreen(onOpenVoice: () {}, initialViewMode: 1),
    ));
    await t.pump(const Duration(milliseconds: 300));

    // Open edit modal for the task.
    await t.tap(find.text('Original Title'));
    await t.pumpAndSettle();

    // Edit description field (0 is title, 1 is desc; search needs a long list).
    final fields = find.byType(TextField);
    expect(fields, findsNWidgets(2));
    await t.enterText(fields.at(1), 'Updated description for slot');
    await t.pump();

    // Toggle "Move to day schedule with time" switch.
    final sw = find.byType(Switch);
    expect(sw, findsOneWidget);
    await t.ensureVisible(sw);
    await t.tap(sw);
    await t.pumpAndSettle();

    // Tap Save Changes button.
    final saveBtn = find.textContaining('Зберегти').last;
    await t.ensureVisible(saveBtn);
    await t.tap(saveBtn);
    await t.pumpAndSettle();

    final slots = TasksStorageService().allSlots;
    expect(slots.length, 1);
    expect(slots.first.title, 'Original Title');
    expect(slots.first.description, 'Updated description for slot');
    expect(
      TasksStorageService().allTasks.any((x) => x.id == 'hp_plan_task_1'),
      isFalse,
    );
    // Drain disposeAfterClose (600ms) and AppToast timers.
    await t.pump(const Duration(seconds: 4));
  });

  testWidgets(
      'HP-PLAN-002: DailyTasksScreen handles >20 tasks and tab switching cleanly',
      (t) async {
    await initServices();
    final today =
        LogicalDateHelper.formatKey(LogicalDateHelper.currentLogicalDate());
    for (var i = 0; i < 25; i++) {
      await TasksStorageService().applyRemoteTask(TaskItem(
        id: 'hp_bulk_$i',
        title: 'Bulk task $i',
        logicalDate: today,
        updatedAt: DateTime.now(),
      ));
    }

    t.view.physicalSize = const Size(480, 1200) * 2;
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);

    await t.pumpWidget(MaterialApp(
      theme: AppTheme.darkTheme,
      home: DailyTasksScreen(onOpenVoice: () {}, initialViewMode: 1),
    ));
    await t.pump(const Duration(milliseconds: 300));

    // Switch back to Schedule tab (mode 0) and scroll without errors.
    await t.tap(find.textContaining('Розклад').first);
    await t.pump(const Duration(milliseconds: 300));
    await t.drag(find.byType(Scrollable).first, const Offset(0, -300));
    await t.pump(const Duration(milliseconds: 200));
    expect(t.takeException(), isNull);
  });

  test('TasksScreenState.isOverdue respects 23:59 logical day boundary', () {
    final now = LogicalDateHelper.clock();
    final todayLogical = LogicalDateHelper.currentLogicalDate();
    final taskTodayEnd = SubjectTask(
      id: 't1',
      subjectName: 'Math',
      title: 'Lab 1',
      dueDate: DateTime(
          todayLogical.year, todayLogical.month, todayLogical.day, 23, 59),
      status: SubjectTaskStatus.notStarted,
      createdAt: now,
    );
    expect(TasksScreenState.isOverdue(taskTodayEnd, now), isFalse);

    final yesterdayLogical = LogicalDateHelper.addDays(todayLogical, -1);
    final taskYesterdayEnd = SubjectTask(
      id: 't2',
      subjectName: 'Math',
      title: 'Lab 0',
      dueDate: DateTime(yesterdayLogical.year, yesterdayLogical.month,
          yesterdayLogical.day, 23, 59),
      status: SubjectTaskStatus.notStarted,
      createdAt: now,
    );
    expect(TasksScreenState.isOverdue(taskYesterdayEnd, now), isTrue);
  });

  testWidgets('KpiHubScreen renders weekly ring count accurately', (t) async {
    await initServices();
    final today = LogicalDateHelper.currentCalendarDate();
    final monday = LogicalDateHelper.mondayOf(today);
    await SubjectTasksService().addTask(SubjectTask(
      id: 'kpi_ring_1',
      subjectName: 'Algorithms',
      title: 'HW 1',
      dueDate: DateTime(monday.year, monday.month, monday.day, 23, 59),
      status: SubjectTaskStatus.completed,
      createdAt: DateTime.now(),
    ));
    await SubjectTasksService().addTask(SubjectTask(
      id: 'kpi_ring_2',
      subjectName: 'Algorithms',
      title: 'HW 2',
      dueDate: DateTime(monday.year, monday.month, monday.day, 23, 59),
      status: SubjectTaskStatus.notStarted,
      createdAt: DateTime.now(),
    ));

    t.view.physicalSize = const Size(480, 1200) * 2;
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);

    await t.pumpWidget(MaterialApp(
      theme: AppTheme.darkTheme,
      home: KpiHubScreen(
        onOpenSettings: ([_]) {},
        onOpenVoice: () {},
      ),
    ));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('1/2'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
