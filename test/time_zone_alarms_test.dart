import 'package:daily_tracker_app/data/services/alarm_service.dart';
import 'package:daily_tracker_app/data/services/deep_work_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('reminders keep their clock time in a new time zone', () async {
    final now = DateTime(2026, 12, 7, 12);
    int ms(DateTime t) => t.millisecondsSinceEpoch;
    // Planned two hours to the west: 14:00 there is 16:00 here.
    Map<String, Object> alarm(int id, DateTime wall, {bool habit = false}) => {
          'alarm_at_$id': ms(wall.add(const Duration(hours: 2))),
          'alarm_wall_$id': wall.toIso8601String(),
          'alarm_title_$id': 't',
          'alarm_is_habit_$id': habit,
          if (habit) 'alarm_hm_$id': wall.hour * 60 + wall.minute,
        };
    SharedPreferences.setMockInitialValues({
      ...alarm(1, DateTime(2026, 12, 7, 14)),
      ...alarm(2, DateTime(2026, 12, 7, 11)), // over here
      ...alarm(3, DateTime(2026, 12, 7, 11), habit: true),
      // Already right, and one saved by an older version.
      'alarm_at_4': ms(DateTime(2026, 12, 7, 15)),
      'alarm_wall_4': DateTime(2026, 12, 7, 15).toIso8601String(),
      'alarm_at_5': ms(DateTime(2026, 12, 7, 15)),
    });
    final p = await SharedPreferences.getInstance();
    final planned = <int, DateTime>{};
    final dropped = <int>[];
    Future<void> run() => moveAlarmsToZone(p, now: now, plan: (at, id) async {
          planned[id] = at;
          return true;
        }, cancel: (id) async => dropped.add(id));
    await run();
    expect(planned, {
      1: DateTime(2026, 12, 7, 14),
      3: DateTime(2026, 12, 8, 11),
    });
    expect(dropped, [2]);
    expect(p.getInt('alarm_at_1'), ms(DateTime(2026, 12, 7, 14)));
    expect(p.getInt('alarm_at_3'), ms(DateTime(2026, 12, 8, 11)));

    planned.clear();
    await run();
    expect(planned, isEmpty);
  });

  test('the battery question comes once', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await DeepWorkService().takeBatteryAsk(), isTrue);
    expect(await DeepWorkService().takeBatteryAsk(), isFalse);
  });
}
