import 'package:daily_tracker_app/core/localization/app_strings.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/subject_tasks_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/data/services/ui_prefs_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:daily_tracker_app/presentation/screens/daily_tasks_screen.dart';
import 'package:daily_tracker_app/presentation/screens/tasks_screen.dart';
import 'package:daily_tracker_app/presentation/widgets/df_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final tasks = TasksStorageService();
  final study = SubjectTasksService();

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 10; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> show(WidgetTester t, Widget screen) async {
    t.view.physicalSize = const Size(480, 1400) * 2;
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: screen)));
    await settle(t);
  }

  Future<void> saveOpenForm(WidgetTester t) async {
    await t.enterText(find.widgetWithText(TextField, 'Old title'), 'New title');
    t
        .widget<DfButton>(find
            .widgetWithText(DfButton, tr('Зберегти зміни', 'Save Changes'))
            .last)
        .onTap!();
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
    await settle(t);
  }

  setUp(() async {
    LogicalDateHelper.clock = () => DateTime(2026, 12, 7, 12);
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    SettingsService().forgetCache();
    await SettingsService().getSettings();
    await tasks.clearAll();
    await study.clearAllTasks();
    await UiPrefsService().init();
  });
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  testWidgets('a task done on another device stays done after a form save',
      (t) async {
    final task = TaskItem(
        id: 'task',
        title: 'Old title',
        logicalDate: '2026-12-07',
        updatedAt: DateTime(2026, 12, 7, 10));
    await t.runAsync(() => tasks.addTask(task));
    await show(t, DailyTasksScreen(onOpenVoice: () {}, initialViewMode: 1));
    await t.tap(find.text('Old title'));
    await settle(t);
    await t.runAsync(() => tasks.applyRemoteTasks([
          task.copyWith(
              isCompleted: true, updatedAt: DateTime(2026, 12, 7, 23)),
        ]));
    await settle(t);
    await saveOpenForm(t);
    expect(tasks.allTasks.single.title, 'New title');
    expect(tasks.allTasks.single.isCompleted, isTrue);
    await close(t);
  });

  testWidgets('a study task done meanwhile stays done after a form save',
      (t) async {
    await t.runAsync(() => study.addTask(SubjectTask(
        id: 'study',
        subjectName: 'Physics',
        title: 'Old title',
        dueDate: DateTime(2026, 12, 9, 23, 59),
        createdAt: DateTime(2026, 12, 7, 10))));
    await show(t, TasksScreen(onOpenVoice: () {}));
    await t.tap(find.text('Old title'));
    await settle(t);
    await t.runAsync(() => study
        .updateTask(study.allTasks.single
            .copyWith(status: SubjectTaskStatus.completed)));
    await settle(t);
    await saveOpenForm(t);
    expect(study.allTasks.single.title, 'New title');
    expect(study.allTasks.single.status, SubjectTaskStatus.completed);
    await close(t);
  });
}
