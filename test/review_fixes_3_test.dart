import 'package:daily_tracker_app/core/localization/app_strings.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/core/utils/time_format.dart';
import 'package:daily_tracker_app/data/services/google_calendar_service.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Ukrainian "days" word forms', () {
    expect(ukDaysWord(1), 'день');
    expect(ukDaysWord(21), 'день');
    expect(ukDaysWord(11), 'днів');
    expect(ukDaysWord(2), 'дні');
    expect(ukDaysWord(4), 'дні');
    expect(ukDaysWord(22), 'дні');
    expect(ukDaysWord(12), 'днів');
    expect(ukDaysWord(14), 'днів');
    expect(ukDaysWord(0), 'днів');
    expect(ukDaysWord(5), 'днів');
    expect(ukDaysWord(25), 'днів');
  });

  test('slot over midnight is "now" on both sides of midnight', () {
    final a = parseHhmm('23:00')!, b = parseHhmm('01:00')!;
    expect(isNowInSlot(parseHhmm('23:30')!, a, b), isTrue);
    expect(isNowInSlot(parseHhmm('00:30')!, a, b), isTrue);
    expect(isNowInSlot(parseHhmm('02:00')!, a, b), isFalse);
    expect(isNowInSlot(parseHhmm('10:00')!, 600, 660), isTrue);
    expect(isNowInSlot(600, 600, 600), isFalse);
  });

  test('normalizeHhmm rejects times out of range', () {
    expect(normalizeHhmm('8'), '08:00');
    expect(normalizeHhmm('8:5'), '08:05');
    expect(normalizeHhmm('25:99'), '00:00');
    expect(normalizeHhmm('ab:cd'), '00:00');
    expect(normalizeHhmm('99'), '00:00');
  });

  test('habit alias chains resolve to the last habit', () {
    expect(HabitsStorageService.resolveAlias({'x': 't', 't': 'w'}, 'x'), 'w');
    expect(HabitsStorageService.resolveAlias({'x': 't'}, 'y'), isNull);
    // A loop stops instead of running forever.
    expect(HabitsStorageService.resolveAlias({'a': 'b', 'b': 'a'}, 'a'),
        isNotNull);
  });

  test('Google event ids are stable and valid base32hex', () {
    final id = GoogleCalendarService.restEventIdFor('slot', 'slot_1');
    expect(id, GoogleCalendarService.restEventIdFor('slot', 'slot_1'));
    expect(id, isNot(GoogleCalendarService.restEventIdFor('slot', 'slot_2')));
    expect(RegExp(r'^[a-v0-9]{5,1024}$').hasMatch(id), isTrue);
  });

  test('a plan item with a broken date uses the logical day', () {
    LogicalDateHelper.clock = () => DateTime(2026, 11, 12, 2); // 02:00
    addTearDown(() => LogicalDateHelper.clock = DateTime.now);
    expect(GoogleCalendarService.slotDate('2026-11-20'), DateTime(2026, 11, 20));
    // Before 05:00 the logical day is still the 11th.
    expect(GoogleCalendarService.slotDate(''), DateTime(2026, 11, 11));
    expect(GoogleCalendarService.slotDate('2026-11'), DateTime(2026, 11, 11));
  });

  test('January weeks count from the autumn semester', () {
    // Autumn 2026 starts Monday 31 Aug 2026 (week of 1 Sep).
    final w1 = KpiScheduleService.semesterWeekNumber(DateTime(2027, 1, 11));
    final w2 = KpiScheduleService.semesterWeekNumber(DateTime(2027, 1, 18));
    expect({w1, w2}, {1, 2});
  });
}
