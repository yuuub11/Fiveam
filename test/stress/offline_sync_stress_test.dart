@Tags(['stress'])
library;

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/sync_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'stress_limits.dart';

/// No network: the test has no Supabase client, so SyncService is not
/// configured, as on a device that is offline or signed out. Local data
/// must stay correct and every delete must wait in the queue.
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

  test('offline: 5 000 tasks, 300 deleted one by one, all deletes queued',
      () async {
    expect(SyncService().isConfigured, isFalse);
    final store = TasksStorageService();
    await store.reloadFromStorage();
    await store.saveTasks([
      for (var i = 0; i < 5000; i++)
        TaskItem(
          id: 'o_$i',
          title: 'Offline $i',
          logicalDate: '2026-12-03',
          updatedAt: now,
        ),
    ]);

    final sw = Stopwatch()..start();
    const deletes = 300;
    for (var i = 0; i < deletes; i++) {
      await store.deleteTask('o_$i');
    }
    sw.stop();
    reportTime('$deletes offline deletes', sw);

    // Local data is right, after a restart too.
    await store.reloadFromStorage();
    expect(store.allTasks.length, 5000 - deletes);
    expect(store.allTasks.any((t) => t.id == 'o_0'), isFalse);
    // Each delete waits for the network.
    for (final i in [0, 150, deletes - 1]) {
      expect(SyncService().hasPendingDeleteForTest('task', 'o_$i'), isTrue);
    }
    expect(SyncService().hasPendingDeleteForTest('task', 'o_$deletes'), isFalse);
    // One delete is one tap: it must stay fast with a big list.
    expect(sw.elapsedMilliseconds / deletes,
        lessThan(StressLimits.oneDeleteOf5kTasksMs));
  });
}
