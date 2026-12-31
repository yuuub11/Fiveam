import 'dart:convert';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';
import 'package:daily_tracker_app/data/services/kpi_site_page.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _page(String data, [String body = '']) {
  final half = data.length ~/ 2;
  String chunk(String part) =>
      '<script>self.__next_f.push(${jsonEncode([1, part])})</script>';
  return '<html>$body<script>self.__next_f.push([0])</script>'
      '${chunk(data.substring(0, half))}${chunk(data.substring(half))}</html>';
}

const _groups =
    '{"groups":[{"id":77,"name":"ТТ-11 (ФФ)","faculty":"ФФ"},'
    '{"id":78,"name":"ТТ-12 (заочна) (ФФ)","faculty":"ФФ"}]}';

String _lessonsPage(String groupId, {int week = 2}) => _page(
  '1f:$_groups\n1c:["\$","\$L40",null,{"schedule":{"groupCode":"$groupId",'
  '"scheduleFirstWeek":[{"day":"Пн","pairs":[{"lecturer":{"id":"a",'
  '"name":"Тест \\"А}\\" Б"},"type":"Лаб","time":"08:30:00",'
  '"name":"Хімія ]","location":{"uri":"u","title":"4-219"},"tag":"lab",'
  '"dates":[]}]}],"scheduleSecondWeek":[{"day":"Вв","pairs":[{'
  '"lecturer":null,"type":"Лек","time":"10:25:00","name":"Фізика",'
  '"location":null,"tag":"lec","dates":[]}]}]},'
  '"currentTime":{"currentWeek":$week,"currentDay":2,"currentLesson":0}}]\n',
);

const _svg = '<svg width="18"><path d="M1 1"></path></svg>';

String _card(
  String subject,
  String time,
  String who,
  String room,
  String day,
) =>
    '<div><div><div class="c"></div><div class="ml-4"><div class="t">$subject'
    '</div><div class="r">$_svg$time</div><div class="r">$_svg$who</div>'
    '<div class="r">$_svg$room</div></div></div><div class="d"><div class="e">'
    '<span class="y">2026</span><span class="m">$day</span>'
    '<span><strong>Завершено</strong></span></div></div></div>';

const _id1 = 'f197f576-80b7-dfb7-a201-d4e15e3e8162';
const _id2 = 'b65b1bcd-02a6-2299-580c-b4c6f7d64307';

String _examsPage({String secondDay = '4 January'}) => _page(
  '23:[["\$","div","$_id1",{"a":1}],["\$","div","$_id2",{"a":1}]]\n',
  '<h1>Розклад сесії для групи</h1>'
      '${_card('Хімія (залік)', '08:30', 'О&#x27;Тест', '', '14 December')}'
      '${_card('Фізика (екзамен)', '10:25', '', '1-120', secondDay)}',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final kpi = KpiScheduleService();
  late List<Uri> asked;

  void site(String Function(Uri) page, {int status = 200, int api = 403}) {
    asked = [];
    KpiScheduleService.httpForTest = MockClient((r) async {
      asked.add(r.url);
      if (r.url.host != KpiSitePage.host) return http.Response('no', api);
      return http.Response.bytes(utf8.encode(page(r.url)), status);
    });
  }

  setUp(() async {
    LogicalDateHelper.clock = () => DateTime(2026, 12, 8, 12);
    SharedPreferences.setMockInitialValues({});
    SettingsService().forgetCache();
    await SettingsService().getSettings();
    await kpi.clearAllCustomData();
  });
  tearDown(() {
    LogicalDateHelper.clock = DateTime.now;
    KpiScheduleService.httpForTest = null;
    KpiScheduleService.ourSite = null;
  });

  test('the web app asks only its own site', () async {
    KpiScheduleService.ourSite = Uri.parse('https://app.test/?a=1#plan');
    asked = [];
    KpiScheduleService.httpForTest = MockClient((r) async {
      asked.add(r.url);
      return http.Response.bytes(
        utf8.encode(
          r.url.path == '/kpi/exams' ? _examsPage() : _lessonsPage('8101'),
        ),
        200,
      );
    });
    final lessons = await kpi.fetchSchedule(
      groupId: '8101',
      forceRefresh: true,
    );
    final exams = await kpi.fetchExams(groupId: '8101', forceRefresh: true);
    expect(lessons.map((l) => l.name), ['Хімія ]', 'Фізика']);
    expect(exams, hasLength(2));
    expect(asked.map((u) => '$u').toSet(), {
      'https://app.test/kpi/lessons?groupId=8101',
      'https://app.test/kpi/exams?groupId=8101',
    });
    expect(kpi.shownCopy('8101'), isNull);
  });

  test('a first start without a group does not block the group search',
      () async {
    KpiScheduleService.ourSite = Uri.parse('https://app.test/');
    final paths = <String>[];
    KpiScheduleService.httpForTest = MockClient((r) async {
      paths.add('${r.url}');
      return http.Response.bytes(utf8.encode(_lessonsPage('77')), 200);
    });
    expect(await kpi.fetchCurrentWeekNumber(forceRefresh: true), 2);
    final found = await kpi.resolveGroupInput('ТТ-11');
    expect(found?.groupId, '77');
    expect(paths.toSet(), {'https://app.test/kpi/lessons'});
  });

  test('the web app keeps the saved copy when its site has no answer',
      () async {
    KpiScheduleService.ourSite = Uri.parse('https://app.test/');
    var works = true;
    KpiScheduleService.httpForTest = MockClient((r) async => works
        ? http.Response.bytes(utf8.encode(_lessonsPage('8102')), 200)
        : http.Response('KPI answered 403', 502));
    await kpi.fetchSchedule(groupId: '8102', forceRefresh: true);
    works = false;
    final saved = await kpi.fetchSchedule(
      groupId: '8102',
      forceRefresh: true,
    );
    expect(saved, hasLength(2));
    expect(kpi.scheduleRequestFailed('8102'), isTrue);
    expect(kpi.shownCopy('8102'), isNotNull);
  });

  test('a refused API gives way to the lessons on the site', () async {
    site((_) => _lessonsPage('8001'));
    final lessons = await kpi.fetchSchedule(
      groupId: '8001',
      forceRefresh: true,
    );
    expect(lessons.map((l) => (l.week, l.name, l.lecturer, l.location)), [
      (1, 'Хімія ]', 'Тест "А}" Б', '4-219'),
      (2, 'Фізика', null, null),
    ]);
    expect(asked.last.toString(), 'https://schedule.kpi.ua/?groupId=8001');
    expect(kpi.scheduleRequestFailed('8001'), isFalse);
    expect(kpi.shownCopy('8001'), isNull);
    expect(kpi.refusedByKpi, isFalse);
  });

  test('a working API is used without the site', () async {
    site((_) => _lessonsPage('8002'), api: 500);
    await kpi.fetchSchedule(groupId: '8002', forceRefresh: true);
    expect(asked.map((u) => u.host), isNot(contains(KpiSitePage.host)));
  });

  test(
    'the page of another group or a changed page keeps the saved copy',
    () async {
      site((_) => _lessonsPage('8003'));
      await kpi.fetchSchedule(groupId: '8003', forceRefresh: true);
      for (final broken in [
        _lessonsPage('9999'),
        '<html>new design</html>',
        _page('{"schedule":{"groupCode":"8003","scheduleFirstWeek":[{'),
      ]) {
        site((_) => broken);
        expect(
          await kpi.fetchSchedule(groupId: '8003', forceRefresh: true),
          hasLength(2),
        );
        expect(kpi.scheduleRequestFailed('8003'), isTrue);
        expect(kpi.refusedByKpi, isTrue);
      }
    },
  );

  test('the site refuses too: the app still says that KPI refused', () async {
    site((_) => 'Forbidden', status: 403);
    await kpi.fetchSchedule(groupId: '8004', forceRefresh: true);
    expect(kpi.scheduleMissing('8004'), isTrue);
    expect(kpi.refusedByKpi, isTrue);
  });

  test('exams come from the sessions page with their ids', () async {
    site((_) => _examsPage());
    final exams = await kpi.fetchExams(groupId: '8005', forceRefresh: true);
    expect(
      asked.last.toString(),
      'https://schedule.kpi.ua/sessions?groupId=8005',
    );
    expect(
      exams.map((e) => (e.id, e.date.month, e.date.day, e.time, e.type)),
      unorderedEquals([
        (_id1, 12, 14, '08:30', 'Залік'),
        (_id2, 1, 4, '10:25', 'Екзамен'),
      ]),
    );
    final byId = {for (final e in exams) e.id: e};
    expect(byId[_id1]!.lecturerName, "О'Тест");
    expect(byId[_id2]!.room, '1-120');
  });

  test('no exams yet is an empty list, an unread card is a failure', () {
    expect(
      KpiSitePage.exams(
        '<h1>Ще немає актуального розкладу сесії для групи</h1>',
      ),
      isEmpty,
    );
    expect(KpiSitePage.exams('<h1>Виберіть групу зі списку</h1>'), isNull);
    expect(KpiSitePage.exams(_examsPage(secondDay: '4 Smarch')), isNull);
    expect(KpiSitePage.exams(_examsPage().replaceFirst('10:25', '')), isNull);
  });

  test('group names lose the faculty that the site adds', () async {
    site((_) => _lessonsPage('8006'));
    final all = await kpi.fetchAvailableGroups(forceRefresh: true);
    final byId = {for (final g in all) g.groupId: g};
    expect(byId['77']!.groupCode, 'ТТ-11');
    expect(byId['77']!.faculty, 'ФФ');
    expect(byId['78']!.groupCode, 'ТТ-12 (заочна)');
  });

  test('one page answers for the lessons and the week number', () async {
    final s = await SettingsService().getSettings();
    await SettingsService().saveSettings(
      s.copyWith(groupId: '8007', groupCode: 'ТТ-13'),
    );
    for (final week in [1, 2]) {
      site((_) => _lessonsPage('8007', week: week));
      await Future.wait([
        kpi.fetchSchedule(groupId: '8007', forceRefresh: true),
        kpi.fetchCurrentWeekNumber(forceRefresh: true),
      ]);
      expect(kpi.getCurrentWeekNumber(), week);
      expect(asked.where((u) => u.host == KpiSitePage.host), hasLength(1));
    }
  });
}
