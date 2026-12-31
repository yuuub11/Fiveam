import 'package:daily_tracker_app/core/localization/app_strings.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/ui_prefs_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:daily_tracker_app/presentation/screens/schedule_screen.dart';
import 'package:daily_tracker_app/presentation/screens/settings_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _schedule = '{"scheduleFirstWeek":[{"day":"Пн","pairs":[{"name":"Fizyka",'
    '"time":"08:30:00","type":"Лек"}]}],"scheduleSecondWeek":[]}';

void main() {
  final kpi = KpiScheduleService();

  void answer(int status, [String body = 'Forbidden']) =>
      KpiScheduleService.httpForTest = MockClient((_) async => http.Response(
          body, status,
          headers: {'content-type': 'application/json; charset=utf-8'}));

  setUp(() async {
    LogicalDateHelper.clock = () => DateTime(2026, 12, 7, 12);
    SharedPreferences.setMockInitialValues({});
    SettingsService().forgetCache();
    await SettingsService().getSettings();
    await kpi.clearAllCustomData();
    await UiPrefsService().init();
    answer(403);
  });
  tearDown(() {
    LogicalDateHelper.clock = DateTime.now;
    KpiScheduleService.httpForTest = null;
  });

  test('403 without a saved copy is "missing", not an empty schedule',
      () async {
    expect(await kpi.fetchSchedule(groupId: '9001', forceRefresh: true),
        isEmpty);
    expect(kpi.scheduleMissing('9001'), isTrue);
    await kpi.fetchSchedule(groupId: '9001');
    expect(kpi.scheduleMissing('9001'), isTrue);

    await kpi.fetchExams(groupId: '9001', forceRefresh: true);
    expect(kpi.examsMissing('9001'), isTrue);
  });

  test('a real empty answer is not a failure', () async {
    answer(200, '{"scheduleFirstWeek":[],"scheduleSecondWeek":[]}');
    await kpi.fetchSchedule(groupId: '9002', forceRefresh: true);
    expect(kpi.scheduleMissing('9002'), isFalse);
    expect(kpi.scheduleRequestFailed('9002'), isFalse);

    answer(200, '[]');
    await kpi.fetchExams(groupId: '9002', forceRefresh: true);
    expect(kpi.examsMissing('9002'), isFalse);
    answer(403);
    await kpi.fetchExams(groupId: '9002', forceRefresh: true);
    expect(kpi.examsMissing('9002'), isFalse);
  });

  test('an error object with status 200 is a failure', () async {
    answer(200, '{"error":"blocked"}');
    await kpi.fetchSchedule(groupId: '9003', forceRefresh: true);
    expect(kpi.scheduleMissing('9003'), isTrue);
  });

  test('a saved copy is shown, a later answer clears the failure', () async {
    answer(200, _schedule);
    expect(await kpi.fetchSchedule(groupId: '9004', forceRefresh: true),
        hasLength(1));
    answer(403);
    expect(await kpi.fetchSchedule(groupId: '9004', forceRefresh: true),
        hasLength(1));
    expect(kpi.scheduleMissing('9004'), isFalse);
    expect(kpi.scheduleRequestFailed('9004'), isTrue);
    answer(200, _schedule);
    await kpi.fetchSchedule(groupId: '9004', forceRefresh: true);
    expect(kpi.scheduleRequestFailed('9004'), isFalse);
  });

  Future<void> work(WidgetTester t) async {
    for (var i = 0; i < 15; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> saveGroup(String code, String id) =>
      SettingsService().saveSettings(SettingsService().cachedSettings.copyWith(
          groupCode: code, groupId: id, groupExplicitlySelected: true));

  Future<void> chooseGroup(WidgetTester t, String text) async {
    await t.pumpWidget(
        const MaterialApp(home: SettingsScreen(initialWindow: 'kpi_group')));
    await work(t);
    await t.enterText(find.byType(TextField).first, text);
    await t.pump();
    await t.tap(find.text(tr('Зберегти та оновити', 'Save & reload')).first);
    await work(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  testWidgets('the old group stays when the new schedule does not load',
      (t) async {
    await t.runAsync(() => saveGroup('МА-62', '6342'));
    await chooseGroup(t, 'ІО-61');
    expect(find.textContaining(tr('Групу не змінено', 'was not changed')),
        findsOneWidget);
    expect(SettingsService().cachedSettings.groupId, '6342');
    await close(t);
  });

  testWidgets('an unknown code is not "not found" while KPI is silent',
      (t) async {
    await chooseGroup(t, 'ЯЯ-99');
    expect(find.textContaining(tr('не вдалося перевірити', 'could not be checked')),
        findsOneWidget);
    await close(t);
  });

  testWidgets('the KPI tab says that the schedule did not load', (t) async {
    await t.runAsync(() => saveGroup('ІО-61', '6346'));
    await t.pumpWidget(MaterialApp(
        home: ScheduleScreen(onOpenSettings: ([_]) {}, onOpenVoice: () {})));
    await work(t);
    expect(find.text(tr('Розклад не завантажився', 'The schedule did not load')),
        findsOneWidget);
    expect(find.text(AppStrings.noClassesToday), findsNothing);

    answer(200, _schedule);
    await t.tap(find.text(tr('Спробувати ще раз', 'Try again')));
    await work(t);
    expect(find.text('Fizyka'), findsOneWidget);
    await close(t);
  });

  testWidgets('the week shows a dated class only on its date', (t) async {
    String pair(String name, String date) =>
        '{"name":"$name","time":"08:30:00","type":"Лек","dates":["$date"]}';
    final monday =
        '[{"day":"Пн","pairs":[${pair('Fizyka', '2026-12-07')},${pair('Mechanika', '2026-12-21')}]}]';
    answer(200, '{"scheduleFirstWeek":$monday,"scheduleSecondWeek":$monday}');
    await t.runAsync(() => saveGroup('ІО-61', '6347'));
    await t.pumpWidget(MaterialApp(
        home: ScheduleScreen(onOpenSettings: ([_]) {}, onOpenVoice: () {})));
    await work(t);
    expect(find.text('Fizyka'), findsOneWidget);
    expect(find.text('Mechanika'), findsNothing);
    await close(t);
  });

  test('403 is "no access", a network error is not', () async {
    await kpi.fetchSchedule(groupId: '9005', forceRefresh: true);
    expect(kpi.refusedByKpi, isTrue);
    KpiScheduleService.httpForTest =
        MockClient((_) async => throw http.ClientException('offline'));
    await kpi.fetchSchedule(groupId: '9005', forceRefresh: true);
    expect(kpi.refusedByKpi, isFalse);
  });

  test('the shown copy has its day; a new answer clears it', () async {
    answer(200, _schedule);
    await kpi.fetchSchedule(groupId: '9006', forceRefresh: true);
    expect(kpi.shownCopy('9006'), isNull);
    answer(403);
    await kpi.fetchSchedule(groupId: '9006', forceRefresh: true);
    final copy = kpi.shownCopy('9006')!;
    expect(copy.builtIn, isFalse);
    expect(DateTime.now().difference(copy.day!).inMinutes, 0);
    answer(200, _schedule);
    await kpi.fetchSchedule(groupId: '9006', forceRefresh: true);
    expect(kpi.shownCopy('9006'), isNull);

    answer(403);
    await kpi.fetchSchedule(groupId: '6342', forceRefresh: true);
    expect(kpi.shownCopy('6342')!.builtIn, isTrue);
  });

  test('a copy of a finished semester is not a free week', () async {
    answer(
        200,
        '{"scheduleFirstWeek":[{"day":"Пн","pairs":[{"name":"Fizyka",'
        '"time":"08:30:00","type":"Лек","dates":["2026-12-07"]}]}],'
        '"scheduleSecondWeek":[]}');
    await kpi.fetchSchedule(groupId: '9007', forceRefresh: true);
    expect(kpi.scheduleMissing('9007'), isFalse);
    LogicalDateHelper.clock = () => DateTime(2027, 2, 8, 12);
    answer(403);
    expect(await kpi.fetchSchedule(groupId: '9007', forceRefresh: true),
        isEmpty);
    expect(kpi.scheduleMissing('9007'), isTrue);
  });

  testWidgets('own classes do not hide that the schedule did not load',
      (t) async {
    await t.runAsync(() async {
      await saveGroup('ІО-61', '6346');
      for (final week in [1, 2]) {
        await kpi.addCustomLesson(KpiLesson(
            id: 'own$week',
            name: 'Own class',
            type: 'Лек',
            time: '08:30',
            endTime: '10:05',
            dates: const [],
            day: 'Понеділок',
            week: week));
      }
    });
    await t.pumpWidget(MaterialApp(
        home: ScheduleScreen(onOpenSettings: ([_]) {}, onOpenVoice: () {})));
    await work(t);
    expect(find.text('Own class'), findsOneWidget);
    expect(find.textContaining(tr('додали самі', 'added yourself')),
        findsOneWidget);
    await close(t);
  });

  testWidgets('the KPI tab says that it shows a built-in copy', (t) async {
    await t.runAsync(() => saveGroup('МА-62', '6342'));
    await t.pumpWidget(MaterialApp(
        home: ScheduleScreen(onOpenSettings: ([_]) {}, onOpenVoice: () {})));
    await work(t);
    expect(find.textContaining(tr('вбудовану копію', 'built-in copy')),
        findsOneWidget);
    expect(find.textContaining(tr('закрив доступ', 'closed the schedule')),
        findsOneWidget);
    await close(t);
  });
}
