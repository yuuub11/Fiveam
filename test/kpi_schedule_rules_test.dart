import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Rules that make the app match schedule.kpi.ua (group МА-62, Nov 2026).
void main() {
  final svc = KpiScheduleService();

  Map<String, dynamic> pair(String time, String name, String type,
          {String lecturer = 'Викладач', List<String> dates = const []}) =>
      {
        'lecturer': {'id': 'x', 'name': lecturer},
        'type': type,
        'time': time,
        'name': name,
        'location': null,
        'tag': 'prac',
        'dates': dates,
      };

  final json = {
    'groupCode': '6342',
    'scheduleFirstWeek': [
      {
        'day': 'Пн',
        'pairs': [
          pair('10:25:00', 'Вища математика', 'Прак',
              dates: ['2026-11-09', '2026-11-23', '2026-12-07']),
          pair('14:15:00', 'Вища математика', 'Прак'),
          // One-off pair on 14 September: gone from the site.
          pair('16:10:00', 'Вища математика', 'Прак', dates: ['2026-09-14']),
        ],
      },
    ],
    'scheduleSecondWeek': [
      {
        'day': 'Пн',
        'pairs': [
          pair('08:30:00', 'ТКМ', 'Прак'),
          // Lab only on 19 October: must not show in November.
          pair('14:15:00', 'Загальна фізика', 'Лаб',
              lecturer: 'А', dates: ['2026-10-19']),
          pair('14:15:00', 'Загальна фізика', 'Лаб',
              lecturer: 'Б', dates: ['2026-10-19']),
        ],
      },
      {
        'day': 'Вв',
        'pairs': [
          // Two subgroups, one weekly and one dated: stays weekly.
          pair('10:25:00', 'Інформатика', 'Прак', lecturer: 'А'),
          pair('10:25:00', 'Інформатика', 'Прак',
              lecturer: 'Б', dates: ['2026-09-01']),
        ],
      },
    ],
  };

  test('pairs whose dates are all past are hidden, like on the site', () {
    final parsed = svc.parseKpiJson(json);
    final active =
        KpiScheduleService.activeLessons(parsed, DateTime(2026, 11, 16));
    String key(l) => '${l.week} ${l.day} ${l.time.substring(0, 5)} ${l.name}';
    final keys = active.map(key).toSet();

    expect(keys, contains('1 Пн 10:25 Вища математика'));
    expect(keys, contains('1 Пн 14:15 Вища математика'));
    expect(keys, isNot(contains('1 Пн 16:10 Вища математика')));
    expect(keys, contains('2 Пн 08:30 ТКМ'));
    expect(keys.where((k) => k.startsWith('2 Пн 14:15')), isEmpty);
  });

  test('a weekly subgroup keeps the merged pair weekly', () {
    final parsed = svc.parseKpiJson(json);
    final info = parsed.firstWhere((l) => l.name == 'Інформатика');
    expect(info.dates, isEmpty);
    expect(info.lecturer, 'А / Б');
    final active =
        KpiScheduleService.activeLessons(parsed, DateTime(2026, 11, 16));
    expect(active.any((l) => l.name == 'Інформатика'), isTrue);
  });

  test('a dated pair shows while it still has a coming date', () {
    final parsed = svc.parseKpiJson(json);
    final onLastDay =
        KpiScheduleService.activeLessons(parsed, DateTime(2026, 12, 7));
    expect(onLastDay.any((l) => l.time.startsWith('10:25') && l.week == 1),
        isTrue);
    final after =
        KpiScheduleService.activeLessons(parsed, DateTime(2026, 12, 8));
    expect(after.any((l) => l.time.startsWith('10:25') && l.week == 1),
        isFalse);
  });

  test('session time comes from the date field, lecturer from its object', () {
    final exams = svc.parseExamsJson([
      {
        'id': 'f197f576',
        'date': '2026-12-14T08:30:00',
        'lecturerName': 'Іванюк Олена Володимирівна',
        'lecturer': {'id': 'abc', 'name': 'Іванюк Олена Володимирівна'},
        'room': null,
        'subject': 'Хімія (залік)',
        'type': 'Assessment',
      },
      {
        'id': 'e2',
        'date': '2026-12-20T10:25:00',
        'lecturerName': '',
        'lecturer': {'id': 'q', 'name': 'Костюк Дмитро'},
        'room': {'title': '1-120а'},
        'subject': 'Інформатика',
        'type': 'Exam',
      },
    ]);
    expect(exams, hasLength(2));
    expect(exams[0].time, '08:30');
    expect(exams[0].date, DateTime(2026, 12, 14, 8, 30));
    expect(exams[0].lecturerName, 'Іванюк Олена Володимирівна');
    expect(exams[0].type, 'Залік');
    expect(exams[1].time, '10:25');
    expect(exams[1].lecturerName, 'Костюк Дмитро');
    expect(exams[1].room, '1-120а');
    expect(exams[1].type, 'Екзамен');
  });
}
