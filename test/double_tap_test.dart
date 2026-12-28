import 'dart:async';
import 'dart:convert';

import 'package:daily_tracker_app/core/localization/app_strings.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/subject_tasks_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/data/services/ui_prefs_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:daily_tracker_app/presentation/screens/schedule_screen.dart';
import 'package:daily_tracker_app/presentation/screens/tasks_screen.dart';
import 'package:daily_tracker_app/presentation/widgets/category_picker.dart';
import 'package:daily_tracker_app/presentation/widgets/df_ui.dart';
import 'package:daily_tracker_app/presentation/widgets/extra_class_sheet.dart';
import 'package:daily_tracker_app/presentation/widgets/link_sheet.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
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

  void pressTwice(WidgetTester t, String label) {
    final onTap =
        t.widget<DfButton>(find.widgetWithText(DfButton, label).last).onTap!;
    onTap();
    onTap();
  }

  setUp(() async {
    LogicalDateHelper.clock = () => DateTime(2026, 12, 7, 12);
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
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

  testWidgets('Save in the link sheet saves once and closes only the sheet',
      (t) async {
    final context = await openSecondScreen(t);
    var saves = 0;
    final saved = Completer<void>();
    unawaited(showLinkSheet(context, title: 'Zoom', link: 'https://zoom.us/1',
        onSave: (_, _) {
      saves++;
      return saved.future;
    }));
    await settle(t);
    pressTwice(t, AppStrings.save);
    saved.complete();
    await settle(t);
    expect(saves, 1);
    expect(find.byType(DfSheetBody), findsNothing);
    expect(find.text('second screen'), findsOneWidget);
    await close(t);
  });

  testWidgets('the category picker opens once and closes only itself',
      (t) async {
    final context = await openSecondScreen(t);
    unawaited(pickItemCategory(context, ''));
    unawaited(pickItemCategory(context, ''));
    await settle(t);
    expect(find.byType(DfSheetBody), findsOneWidget);
    final row = t.widget<DfRow>(find
        .widgetWithText(DfRow, tr('Без категорії', 'No category'))
        .first);
    row.onTap!();
    row.onTap!();
    await settle(t);
    expect(find.byType(DfSheetBody), findsNothing);
    expect(find.text('second screen'), findsOneWidget);
    await close(t);
  });

  testWidgets('Save adds one extra class for each week', (t) async {
    final context = await openSecondScreen(t);
    showExtraClassSheet(context);
    await settle(t);
    await t.enterText(find.byType(TextField).first, 'Physics');
    pressTwice(t, AppStrings.save);
    await settle(t);
    late List<KpiLesson> lessons;
    await t.runAsync(() async {
      lessons = await KpiScheduleService().getCustomLessons();
    });
    expect([for (final l in lessons) l.week], unorderedEquals([1, 2]));
    expect(find.text('second screen'), findsOneWidget);
    await close(t);
  });

  testWidgets('Save adds one exam', (t) async {
    phone(t);
    await t.runAsync(() => SettingsService().saveSettings(SettingsService()
        .cachedSettings
        .copyWith(groupCode: 'ХХ-00', groupId: '99999')));
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: ScheduleScreen(
                onOpenSettings: ([_]) {}, onOpenVoice: () {}))));
    await settle(t);
    t.state<ScheduleScreenState>(find.byType(ScheduleScreen))
        .showAddExamDialog();
    await settle(t);
    await t.enterText(find.byType(TextField).first, 'Physics');
    pressTwice(t, AppStrings.save);
    await settle(t);
    late List<dynamic> exams;
    await t.runAsync(() async {
      final p = await SharedPreferences.getInstance();
      exams = jsonDecode(
              p.getString(KpiScheduleService.customExamsKey('99999')) ?? '[]')
          as List;
    });
    expect(exams, hasLength(1));
    expect(find.byType(ScheduleScreen), findsOneWidget);
    await close(t);
  });

  testWidgets('study tasks: one new task, and an edit closes only its sheet',
      (t) async {
    phone(t);
    await t.pumpWidget(
        MaterialApp(home: Scaffold(body: TasksScreen(onOpenVoice: () {}))));
    await settle(t);
    t.state<TasksScreenState>(find.byType(TasksScreen)).showAddTaskDialog();
    await settle(t);
    await t.enterText(
        find.descendant(
            of: find.widgetWithText(DfField, tr('Назва', 'Title')),
            matching: find.byType(TextField)),
        'Lab report');
    pressTwice(t, tr('Створити задачу', 'Create Task'));
    await settle(t);
    expect(SubjectTasksService().allTasks, hasLength(1));

    await t.tap(find.text('Lab report').first);
    await settle(t);
    pressTwice(t, tr('Зберегти зміни', 'Save Changes'));
    await settle(t);
    expect(find.byType(DfSheetBody), findsNothing);
    expect(find.byType(TasksScreen), findsOneWidget);
    await close(t);
  });
}
