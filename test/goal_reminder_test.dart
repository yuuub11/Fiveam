import 'package:flutter_test/flutter_test.dart';
import 'package:daily_tracker_app/data/services/alarm_service.dart';

void main() {
  test('weekly goal reminder: next Sunday 07:30', () {
    // Tue 17 Nov 2026 12:00 -> Sun 22 Nov 07:30.
    final t = AlarmService.goalReminderTimes(DateTime(2026, 11, 17, 12));
    expect(t.week, DateTime(2026, 11, 22, 7, 30));
    expect(t.week.weekday, DateTime.sunday);
  });

  test('on Sunday before 07:30 it is today, after it next week', () {
    expect(AlarmService.goalReminderTimes(DateTime(2026, 11, 22, 6)).week,
        DateTime(2026, 11, 22, 7, 30));
    expect(AlarmService.goalReminderTimes(DateTime(2026, 11, 22, 8)).week,
        DateTime(2026, 11, 29, 7, 30));
  });

  test('monthly goal reminder: the 1st at 07:30, across the year end', () {
    expect(AlarmService.goalReminderTimes(DateTime(2026, 12, 5)).month,
        DateTime(2027, 1, 1, 7, 30));
    expect(AlarmService.goalReminderTimes(DateTime(2026, 12, 1, 7)).month,
        DateTime(2026, 12, 1, 7, 30));
  });
}
