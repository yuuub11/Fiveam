import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/app_data_service.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/sync_account_switch.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/data/services/ui_prefs_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:daily_tracker_app/main.dart';
import 'package:daily_tracker_app/presentation/screens/daily_tasks_screen.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What the user sees on the open screen after a change of all the data.
void main() {
  final tasks = TasksStorageService();
  const day = '2026-12-07';

  Future<void> frames(WidgetTester t, [int n = 8]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 150));
    }
  }

  /// Real time for storage, then frames.
  Future<void> work(WidgetTester t, [Future<void> Function()? op]) async {
    if (op != null) await t.runAsync(op);
    // A save started by a tap needs both clocks, or the next one waits for it
    // forever.
    for (var i = 0; i < 10; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 20));
    }
    await frames(t);
  }

  ScheduleSlotItem slot(String title) => ScheduleSlotItem(
        id: 's_$title',
        logicalDate: day,
        startTime: '14:00',
        endTime: '15:00',
        title: title,
        category: '',
        iconCodePoint: 0,
        colorHex: '#4F6BFF',
      );

  Future<void> open(WidgetTester t, {int tab = 0}) async {
    t.view.physicalSize = const Size(412, 915) * 2;
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(
        MaterialApp(home: MainNavigationShell(initialIndex: tab)));
    await work(t);
  }

  Future<void> close(WidgetTester t) async {
    expect(t.takeException(), isNull);
    await work(t);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
    await work(t);
  }

  setUp(() async {
    LogicalDateHelper.clock = () => DateTime(2026, 12, 7, 12);
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    KpiScheduleService.httpForTest =
        MockClient((_) async => http.Response('error', 500));
    SettingsService().forgetCache();
    await SettingsService().getSettings();
    await HabitsStorageService().clearAllHabitsData();
    await tasks.clearAll();
    await UiPrefsService().init();
  });
  tearDown(() {
    LogicalDateHelper.clock = DateTime.now;
    KpiScheduleService.httpForTest = null;
  });

  testWidgets('a restored backup replaces what is on the screen', (t) async {
    await t.runAsync(() => tasks.applyRemoteSlot(slot('From the backup')));
    late String backup;
    await t.runAsync(() async {
      backup = await AppDataService().exportFullBackupJson();
      await tasks.clearAll();
      await tasks.applyRemoteSlot(slot('Newer'));
    });
    await open(t);
    expect(find.text('Newer'), findsOneWidget);
    await work(t, () async {
      expect(await AppDataService().restoreFullBackupJson(backup), isTrue);
    });
    expect(find.text('From the backup'), findsOneWidget);
    expect(find.text('Newer'), findsNothing);
    await close(t);
  });

  testWidgets('a full reset empties the open screen', (t) async {
    await t.runAsync(() => tasks.applyRemoteSlot(slot('Old')));
    await open(t);
    expect(find.text('Old'), findsOneWidget);
    await work(t, () async => AppDataService().resetAllDataToPristine());
    expect(find.text('Old'), findsNothing);
    await close(t);
  });

  testWidgets('another account does not see the first plan', (t) async {
    await t.runAsync(() => tasks.applyRemoteSlot(slot('Private')));
    await open(t);
    expect(find.text('Private'), findsOneWidget);
    await work(t, () async {
      final p = await SharedPreferences.getInstance();
      expect(
          await AccountSwitch.backupAndClearLocal(
              p, 'sync_account_switch_backup_v1_a', (_) {}),
          isTrue);
    });
    expect(find.text('Private'), findsNothing);
    await close(t);
  });

  testWidgets('no data and a KPI server error: every tab opens', (t) async {
    await t.runAsync(() => SettingsService().saveSettings(SettingsService()
        .cachedSettings
        .copyWith(groupCode: 'ХХ-00', groupId: '99999')));
    await open(t, tab: 1);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    for (final tab in ['Звички', 'Deep Work', 'Аналітика', 'План', 'КПІ']) {
      await t.tap(find.text(tab).last);
      await frames(t);
      expect(t.takeException(), isNull, reason: tab);
    }
    await close(t);
  });

  testWidgets('tasks go by their due day', (t) async {
    TaskItem task(String title, DateTime due) => TaskItem(
          id: title,
          title: title,
          logicalDate: day,
          deadline: due,
          updatedAt: DateTime(2026, 12, 7),
        );
    await t.runAsync(() => tasks.applyRemoteTasks([
          task('Second', DateTime(2026, 12, 20, 23, 59)),
          task('First', DateTime(2026, 12, 12, 23, 59)),
          task('Third', DateTime(2026, 12, 21, 23, 59)),
        ]));
    t.view.physicalSize = const Size(412, 915) * 2;
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
        home: DailyTasksScreen(onOpenVoice: () {}, initialViewMode: 1)));
    await work(t);
    double y(String s) => t.getTopLeft(find.text(s)).dy;
    if (find.text('First').evaluate().isEmpty) {
      await t.tap(find.text('далі'));
      await frames(t);
    }
    expect(y('First'), lessThan(y('Second')));
    expect(y('Second'), lessThan(y('Third')));
    await close(t);
  });
}
