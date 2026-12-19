import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/sync_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SyncService().resetTombstonesForTest();
    LogicalDateHelper.clock = () => DateTime(2026, 11, 17, 12);
  });
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  test('an offline delete leaves a marker and waits in the queue', () async {
    // Not signed in: nothing goes to the server yet.
    await SyncService().deleteTask('t_off');
    expect(SyncService().isDeletedForTest('task', 't_off'), isTrue);
    expect(SyncService().hasPendingDeleteForTest('task', 't_off'), isTrue);

    // The marker survives an app restart.
    SyncService().resetTombstonesForTest();
    await SyncService().deleteSlot('other'); // forces a reload from prefs
    expect(SyncService().isDeletedForTest('task', 't_off'), isTrue);
  });

  test('offline habit day changes wait as bit changes, the last one wins',
      () async {
    SyncService().dayOpsForTest.clear();
    await SyncService().deleteHabitLog('h_1_x', '2026-11-17');
    expect(SyncService().dayOpsForTest['h_1_x|2026-11-17'], isFalse);
    // A habit day is a bit, not a record: no delete marker.
    expect(SyncService().isDeletedForTest('log', 'h_1_x_2026-11-17'), isFalse);
    await SyncService().pushHabitLog(HabitLogRecord(
      id: 'l1',
      habitId: 'h_1_x',
      logicalDate: '2026-11-17',
    ));
    expect(SyncService().dayOpsForTest['h_1_x|2026-11-17'], isTrue);
    expect(SyncService().isDeletedForTest('log', 'h_1_x_2026-11-17'), isFalse);
    expect(SyncService().hasPendingDeleteForTest('log', 'h_1_x_2026-11-17'),
        isFalse);
  });

  test('another account signing in clears the previous local data', () async {
    final s = TasksStorageService();
    await s.init();
    await SyncService().clearIfAccountChangedForTest('user_a');
    await s.applyRemoteTask(TaskItem(
      id: 'a_task',
      title: 'A',
      logicalDate: '2026-11-17',
      updatedAt: DateTime(2026, 11, 17, 12),
    ));
    // Same account again: data stays.
    await SyncService().clearIfAccountChangedForTest('user_a');
    expect(s.allTasks.any((t) => t.id == 'a_task'), isTrue);
    SyncService().cursorsForTest['task'] = '2026-11-17T10:00:00.000Z';
    SyncService().noteSyncedForTest('task:a_task', {'id': 'a_task'});
    // Different account: data of user_a is gone, and so are its pull
    // cursors and fingerprints (the next sync starts from scratch).
    await SyncService().clearIfAccountChangedForTest('user_b');
    expect(s.allTasks.any((t) => t.id == 'a_task'), isFalse);
    expect(SyncService().cursorsForTest, isEmpty);
    expect(SyncService().needsPushForTest('task:a_task', {'id': 'a_task'}),
        isTrue);
  });
}
