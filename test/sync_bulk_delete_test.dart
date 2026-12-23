import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/sync_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// SyncService.deleteTasks: many deletes stored with one marker save,
/// with the same result as one deleteTask per id. No network in tests:
/// every delete must wait in the queue.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime(2026, 12, 3, 12);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    RecordStore.useInMemorySqliteForTest(true);
    SyncService().resetTombstonesForTest();
    LogicalDateHelper.clock = () => now;
  });
  tearDown(() {
    RecordStore.useInMemorySqliteForTest(false);
    LogicalDateHelper.clock = DateTime.now;
  });

  test('every id gets a marker and waits in the queue', () async {
    await SyncService().deleteTasks(['a', 'b', 'b', 'c']);
    for (final id in ['a', 'b', 'c']) {
      expect(SyncService().isDeletedForTest('task', id), isTrue, reason: id);
      expect(SyncService().hasPendingDeleteForTest('task', id), isTrue,
          reason: id);
    }
    expect(SyncService().isDeletedForTest('task', 'd'), isFalse);
  });

  test('the markers are stored: they come back after a restart', () async {
    await SyncService().deleteTasks([for (var i = 0; i < 50; i++) 'x$i']);
    SyncService().resetTombstonesForTest(); // as after a restart
    // Any delete loads the stored markers first.
    await SyncService().deleteTask('y');
    expect(SyncService().isDeletedForTest('task', 'x0'), isTrue);
    expect(SyncService().isDeletedForTest('task', 'x49'), isTrue);
    expect(SyncService().hasPendingDeleteForTest('task', 'x49'), isTrue);
  });

  test('an empty list does nothing; one id is a normal delete', () async {
    await SyncService().deleteTasks(const []);
    await SyncService().deleteTasks(['solo']);
    expect(SyncService().isDeletedForTest('task', 'solo'), isTrue);
    expect(SyncService().hasPendingDeleteForTest('task', 'solo'), isTrue);
  });

  test('the day clean-up is local: the cloud keeps the done tasks',
      () async {
    final store = TasksStorageService();
    await store.reloadFromStorage();
    await store.saveTasks([
      for (var i = 0; i < 30; i++)
        TaskItem(
          id: 'done_$i',
          title: 'Done $i',
          logicalDate: '2026-12-01',
          isCompleted: true,
          updatedAt: now,
        ),
      TaskItem(
        id: 'open',
        title: 'Open',
        logicalDate: '2026-12-01',
        updatedAt: now,
      ),
    ]);
    await store.checkAndPurgeCompletedPastTasks();
    // The batch runs unawaited; a delete after it runs after its save.
    await SyncService().deleteTask('flush');
    expect(store.allTasks.map((t) => t.id), ['open']);
    for (final i in [0, 29]) {
      expect(SyncService().isDeletedForTest('task', 'done_$i'), isFalse);
      expect(SyncService().hasPendingDeleteForTest('task', 'done_$i'), isFalse);
    }
    expect(SyncService().isDeletedForTest('task', 'open'), isFalse);
  });
}
