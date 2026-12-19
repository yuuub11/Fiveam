import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() {
    LogicalDateHelper.clock = DateTime.now;
    LogicalDateHelper.dayStartHour = 5;
    LogicalDateHelper.dayStartMinute = 0;
  });

  test('the calendar date changes at 00:00, the logical date at day start',
      () {
    LogicalDateHelper.dayStartHour = 5;
    // Monday 7 December 2026, 01:00.
    LogicalDateHelper.clock = () => DateTime(2026, 12, 7, 1);
    expect(LogicalDateHelper.currentCalendarDate(), DateTime(2026, 12, 7));
    expect(LogicalDateHelper.currentLogicalDate(), DateTime(2026, 12, 6));
  });

  test('classes: at Monday 01:00 the week is already the new one', () {
    LogicalDateHelper.dayStartHour = 5;
    LogicalDateHelper.clock = () => DateTime(2026, 12, 7, 1);
    final monday = KpiScheduleService.semesterWeekNumber(DateTime(2026, 12, 7));
    final sunday = KpiScheduleService.semesterWeekNumber(DateTime(2026, 12, 6));
    expect(monday, isNot(sunday));
    expect(KpiScheduleService().getCurrentWeekNumber(), monday);
  });
}
