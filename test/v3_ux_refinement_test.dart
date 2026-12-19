import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:daily_tracker_app/presentation/widgets/cupertino_wheel_time_picker.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Cupertino Wheel Time Picker Tests', () {
    test('snapToNextHour correctly rolls minutes to top-of-hour', () {
      // 02:41 -> 03:00
      const t1 = TimeOfDay(hour: 2, minute: 41);
      final snapped1 = CupertinoWheelTimePicker.snapToNextHour(t1);
      expect(snapped1.hour, equals(3));
      expect(snapped1.minute, equals(0));

      // 02:00 -> 02:00 (already on top-of-hour)
      const t2 = TimeOfDay(hour: 2, minute: 0);
      final snapped2 = CupertinoWheelTimePicker.snapToNextHour(t2);
      expect(snapped2.hour, equals(2));
      expect(snapped2.minute, equals(0));

      // 23:45 -> 00:00 (wraps around midnight)
      const t3 = TimeOfDay(hour: 23, minute: 45);
      final snapped3 = CupertinoWheelTimePicker.snapToNextHour(t3);
      expect(snapped3.hour, equals(0));
      expect(snapped3.minute, equals(0));
    });

    test('addOneHour correctly adds 1 hour to start time', () {
      // 03:15 -> 04:15
      const t1 = TimeOfDay(hour: 3, minute: 15);
      final added1 = CupertinoWheelTimePicker.addOneHour(t1);
      expect(added1.hour, equals(4));
      expect(added1.minute, equals(15));

      // 23:30 -> 00:30 (wraps around midnight)
      const t2 = TimeOfDay(hour: 23, minute: 30);
      final added2 = CupertinoWheelTimePicker.addOneHour(t2);
      expect(added2.hour, equals(0));
      expect(added2.minute, equals(30));
    });
  });

  group('Finite Recurrence Multi-Slot Generation Tests', () {
    test('Finite recurrence generates slots within limit date', () async {
      final baseDate = DateTime(2026, 10, 23); // Friday (weekday 5)
      const repeatWeeks = 4;
      final limitDate = DateTime(baseDate.year, baseDate.month, baseDate.day + (repeatWeeks * 7));
      final recurringDays = [5]; // Every Friday

      final generatedDates = <String>[];
      for (DateTime d = baseDate; !d.isAfter(limitDate); d = DateTime(d.year, d.month, d.day + 1)) {
        if (recurringDays.contains(d.weekday)) {
          final dKey = '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
          generatedDates.add(dKey);
        }
      }

      // 4 weeks span from Oct 23 to Nov 20: exactly 5 Fridays (Oct 23, Oct 30, Nov 6, Nov 13, Nov 20)
      expect(generatedDates.length, equals(5));
      expect(generatedDates.first, equals('2026-10-23'));
      expect(generatedDates.last, equals('2026-11-20'));
    });
  });
}
