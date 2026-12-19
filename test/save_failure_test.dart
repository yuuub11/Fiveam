import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/subject_tasks_service.dart';
import 'package:daily_tracker_app/data/services/sync_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';

/// Audit 2, section 1, items 1–4: a failed save is not silent, the memory
/// lists go back to the stored state, and nothing is lost at an account
/// change when its backup could not be written.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    RecordStore.failWritesForTest = false;
    SyncService().resetTombstonesForTest();
    LogicalDateHelper.clock = () => DateTime(2026, 11, 17, 12);
    await HabitsStorageService().clearAllHabitsData();
    await TasksStorageService().reloadFromStorage();
  });
  tearDown(() {
    RecordStore.failWritesForTest = false;
    LogicalDateHelper.clock = DateTime.now;
  });

  StoredHabit habit(String id) => StoredHabit(
        id: id,
        title: 'Habit $id',
        category: 'Health',
        colorHex: '#00E676',
        iconCodePoint: 1,
        createdAt: DateTime(2026, 11, 1),
      );

  test('a habit mark that is not saved throws and is not kept', () async {
    final store = HabitsStorageService();
    await store.saveAllHabits([habit('h_fail')]);
    final failuresBefore = RecordStore.saveFailures.value;

    RecordStore.failWritesForTest = true;
    await expectLater(
      store.toggleHabitCompletion('h_fail'),
      throwsA(isA<StorageWriteException>()),
    );
    RecordStore.failWritesForTest = false;

    // Back to the stored state: the day is not marked, and the app was told.
    expect(store.isCompletedToday('h_fail'), isFalse);
    expect(store.completedDateKeysView('h_fail'), isEmpty);
    expect(RecordStore.saveFailures.value, greaterThan(failuresBefore));

    // The next mark works.
    await store.toggleHabitCompletion('h_fail');
    expect(store.isCompletedToday('h_fail'), isTrue);
  });

  test('a task that is not saved throws and leaves the list', () async {
    final store = TasksStorageService();
    RecordStore.failWritesForTest = true;
    await expectLater(
      store.addTask(TaskItem(
        id: 't_fail',
        title: 'Not saved',
        logicalDate: '2026-11-17',
        updatedAt: DateTime(2026, 11, 17, 12),
      )),
      throwsA(isA<StorageWriteException>()),
    );
    RecordStore.failWritesForTest = false;
    expect(store.allTasks.any((t) => t.id == 't_fail'), isFalse);

    await store.addTask(TaskItem(
      id: 't_ok',
      title: 'Saved',
      logicalDate: '2026-11-17',
      updatedAt: DateTime(2026, 11, 17, 12),
    ));
    expect(store.allTasks.any((t) => t.id == 't_ok'), isTrue);
  });

  test('a KPI task that is not saved is not kept in memory', () async {
    final store = SubjectTasksService();
    await store.clearAllTasks();
    final task = SubjectTask(
      id: 'kpi_fail',
      subjectName: 'Math',
      title: 'Lab 1',
      dueDate: DateTime(2026, 11, 20),
      createdAt: DateTime(2026, 11, 17),
    );
    RecordStore.failWritesForTest = true;
    await expectLater(store.addTask(task), throwsA(anything));
    RecordStore.failWritesForTest = false;
    expect((await store.getAllTasks()).any((t) => t.id == 'kpi_fail'), isFalse);

    // A retry adds exactly one copy.
    await store.addTask(task);
    expect(
      (await store.getAllTasks()).where((t) => t.id == 'kpi_fail').length,
      1,
    );
  });

  test('an account change without a backup keeps the data and stops sync',
      () async {
    final tasks = TasksStorageService();
    expect(await SyncService().clearIfAccountChangedForTest('user_a'), isTrue);
    await tasks.applyRemoteTask(TaskItem(
      id: 'a_task',
      title: 'A',
      logicalDate: '2026-11-17',
      updatedAt: DateTime(2026, 11, 17, 12),
    ));

    RecordStore.failWritesForTest = true;
    expect(await SyncService().clearIfAccountChangedForTest('user_b'), isFalse);
    RecordStore.failWritesForTest = false;
    expect(tasks.allTasks.any((t) => t.id == 'a_task'), isTrue);

    // With storage working again the change goes through, and the backup
    // of user_a is kept under its own key.
    expect(await SyncService().clearIfAccountChangedForTest('user_b'), isTrue);
    expect(tasks.allTasks.any((t) => t.id == 'a_task'), isFalse);
    final backup = await SyncService().accountBackupOf('user_a');
    expect(backup, contains('a_task'));
  });
}
