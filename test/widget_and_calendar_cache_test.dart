import 'package:flutter_test/flutter_test.dart';
import 'package:daily_tracker_app/data/services/android_widget_service.dart';
import 'package:daily_tracker_app/domain/models/google_calendar_event_item.dart';

void main() {
  test('slot colour hex to ARGB', () {
    expect(AndroidWidgetService.slotColor('#4F6BFF'), 0xFF4F6BFF);
    expect(AndroidWidgetService.slotColor('8EA2F7'), 0xFF8EA2F7);
    expect(AndroidWidgetService.slotColor('bad'), 0);
  });

  test('calendar event survives the device cache', () {
    final e = GoogleCalendarEventItem(
      id: 'x1',
      summary: 'Зустріч',
      start: DateTime(2026, 11, 24, 15),
      end: DateTime(2026, 11, 24, 16),
      calendarId: 'primary',
      colorValue: 0xFF33B679,
      colorId: '2',
      attendees: const ['a@b.c'],
      reminders: const [10],
    );
    final back = GoogleCalendarEventItem.fromCacheJson(e.toCacheJson());
    expect(back.id, 'x1');
    expect(back.start, e.start);
    expect(back.colorId, '2');
    expect(back.colorValue, 0xFF33B679);
    expect(back.attendees, ['a@b.c']);
    expect(back.reminders, [10]);
  });

  test('extra plan colours map to Google colours', () {
    expect(GoogleCalendarEventItem.planColorValue('x1'), 0xFFEC407A);
    expect(GoogleCalendarEventItem.googleColorIdFor('x1'), '4');
    expect(GoogleCalendarEventItem.googleColorIdFor('7'), '7');
    expect(GoogleCalendarEventItem.googleColorIdFor(null), isNull);
    for (final e in GoogleCalendarEventItem.extraPlanColors.values) {
      expect(GoogleCalendarEventItem.googleEventColors.containsKey(e.$2), isTrue);
    }
  });
}
