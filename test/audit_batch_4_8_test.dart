import 'dart:convert';

import 'package:daily_tracker_app/core/utils/json_list.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/google_calendar_service.dart';
import 'package:daily_tracker_app/data/services/sync_service.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

HabitLogRecord _log(String habitId, String day) =>
    HabitLogRecord(
      id: '${habitId}_$day',
      habitId: habitId,
      logicalDate: day,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('decodeEach', () {
    test('skips broken records and keeps the rest', () {
      final skipped = <Object>[];
      final out = decodeEach<int>(
        [
          {'v': 1},
          'not a map',
          {'v': 'bad'},
          {'v': 3},
        ],
        (m) => m['v'] as int,
        onSkip: skipped.add,
      );
      expect(out, [1, 3]);
      expect(skipped.length, 2);
    });

    test('non-list input gives an empty list', () {
      expect(decodeEach<int>({'a': 1}, (m) => 1), isEmpty);
      expect(decodeEach<int>(null, (m) => 1), isEmpty);
    });

    test('one bad subject task no longer empties the list', () {
      final good = SubjectTask(
        id: 't1',
        subjectName: 'Math',
        title: 'Lab 1',
        dueDate: DateTime(2026, 12, 1),
        createdAt: DateTime(2026, 11, 1),
      ).toMap();
      final out = decodeEach(
          [good, {...good, 'id': 't2', 'due_date': 'not a date'}],
          SubjectTask.fromMap);
      expect(out.map((t) => t.id), ['t1']);
    });
  });

  group('Done-days index follows every log change', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('save, remote add, remote delete', () async {
      final s = HabitsStorageService();
      // First init on empty storage does the one-time clean start; run it
      // before the test data goes in.
      await s.init();
      await s.saveAllLogs([_log('h_1', '2026-11-01'), _log('h_2', '2026-11-01')]);
      expect(s.getCompletedDateKeys('h_1'), {'2026-11-01'});

      await s.applyRemoteLogs([_log('h_1', '2026-11-02')]);
      expect(s.getCompletedDateKeys('h_1'), {'2026-11-01', '2026-11-02'});

      await s.applyRemoteDeletes(logIds: ['h_1_2026-11-01']);
      expect(s.getCompletedDateKeys('h_1'), {'2026-11-02'});
      expect(s.getCompletedDateKeys('h_2'), {'2026-11-01'});
    });

    test('zero-count logs do not count and the result is a copy', () async {
      final s = HabitsStorageService();
      // An old stored row with a count of 0 is not a done day.
      SharedPreferences.setMockInitialValues({
        RecordStore.habitLogs: jsonEncode([
          {'id': 'z', 'habit_id': 'h_3', 'logical_date': '2026-11-05', 'completed_count': 0},
        ]),
      });
      await s.reloadFromStorage();
      expect(s.getCompletedDateKeys('h_3'), isEmpty);

      await s.saveAllLogs([_log('h_4', '2026-11-05')]);
      s.getCompletedDateKeys('h_4').add('2099-01-01');
      expect(s.getCompletedDateKeys('h_4'), {'2026-11-05'});
    });
  });

  group('shadowedBySlotTest gives the same answers as isShadowedBySlot', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('linked, slot_<id>, same title same day, other day', () async {
      final store = TasksStorageService();
      await store.init();
      ScheduleSlotItem slot(String id, String day, String title,
              {String? linked}) =>
          ScheduleSlotItem(
            id: id,
            logicalDate: day,
            startTime: '10:00',
            endTime: '11:00',
            title: title,
            category: 'Study',
            iconCodePoint: 0xe58b,
            colorHex: '#4F6BFF',
            linkedTaskId: linked,
          );
      await store.addScheduleSlot(
          slot('s_a', '2026-11-10', 'Read', linked: 'task_linked'));
      await store.addScheduleSlot(slot('slot_task_prefixed', '2026-11-10', 'X'));
      await store.addScheduleSlot(slot('s_b', '2026-11-11', ' Gym '));

      TaskItem task(String id, String day, String title) => TaskItem(
          id: id, title: title, logicalDate: day, updatedAt: DateTime(2026));
      final tasks = [
        task('task_linked', '2026-11-01', 'Other'),
        task('task_prefixed', '2026-11-01', 'Other'),
        task('task_gym', '2026-11-11', 'gym'),
        task('task_gym_other_day', '2026-11-12', 'Gym'),
        task('task_free', '2026-11-10', 'Nothing'),
      ];
      final test = store.shadowedBySlotTest();
      for (final t in tasks) {
        expect(test(t), store.isShadowedBySlot(t), reason: t.id);
      }
      expect(tasks.where(test).map((t) => t.id),
          ['task_linked', 'task_prefixed', 'task_gym']);
    });
  });

  test('plan item calendar times follow the logical day', () {
    final day = DateTime(2026, 11, 10);
    // 01:30 on logical day 10 Nov happens on 11 Nov.
    final (s1, e1) = GoogleCalendarService.slotTimes(day, 1, 30, 2, 30);
    expect(s1, DateTime(2026, 11, 11, 1, 30));
    expect(e1, DateTime(2026, 11, 11, 2, 30));
    // 23:00-01:00 ends after midnight.
    final (s2, e2) = GoogleCalendarService.slotTimes(day, 23, 0, 1, 0);
    expect(s2, DateTime(2026, 11, 10, 23));
    expect(e2, DateTime(2026, 11, 11, 1));
    // A wrong end (10:00-09:00) still gives one hour.
    final (s3, e3) = GoogleCalendarService.slotTimes(day, 10, 0, 9, 0);
    expect(e3.difference(s3), const Duration(hours: 1));
  });

  test('records over the server size limit stay local', () {
    final small = jsonEncode({'title': 'Read'});
    expect(SyncService.fitsServerLimit('task', small), isTrue);
    // Quotes are escaped once more on the server: 20 000 quote marks
    // become 40 000 bytes, over the 32 768 limit.
    final quotes = jsonEncode({'d': '"' * 20000});
    expect(SyncService.fitsServerLimit('task', quotes), isFalse);
    final log = jsonEncode({'n': 'x' * 9000});
    expect(SyncService.fitsServerLimit('log', log), isFalse);
    expect(SyncService.fitsServerLimit('task', log), isTrue);
  });

  test('formatKey keeps the yyyy-MM-dd format', () {
    expect(LogicalDateHelper.formatKey(DateTime(2026, 3, 7)), '2026-03-07');
    expect(LogicalDateHelper.formatKey(DateTime(987, 12, 31)), '0987-12-31');
  });
}
