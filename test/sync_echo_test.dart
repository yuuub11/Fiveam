import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/sync_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SyncService own-echo filter', () {
    test('an echo of an earlier push is recognised, key order ignored', () {
      final sync = SyncService();
      sync.rememberPushForTest('task:e1', {'id': 'e1', 'isCompleted': true});
      sync.rememberPushForTest('task:e1', {'id': 'e1', 'isCompleted': false});
      // Old "done" echo arrives after the local undo: it is ours, skip it.
      expect(sync.isOwnEchoForTest('task:e1', {'isCompleted': true, 'id': 'e1'}),
          isTrue);
      expect(sync.isOwnEchoForTest('task:e1', {'id': 'e1', 'isCompleted': false}),
          isTrue);
    });

    test('a change from another device is not an echo', () {
      final sync = SyncService();
      sync.rememberPushForTest('task:e2', {'id': 'e2', 'title': 'a'});
      expect(sync.isOwnEchoForTest('task:e2', {'id': 'e2', 'title': 'b'}),
          isFalse);
      expect(sync.isOwnEchoForTest('task:other', {'id': 'e2', 'title': 'a'}),
          isFalse);
    });
  });

  group('TasksStorageService.applyRemoteTask', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      LogicalDateHelper.clock = () => DateTime(2026, 11, 17, 12);
    });
    tearDown(() => LogicalDateHelper.clock = DateTime.now);

    test('a task finished on an earlier day is not brought back', () async {
      final s = TasksStorageService();
      await s.init();
      await s.applyRemoteTask(TaskItem(
        id: 'old_done',
        title: 'T',
        logicalDate: '2026-11-10',
        isCompleted: true,
        completedAtDate: '2026-11-10',
        updatedAt: DateTime(2026, 11, 10),
      ));
      expect(s.allTasks.any((t) => t.id == 'old_done'), isFalse);
    });

    TaskItem task(String id, bool done, DateTime at) => TaskItem(
          id: id,
          title: 'T',
          logicalDate: '2026-11-17',
          isCompleted: done,
          updatedAt: at,
        );

    test('an older remote copy does not overwrite a newer local undo',
        () async {
      final s = TasksStorageService();
      await s.init();
      final t0 = DateTime(2026, 11, 17, 12);
      await s.applyRemoteTask(task('r1', false, t0.add(const Duration(seconds: 5))));
      await s.applyRemoteTask(task('r1', true, t0));
      expect(s.allTasks.firstWhere((t) => t.id == 'r1').isCompleted, isFalse);
    });

    test('an older plan item from the cloud does not undo a local change',
        () async {
      final s = TasksStorageService();
      await s.init();
      ScheduleSlotItem slot(bool done, DateTime at) => ScheduleSlotItem(
            id: 'sl1',
            logicalDate: '2026-11-17',
            startTime: '20:00',
            endTime: '21:00',
            title: 'Walk',
            category: 'General',
            iconCodePoint: 0,
            colorHex: '#4F6BFF',
            isDone: done,
            updatedAt: at,
          );
      final t0 = DateTime(2026, 11, 17, 12);
      await s.applyRemoteSlot(slot(false, t0.add(const Duration(minutes: 1))));
      await s.applyRemoteSlot(slot(true, t0)); // stale echo
      expect(s.allSlots.firstWhere((x) => x.id == 'sl1').isDone, isFalse);
      await s.applyRemoteSlot(slot(true, t0.add(const Duration(minutes: 2))));
      expect(s.allSlots.firstWhere((x) => x.id == 'sl1').isDone, isTrue);
    });

    test('a newer remote copy is applied', () async {
      final s = TasksStorageService();
      await s.init();
      final t0 = DateTime(2026, 11, 17, 12);
      await s.applyRemoteTask(task('r2', false, t0));
      await s.applyRemoteTask(task('r2', true, t0.add(const Duration(seconds: 1))));
      expect(s.allTasks.firstWhere((t) => t.id == 'r2').isCompleted, isTrue);
    });
  });
}
