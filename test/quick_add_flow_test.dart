import 'package:daily_tracker_app/core/localization/app_strings.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/data/services/ui_prefs_service.dart';
import 'package:daily_tracker_app/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Quick add from the button to the plan. A file of its own: its saves run on
/// the test clock and would hold the storage of the next test.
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

  // The quick add sheet makes a recorder at once.
  final messenger = TestWidgetsFlutterBinding.ensureInitialized()
      .defaultBinaryMessenger;
  const recorder = MethodChannel('com.llfbandit.record/messages');

  setUp(() async {
    messenger.setMockMethodCallHandler(recorder, (_) async => null);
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
    messenger.setMockMethodCallHandler(recorder, null);
    LogicalDateHelper.clock = DateTime.now;
    KpiScheduleService.httpForTest = null;
  });

  testWidgets('quick add: the phrase becomes a row of the plan', (t) async {
    await open(t);
    await t.tap(find.byTooltip('Швидке додавання'));
    await frames(t);
    await t.enterText(find.byType(TextField).last, 'сьогодні о 18:00 тренування');
    await frames(t);
    await t.tap(find.byTooltip(AppStrings.sendTextToAi));
    await work(t);
    await t.tap(find.text('Додати в план на день'));
    await work(t);
    final made = tasks.slotsForDate(day).single;
    expect(made.startTime, startsWith('18:00'));
    expect(find.text(made.title), findsOneWidget);
    await close(t);
  });
}
