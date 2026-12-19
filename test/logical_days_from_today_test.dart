import 'package:flutter_test/flutter_test.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';

void main() {
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  test('before 05:00 today is still the previous date', () {
    LogicalDateHelper.clock = () => DateTime(2026, 11, 23, 1, 30);
    expect(LogicalDateHelper.daysFromToday(DateTime(2026, 11, 22, 23, 59)), 0);
    expect(LogicalDateHelper.daysFromToday(DateTime(2026, 11, 23, 10)), 1);
    expect(LogicalDateHelper.daysFromToday(DateTime(2026, 11, 21)), -1);
  });

  test('after 05:00 counts from the calendar date', () {
    LogicalDateHelper.clock = () => DateTime(2026, 11, 23, 5, 1);
    expect(LogicalDateHelper.daysFromToday(DateTime(2026, 11, 23, 10)), 0);
    expect(LogicalDateHelper.daysFromToday(DateTime(2026, 11, 22, 23)), -1);
  });

  test('month and DST borders count whole days', () {
    LogicalDateHelper.clock = () => DateTime(2026, 3, 28, 12);
    expect(LogicalDateHelper.daysFromToday(DateTime(2026, 3, 30)), 2);
    expect(LogicalDateHelper.daysFromToday(DateTime(2026, 4, 1)), 4);
  });
}
