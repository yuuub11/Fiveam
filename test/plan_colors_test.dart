import 'package:daily_tracker_app/domain/models/google_calendar_event_item.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Plan colours: one table for every picker', () {
    test('every colour id has a value, a name and a Google id', () {
      final ids = GoogleCalendarEventItem.planColorIds;
      expect(ids.length, 19);
      expect(ids.toSet().length, ids.length);
      for (final id in ids) {
        expect(GoogleCalendarEventItem.planColorValue(id), isNotNull,
            reason: id);
        expect(GoogleCalendarEventItem.planColorNames[id], isNotNull,
            reason: id);
        expect(
            GoogleCalendarEventItem.googleEventColors
                .containsKey(GoogleCalendarEventItem.googleColorIdFor(id)),
            isTrue,
            reason: id);
      }
    });

    test('the names table has no ids without a colour', () {
      expect(GoogleCalendarEventItem.planColorNames.keys.toSet(),
          GoogleCalendarEventItem.planColorIds.toSet());
    });

    test('Google ids come first, in Google order', () {
      expect(GoogleCalendarEventItem.planColorIds.take(11).toList(),
          [for (var i = 1; i <= 11; i++) '$i']);
    });
  });
}
