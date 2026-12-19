import 'package:daily_tracker_app/core/utils/error_log.dart';
import 'package:daily_tracker_app/core/utils/json_list.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/core/utils/server_clock.dart';
import 'package:daily_tracker_app/domain/models/google_calendar_event_item.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('HP-DATA-001: SubjectTask & TaskItem fromMap', () {
    test('SubjectTask.fromMap without created_at/updated_at uses deterministic epoch-0 UTC', () {
      final raw = <String, dynamic>{
        'id': 'st_1',
        'subject_name': 'Math',
        'title': 'Lab 1',
        'due_date': '2026-12-20T12:00:00.000',
        'status': 'inProgress',
      };
      final a = SubjectTask.fromMap(raw);
      final b = SubjectTask.fromMap(raw);

      expect(a.createdAt, DateTime.fromMillisecondsSinceEpoch(0, isUtc: true));
      expect(a.updatedAt, DateTime.fromMillisecondsSinceEpoch(0, isUtc: true));
      expect(a.status, SubjectTaskStatus.inProgress);
      expect(a.toMap(), equals(b.toMap()));
    });

    test('SubjectTask.fromMap maps all status variants and defaults unknown to notStarted', () {
      SubjectTask parseWith(Object? status) => SubjectTask.fromMap({
            'id': 'st_s',
            'subject_name': 'Subj',
            'title': 'T',
            'due_date': '2026-12-20T12:00:00.000',
            'status': status,
          });

      expect(parseWith('notStarted').status, SubjectTaskStatus.notStarted);
      expect(parseWith('inProgress').status, SubjectTaskStatus.inProgress);
      expect(parseWith('completed').status, SubjectTaskStatus.completed);
      expect(parseWith('bogus').status, SubjectTaskStatus.notStarted);
      expect(parseWith(null).status, SubjectTaskStatus.notStarted);
    });

    test('TaskItem.fromMap maps all priority variants and defaults unknown to medium', () {
      TaskItem parseWith(Object? priority) => TaskItem.fromMap({
            'id': 't_1',
            'title': 'Task',
            'logical_date': '2026-12-10',
            'priority': priority,
          });

      expect(parseWith('low').priority, PriorityLevel.low);
      expect(parseWith('medium').priority, PriorityLevel.medium);
      expect(parseWith('high').priority, PriorityLevel.high);
      expect(parseWith('urgent').priority, PriorityLevel.urgent);
      expect(parseWith('unknown').priority, PriorityLevel.medium);
      expect(parseWith(null).priority, PriorityLevel.medium);
    });
  });

  group('HP-PERF-002: decodeEach zero-copy & resilience', () {
    test('decodes Map<String, dynamic> and Map<dynamic, dynamic> and skips bad entries', () {
      final skips = <Object>[];
      final mapDynamic = <dynamic, dynamic>{'id': 'b', 'habit_id': 'h2', 'logical_date': '2026-12-10'};
      final input = <Object?>[
        <String, dynamic>{'id': 'a', 'habit_id': 'h1', 'logical_date': '2026-12-10'},
        mapDynamic,
        'not_a_map',
        <String, dynamic>{'id': 123}, // throws in HabitLog.fromMap
      ];

      final logs = decodeEach(input, HabitLog.fromMap, onSkip: skips.add);
      expect(logs.length, 2);
      expect(logs[0].id, 'a');
      expect(logs[1].id, 'b');
      expect(skips.length, 2);
    });
  });

  group('HP-PERF-003: GoogleCalendarEventItem.planColorIds', () {
    test('planColorIds is unmodifiable and contains Google + extra ids', () {
      final ids = GoogleCalendarEventItem.planColorIds;
      expect(ids.length, 19);
      expect(ids.first, '1');
      expect(ids.last, 'x8');
      expect(() => ids.add('x99'), throwsUnsupportedError);
    });
  });

  group('HP-RUN-001: ErrorLog', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      ErrorLog.clearForTest();
    });

    test('records, deduplicates, and caps entries safely', () {
      for (var i = 0; i < ErrorLog.maxEntries + 5; i++) {
        ErrorLog.record(StateError('err $i'), StackTrace.fromString('package:daily_tracker_app/main.dart:$i'));
      }
      expect(ErrorLog.entries.length, ErrorLog.maxEntries);

      // Same error type + frame deduplicates to top.
      ErrorLog.record(StateError('dup'), StackTrace.fromString('package:daily_tracker_app/main.dart:1'));
      expect(ErrorLog.entries.length, ErrorLog.maxEntries);
      expect(ErrorLog.entries.first, contains('StateError at lib/main.dart:1'));
    });
  });

  group('Core utilities: LogicalDateHelper & ServerClock', () {
    test('LogicalDateHelper respects 05:00 day boundary and compareTimes', () {
      final before5 = DateTime(2026, 12, 10, 4, 59);
      final at5 = DateTime(2026, 12, 10, 5, 0);
      expect(LogicalDateHelper.formatKey(LogicalDateHelper.getLogicalDate(before5)), '2026-12-09');
      expect(LogicalDateHelper.formatKey(LogicalDateHelper.getLogicalDate(at5)), '2026-12-10');
      expect(LogicalDateHelper.compareTimes('23:00', '01:00'), lessThan(0));
      expect(LogicalDateHelper.parseStrict('2026-02-30'), isNull);
    });

    test('ServerClock observe updates offset within bounds', () async {
      SharedPreferences.setMockInitialValues({});
      ServerClock.resetForTest();
      final sent = DateTime.utc(2026, 12, 10, 10, 0, 0);
      final received = DateTime.utc(2026, 12, 10, 10, 0, 0, 200);
      final server = DateTime.utc(2026, 12, 10, 12, 0, 0, 100);

      final changed = await ServerClock.observe(
        serverTime: server,
        sentAt: sent,
        receivedAt: received,
      );
      expect(changed, isTrue);
      expect(ServerClock.offset, const Duration(hours: 2));
    });
  });
}
