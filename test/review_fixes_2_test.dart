import 'package:daily_tracker_app/core/utils/time_format.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseHhmm range', () {
    test('accepts valid times and end of day', () {
      expect(parseHhmm('0:00'), 0);
      expect(parseHhmm('23:59'), 1439);
      expect(parseHhmm('24:00'), 1440);
    });
    test('rejects out-of-range parts', () {
      expect(parseHhmm('25:00'), isNull);
      expect(parseHhmm('24:01'), isNull);
      expect(parseHhmm('10:60'), isNull);
      expect(parseHhmm('-1:30'), isNull);
    });
  });

  group('tolerant fromMap', () {
    test('TaskItem keeps a task with a broken time and a double number', () {
      final t = TaskItem.fromMap({
        'id': 'a',
        'title': 'A',
        'logical_date': '2026-11-29',
        'updated_at': 'not a date',
        'deadline': 'bad',
        'duration_minutes': 45.0,
        'alarm_id': '12',
      });
      expect(t.updatedAt.millisecondsSinceEpoch, 0);
      expect(t.deadline, isNull);
      expect(t.durationMinutes, 45);
      expect(t.alarmId, 12);
    });

    test('TaskItem without an id still fails (the list skips it)', () {
      expect(() => TaskItem.fromMap({'title': 'x', 'logical_date': 'd'}),
          throwsA(anything));
    });

    test('HabitLogRecord keeps a done day with a broken time', () {
      final r = HabitLogRecord.fromMap({
        'id': 'l1',
        'habit_id': 'h1',
        'logical_date': '2026-11-29',
        'completed_count': 2.0,
        'completed_at': 'garbage',
      });
      expect(r.id, 'l1');
      expect(r.logicalDate, '2026-11-29');
    });

    test('KpiLesson accepts week as a double', () {
      final l = KpiLesson.fromMap({
        'id': '1',
        'name': 'Math',
        'type': 'lec',
        'time': '08:30',
        'end_time': '10:05',
        'week': 2.0,
        'day': 'Mon',
      });
      expect(l.week, 2);
    });
  });
}
