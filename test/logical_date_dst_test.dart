import 'package:flutter_test/flutter_test.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';

void main() {
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  test('addDays moves whole calendar days, across month and year ends', () {
    expect(LogicalDateHelper.addDays(DateTime(2026, 10, 25), 1),
        DateTime(2026, 10, 26));
    expect(LogicalDateHelper.addDays(DateTime(2026, 3, 30), -1),
        DateTime(2026, 3, 29));
    expect(LogicalDateHelper.addDays(DateTime(2026, 12, 31), 1),
        DateTime(2027, 1, 1));
    expect(LogicalDateHelper.addDays(DateTime(2026, 3, 1), -1),
        DateTime(2026, 2, 28));
  });

  test('tomorrow on a daylight-saving end day is the next date', () {
    // 25 Oct 2026: clocks go back in Ukraine; that day has 25 hours.
    LogicalDateHelper.clock = () => DateTime(2026, 10, 25, 12);
    expect(LogicalDateHelper.formatKey(LogicalDateHelper.nextLogicalDate()),
        '2026-10-26');
  });

  test('before 05:00 the logical day is still yesterday', () {
    LogicalDateHelper.clock = () => DateTime(2026, 11, 18, 2, 30);
    expect(LogicalDateHelper.formatKey(LogicalDateHelper.currentLogicalDate()),
        '2026-11-17');
  });
}
