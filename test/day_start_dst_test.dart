import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/alarm_service.dart';
import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Day edges. CI runs this file in UTC and in Europe/Kyiv, where 29 March has
/// no 03:00-03:59 and 25 October has it twice.
void main() {
  String day(DateTime t) =>
      LogicalDateHelper.formatKey(LogicalDateHelper.getLogicalDate(t));

  tearDown(() {
    LogicalDateHelper.dayStartHour = 5;
    LogicalDateHelper.dayStartMinute = 0;
  });

  for (final start in [3, 4, 5]) {
    for (final date in [DateTime(2026, 3, 29), DateTime(2026, 10, 25)]) {
      test('day start $start:00 on ${LogicalDateHelper.formatKey(date)}', () {
        LogicalDateHelper.dayStartHour = start;
        final key = LogicalDateHelper.formatKey(date);
        final from = LogicalDateHelper.getDayStartTime(date);
        expect(day(from), key);
        expect(day(DateTime(date.year, date.month, date.day, 2, 59)),
            LogicalDateHelper.formatKey(LogicalDateHelper.addDays(date, -1)));
        expect(day(DateTime(date.year, date.month, date.day, 23, 59)), key);
        // Every minute until the next start belongs to one of two days, in
        // order.
        var last = day(from);
        final end = LogicalDateHelper.getDayStartTime(
            LogicalDateHelper.addDays(date, 1));
        for (var t = from; t.isBefore(end); t = t.add(const Duration(minutes: 1))) {
          expect(day(t), last, reason: '$t');
          last = day(t);
        }
        expect(day(end),
            LogicalDateHelper.formatKey(LogicalDateHelper.addDays(date, 1)));
      });
    }
  }

  test('a day start with minutes', () {
    LogicalDateHelper.dayStartHour = 6;
    LogicalDateHelper.dayStartMinute = 30;
    expect(LogicalDateHelper.isBeforeDayStart(6, 29), isTrue);
    expect(LogicalDateHelper.isBeforeDayStart(6, 30), isFalse);
    expect(day(DateTime(2026, 1, 1, 6, 29)), '2025-12-31');
  });

  test('days between and Mondays over a clock change', () {
    expect(
        LogicalDateHelper.daysBetween(
            DateTime(2026, 3, 28), DateTime(2026, 3, 30)),
        2);
    expect(LogicalDateHelper.mondayOf(DateTime(2026, 3, 29)),
        DateTime(2026, 3, 23));
    expect(LogicalDateHelper.mondayOf(DateTime(2027, 1, 1)),
        DateTime(2026, 12, 28));
  });

  test('goal reminders: exact time, year end, clock change', () {
    final f = AlarmService.goalReminderTimes;
    // At 07:30 sharp the next one is planned.
    expect(f(DateTime(2026, 11, 22, 7, 30)).week, DateTime(2026, 11, 29, 7, 30));
    expect(f(DateTime(2026, 11, 22, 7, 29)).week, DateTime(2026, 11, 22, 7, 30));
    expect(f(DateTime(2026, 12, 1, 7, 30)).month, DateTime(2027, 1, 1, 7, 30));
    expect(f(DateTime(2026, 12, 31, 23)).month, DateTime(2027, 1, 1, 7, 30));
    expect(f(DateTime(2026, 12, 31, 23)).week, DateTime(2027, 1, 3, 7, 30));
    expect(f(DateTime(2026, 3, 28, 12)).week, DateTime(2026, 3, 29, 7, 30));
    expect(f(DateTime(2026, 10, 24, 12)).week, DateTime(2026, 10, 25, 7, 30));
    expect(f(DateTime(2026, 11, 23, 3)).week, DateTime(2026, 11, 29, 7, 30));
  });

  test('deadline reminder: 10:00 the day before, late ones at once', () {
    final f = AlarmService.deadlineReminderTime;
    expect(f(DateTime(2026, 12, 5, 23, 59)), DateTime(2026, 12, 4, 10));
    expect(f(DateTime(2027, 1, 1, 23, 59)), DateTime(2026, 12, 31, 10));
    // The day before has 23 or 25 hours in Kyiv.
    expect(f(DateTime(2026, 3, 30, 23, 59)), DateTime(2026, 3, 29, 10));
    expect(f(DateTime(2026, 10, 26, 8)), DateTime(2026, 10, 25, 10));

    final near = AlarmService.deadlineIsNear;
    final now = DateTime(2026, 12, 3, 12);
    expect(near(DateTime(2026, 12, 4, 23, 59), now), isTrue);
    expect(near(DateTime(2026, 12, 5, 0, 0), now), isFalse);
    expect(near(DateTime(2026, 12, 3, 11), now), isFalse);
  });

  test('academic weeks change on Monday and never repeat', () {
    const f = KpiScheduleService.semesterWeekNumber;
    expect(f(DateTime(2026, 9, 1)), 1);
    expect(f(DateTime(2026, 9, 7)), 2);
    // 9 February 2026 is a Monday.
    expect(f(DateTime(2026, 2, 9)), 1);
    expect(f(DateTime(2026, 2, 8)), 2);
    for (final sunday in [
      DateTime(2026, 11, 29),
      DateTime(2026, 12, 27),
      DateTime(2027, 1, 3),
      DateTime(2026, 3, 29),
    ]) {
      final monday = LogicalDateHelper.addDays(sunday, 1);
      expect(f(sunday), f(LogicalDateHelper.mondayOf(sunday)));
      expect(f(monday), isNot(f(sunday)), reason: '$monday');
    }
  });
}
