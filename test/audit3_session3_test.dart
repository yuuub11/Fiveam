import 'package:flutter_test/flutter_test.dart';
import 'package:daily_tracker_app/data/services/alarm_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';

void main() {
  group('a tapped reminder opens its tab', () {
    test('habit, KPI homework and the rest', () {
      expect(AlarmService.tabForAlarmId(AlarmService.habitIdBase + 5), 2);
      expect(
          AlarmService.tabForAlarmId(AlarmService.kpiTaskDeadlineIdBase + 5), 1);
      expect(
          AlarmService.tabForAlarmId(AlarmService.planDeadlineIdBase + 5), 0);
      // Plan items (slot ids) and the goal reminders.
      expect(AlarmService.tabForAlarmId(10000123), 0);
      expect(AlarmService.tabForAlarmId(890001), 0);
      // The last id of each range still belongs to it.
      expect(
          AlarmService.tabForAlarmId(
              AlarmService.habitIdBase + AlarmService.deadlineIdSpan - 1),
          2);
    });

    test('payloads', () {
      expect(
          AlarmService.tabForPayload(
              'notification_payload_${AlarmService.habitIdBase + 1}'),
          2);
      expect(AlarmService.tabForPayload(null), isNull);
      expect(AlarmService.tabForPayload('other'), isNull);
      expect(AlarmService.tabForPayload('notification_payload_x'), isNull);
    });
  });

  group('plan items notify only without a calendar', () {
    ScheduleSlotItem slot({bool done = false, bool alarm = true}) =>
        ScheduleSlotItem(
          id: 's',
          logicalDate: '2026-11-20',
          startTime: '10:00',
          endTime: '11:00',
          title: 'x',
          category: 'c',
          iconCodePoint: 1,
          colorHex: '#000000',
          isDone: done,
          alarmEnabled: alarm,
        );

    test('no calendar: the app notifies', () {
      expect(
          TasksStorageService.slotNotifiesHere(slot(), '2026-12-01',
              calendarSync: false),
          isTrue);
    });

    test('calendar on: the calendar reminds, the app does not', () {
      expect(
          TasksStorageService.slotNotifiesHere(slot(), '2026-12-01',
              calendarSync: true),
          isFalse);
    });

    test('done, switched off or past the horizon: no notification', () {
      expect(
          TasksStorageService.slotNotifiesHere(slot(done: true), '2026-12-01',
              calendarSync: false),
          isFalse);
      expect(
          TasksStorageService.slotNotifiesHere(slot(alarm: false), '2026-12-01',
              calendarSync: false),
          isFalse);
      expect(
          TasksStorageService.slotNotifiesHere(slot(), '2026-11-19',
              calendarSync: false),
          isFalse);
    });
  });
}
