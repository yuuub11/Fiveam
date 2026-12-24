import 'dart:convert';
import 'dart:io';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/alarm_service.dart';
import 'package:daily_tracker_app/data/services/google_calendar_rest.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('habit reminders keep to the planned days', () {
    test('weekdays of the calendar for a logical day', () {
      expect(reminderWeekdays([4, 2], 19, 0), [2, 4]);
      // 01:00 of Tuesday and Sunday is on Wednesday and Monday.
      expect(reminderWeekdays([2, 7], 1, 0), [1, 3]);
      expect(reminderWeekdays([1, 2, 3, 4, 5, 6, 7], 19, 0), isEmpty);
      expect(reminderWeekdays(const [], 19, 0), isEmpty);
      expect(reminderWeekdays([0, 9], 19, 0), isEmpty);
    });

    test('the next one skips the other days', () {
      // Thursday 24 December 2026.
      final thu = DateTime(2026, 12, 24, 19);
      expect(
          nextHabitReminder(thu, thu, 19 * 60, days: [2, 4]),
          DateTime(2026, 12, 29, 19));
      expect(nextHabitReminder(thu, thu, 19 * 60), DateTime(2026, 12, 25, 19));
      // One day a week, over the clock change of 28 March 2027.
      final sun = DateTime(2027, 3, 21, 3, 30);
      expect(nextHabitReminder(sun, sun, 9 * 60, days: [7]),
          DateTime(2027, 3, 28, 9));
    });

    test('a move to another time zone keeps the days', () async {
      final wall = DateTime(2026, 12, 24, 9);
      SharedPreferences.setMockInitialValues({
        'alarm_at_7': wall.millisecondsSinceEpoch - 3600000,
        alarmWallKey(7): wall.toIso8601String(),
        'alarm_is_habit_7': true,
        'alarm_hm_7': 9 * 60,
        'alarm_days_7': ['4'],
      });
      DateTime? next;
      await moveAlarmsToZone(await SharedPreferences.getInstance(),
          now: DateTime(2026, 12, 24, 10), plan: (at, _) async {
        next = at;
        return true;
      }, cancel: (_) async {});
      expect(next, DateTime(2026, 12, 31, 9));
    });
  });

  test('a plan item may end after midnight, not before its start', () {
    bool ok(String a, String b) => LogicalDateHelper.endsLater(a, b);
    expect(ok('23:00', '01:00'), isTrue);
    expect(ok('23:00', '05:00'), isTrue);
    expect(ok('10:00', '11:00'), isTrue);
    expect(ok('10:00', '09:00'), isFalse);
    expect(ok('10:00', '10:00'), isFalse);
    expect(ok('04:00', '06:00'), isFalse);
  });

  group('an exam event made by the phone is found', () {
    tearDown(GoogleCalendarRest.resetForTest);
    final start = DateTime(2027, 1, 15, 10);

    Future<String?> find(List<Map<String, Object>> items) {
      GoogleCalendarRest.useClientForTest(
        MockClient((r) async {
          expect(r.url.queryParameters['timeMin'],
              start.toUtc().toIso8601String());
          return http.Response.bytes(
              utf8.encode(jsonEncode({'items': items})), 200,
              headers: {'content-type': 'application/json; charset=utf-8'});
        }),
        token: (_) async => 't',
      );
      return GoogleCalendarRest().findAt(
          token: 't', start: start, mine: (title) => title == 'Екзамен: Фізика');
    }

    Map<String, Object> event(String id, String title, DateTime at) => {
          'id': id,
          'summary': title,
          'start': {'dateTime': at.toUtc().toIso8601String()},
        };

    test('by its title and start', () async {
      expect(
          await find([
            event('other', 'Кава', start),
            event('early', 'Екзамен: Фізика',
                start.subtract(const Duration(hours: 1))),
            event('mine', 'Екзамен: Фізика', start),
          ]),
          'mine');
    });

    test('nothing found gives null', () async {
      expect(await find([event('other', 'Кава', start)]), isNull);
    });
  });

  test('web files without a hash in the name are always checked again', () {
    final headers = File('web/_headers').readAsStringSync().replaceAll('\r', '');
    for (final path in ['/assets/*', '/canvaskit/*']) {
      expect(headers, contains('$path\n  Cache-Control: no-cache'));
    }
  });
}
