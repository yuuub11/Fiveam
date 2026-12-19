import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/core/utils/year_bits.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/sync_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final realClock = LogicalDateHelper.clock;
  final tasks = TasksStorageService();
  final sync = SyncService();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    RecordStore.useInMemorySqliteForTest(true);
    LogicalDateHelper.clock = () => DateTime(2026, 12, 10, 12);
    sync.forgetSyncState();
    await tasks.clearAll();
  });

  tearDown(() {
    LogicalDateHelper.clock = realClock;
    RecordStore.useInMemorySqliteForTest(false);
  });

  Future<void> addDone() async {
    await tasks.addTask(TaskItem(
      id: 't1',
      title: 'T',
      logicalDate: '2026-12-10',
      updatedAt: DateTime(2026, 12, 10, 11),
    ));
    await tasks.toggleTask('t1');
  }

  test('a task done offline stays until the cloud has it', () async {
    await sync.clearIfAccountChangedForTest('user_a');
    await addDone();

    LogicalDateHelper.clock = () => DateTime(2026, 12, 11, 12);
    await tasks.reloadFromStorage();
    expect(tasks.allTasks.single.isCompleted, isTrue);
    expect(TasksStorageService.isDoneOnPastDay(tasks.allTasks.single), isTrue);

    sync.noteSyncedForTest('task:t1', tasks.allTasks.single.toMap());
    await tasks.checkAndPurgeCompletedPastTasks();
    expect(tasks.allTasks, isEmpty);
  });

  test('an unsent done task is dropped after 30 days', () async {
    await sync.clearIfAccountChangedForTest('user_a');
    await addDone();
    LogicalDateHelper.clock = () => DateTime(2027, 1, 10, 12);
    await tasks.checkAndPurgeCompletedPastTasks();
    expect(tasks.allTasks, isEmpty);
  });

  test('without an account a done task goes on the next day', () async {
    await addDone();
    LogicalDateHelper.clock = () => DateTime(2026, 12, 11, 12);
    await tasks.checkAndPurgeCompletedPastTasks();
    expect(tasks.allTasks, isEmpty);
  });

  test('after account deletion a new sign-in keeps and uploads local data',
      () async {
    await sync.clearIfAccountChangedForTest('old_id');
    await addDone();
    final map = tasks.allTasks.single.toMap();
    sync.noteSyncedForTest('task:t1', map);
    sync.cursorsForTest['task'] = '2026-12-10T10:00:00.000Z';

    await sync.forgetDeletedAccount();
    await sync.clearIfAccountChangedForTest('new_id');

    expect(tasks.allTasks.single.id, 't1');
    expect(sync.cursorsForTest, isEmpty);
    expect(sync.needsPushForTest('task:t1', map), isTrue);
  });

  group('copy made at an account change', () {
    final habits = HabitsStorageService();

    StoredHabit habit() => StoredHabit(
        id: 'h1', title: 'H', category: '', colorHex: '#4F6BFF', iconCodePoint: 0);

    Future<void> fillAndSwitch() async {
      await habits.reloadFromStorage();
      await sync.clearIfAccountChangedForTest('a', 'A@x.com');
      await addDone();
      await habits.saveAllHabits([habit()]);
      await habits.applyRemoteYears([
        ('h1', 2026, YearBits.encode(YearBits.fromDays(2026, ['2026-12-01']))),
      ]);
      await RecordStore.writeList(RecordStore.deepWorkSessions, [
        {'id': 'f1', 'ended_at': '2026-12-01T10:00:00.000'},
      ]);
      await sync.clearIfAccountChangedForTest('b', 'b@x.com');
      expect(tasks.allTasks, isEmpty);
    }

    test('is not offered to another account', () async {
      await fillAndSwitch();
      expect(await sync.ownBackupId(), isNull);
      expect(await sync.mergeOwnBackup(), isNull);
    });

    test('comes back for the same email with a new id', () async {
      await fillAndSwitch();
      // The owner signs in again, the account was made anew.
      final p = await SharedPreferences.getInstance();
      await p.setString('sync_last_user_id_v1', 'a2');
      await p.setString('sync_last_user_email_v1', 'a@x.com');
      await habits.saveAllHabits([habit()]);
      await habits.applyRemoteYears([
        ('h1', 2026, YearBits.encode(YearBits.fromDays(2026, ['2026-12-05']))),
      ]);

      expect(await sync.ownBackupId(), 'a');
      expect(await sync.mergeOwnBackup(), isNotNull);
      expect(tasks.allTasks.single.id, 't1');
      expect(habits.completedDateKeysView('h1'),
          containsAll(['2026-12-01', '2026-12-05']));
      expect(await RecordStore.readJson(RecordStore.deepWorkSessions),
          contains('f1'));
      expect(await sync.ownBackupId(), isNull);
    });

    test('a record deleted since stays deleted', () async {
      await fillAndSwitch();
      final p = await SharedPreferences.getInstance();
      await p.setString('sync_last_user_id_v1', 'a');
      await sync.deleteTask('t1');
      expect(await sync.mergeOwnBackup(), isNotNull);
      expect(tasks.allTasks, isEmpty);
    });
  });
}
