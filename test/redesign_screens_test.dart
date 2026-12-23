import 'dart:convert';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/data/services/ui_prefs_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:daily_tracker_app/main.dart';
import 'package:daily_tracker_app/presentation/screens/settings_screen.dart';
import 'package:daily_tracker_app/presentation/widgets/df_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'wait_for.dart';

void main() {
  setUp(() async {
    // A Monday: the class screen has no Sunday.
    LogicalDateHelper.clock = () => DateTime(2026, 12, 7, 12);
    SharedPreferences.setMockInitialValues({});
    KpiScheduleService.httpForTest = MockClient((r) async =>
        r.url.path.contains('current')
            ? http.Response(jsonEncode({'currentWeek': 1}), 200)
            : http.Response('[]', 200));
    await SettingsService().getSettings();
    await HabitsStorageService().init();
    await TasksStorageService().init();
    await UiPrefsService().init();
  });
  tearDown(() {
    LogicalDateHelper.clock = DateTime.now;
    KpiScheduleService.httpForTest = null;
  });

  Future<void> frames(WidgetTester t, [int n = 8]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 150));
    }
  }

  void phone(WidgetTester t) {
    t.view.physicalSize = const Size(390, 844) * 2;
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
  }

  testWidgets('every class has a Zoom button, also without a link',
      (t) async {
    phone(t);
    const days = ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Пн'];
    final day = days[LogicalDateHelper.clock().weekday - 1];
    KpiLesson lesson(String id, String from, String to, [String? url]) =>
        KpiLesson(
          id: id,
          name: 'Пара $id',
          type: 'Лекція',
          time: from,
          endTime: to,
          dates: const [],
          week: 1,
          day: day,
          zoomUrl: url,
        );
    await t.runAsync(() async {
      await KpiScheduleService().addCustomLesson(
          lesson('a', '08:30', '10:05', 'https://zoom.us/j/1'));
      await KpiScheduleService()
          .addCustomLesson(lesson('b', '10:25', '12:00'));
      await SettingsService().saveSettings(SettingsService()
          .cachedSettings
          .copyWith(groupCode: 'МА-62', groupId: '1'));
    });
    await t.pumpWidget(
        const MaterialApp(home: MainNavigationShell(initialIndex: 1)));
    await waitFor(
        t, () => find.byTooltip('Відкрити Zoom').evaluate().isNotEmpty);
    await frames(t);
    expect(find.byTooltip('Відкрити Zoom'), findsOneWidget);
    expect(find.byTooltip('Додати Zoom'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 2));
  });

  testWidgets('the analytics number runs up again when the tab opens',
      (t) async {
    phone(t);
    await t.pumpWidget(
        const MaterialApp(home: MainNavigationShell(initialIndex: 4)));
    await frames(t);
    expect(find.byType(DfCountUp), findsWidgets);
    await t.tap(find.text('План').last);
    await frames(t);
    await t.tap(find.text('Аналітика').last);
    await t.pump(const Duration(milliseconds: 40));
    final bar = t.widget<DfBar>(find.byType(DfBar).first);
    expect(bar.fromZero, isTrue);
    await frames(t);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 2));
  });

  testWidgets('a tap outside closes the month grid', (t) async {
    phone(t);
    await t.pumpWidget(
        const MaterialApp(home: MainNavigationShell(initialIndex: 4)));
    await frames(t);
    await t.tap(find.byTooltip('Обрати місяць'));
    await frames(t);
    expect(find.byTooltip('Попередній рік'), findsOneWidget);
    await t.tapAt(const Offset(195, 700));
    await frames(t);
    expect(find.byTooltip('Попередній рік'), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 2));
  });

  testWidgets('a new Zoom link starts without a subject and is not saved',
      (t) async {
    phone(t);
    await t.pumpWidget(
        const MaterialApp(home: SettingsScreen(initialWindow: 'zoom')));
    await frames(t);
    await t.tap(find.text('Додати посилання'));
    await frames(t);
    final save = t.widget<DfButton>(find.widgetWithText(DfButton, 'Зберегти'));
    expect(save.onTap, isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 2));
  });
}
