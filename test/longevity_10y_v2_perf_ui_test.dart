import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/habit_score.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('HabitScore integer-day optimization', () {
    test('daily habit 10y range computes accurately and fast', () {
      final doneKeys = <String>{};
      final start = DateTime(2016, 1, 1);
      for (var i = 0; i < 3650; i += 2) {
        doneKeys.add(LogicalDateHelper.formatKey(start.add(Duration(days: i))));
      }
      final sw = Stopwatch()..start();
      final score = HabitScore.of(
        repeatType: 'Daily',
        frequency: 1,
        activeDays: const [1, 2, 3, 4, 5, 6, 7],
        doneKeys: doneKeys,
        from: DateTime(2016, 1, 1),
        to: DateTime(2025, 12, 31),
        today: DateTime(2026, 1, 1),
        created: DateTime(2016, 1, 1),
      );
      sw.stop();

      expect(score.done, 1825);
      expect(score.possible, 3653);
      // Only a hang fails here; the time limits are in test/stress.
      expect(sw.elapsedMilliseconds, lessThan(5000));
    });

    test('weekly habit respects frequency cap per ISO week', () {
      final doneKeys = {
        '2026-11-02', // Mon
        '2026-11-03', // Tue
        '2026-11-04', // Wed
        '2026-11-05', // Thu
      };
      final score = HabitScore.of(
        repeatType: 'Weekly',
        frequency: 3,
        activeDays: const [1, 2, 3, 4, 5, 6, 7],
        doneKeys: doneKeys,
        from: DateTime(2026, 11, 2),
        to: DateTime(2026, 11, 8),
        today: DateTime(2026, 11, 10),
        created: DateTime(2026, 11, 1),
      );
      expect(score.done, 3);
      expect(score.possible, 3);
    });
  });
}
