import 'dart:convert';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/app_data_service.dart';
import 'package:daily_tracker_app/data/services/deep_work_service.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/subject_tasks_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The stores on SQLite (as on Android and Windows), in memory.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    LogicalDateHelper.clock = () => DateTime(2026, 11, 11, 12);
    SharedPreferences.setMockInitialValues({});
    RecordStore.useInMemorySqliteForTest(true);
  });
  tearDown(() {
    RecordStore.useInMemorySqliteForTest(false);
    LogicalDateHelper.clock = DateTime.now;
  });

  TaskItem task(String id) => TaskItem(
      id: id, title: 'Task $id', logicalDate: '2026-11-11',
      updatedAt: DateTime(2026, 11, 11));

  test('tasks and plan items survive a reload', () async {
    final store = TasksStorageService();
    await store.init();
    await store.addTask(task('t1'));
    await store.addScheduleSlot(ScheduleSlotItem(
        id: 's1', logicalDate: '2026-11-11', startTime: '10:00',
        endTime: '11:00', title: 'Read', category: '',
        iconCodePoint: 0xe58b, colorHex: '#4F6BFF'));
    // Nothing in SharedPreferences: the database holds them.
    final p = await SharedPreferences.getInstance();
    expect(p.getString(RecordStore.tasks), isNull);

    await store.reloadFromStorage();
    expect(store.allTasks.map((t) => t.id), contains('t1'));
    expect(store.allSlots.map((s) => s.id), contains('s1'));
  });

  test('habits, days, KPI tasks and focus sessions survive a reload',
      () async {
    final habits = HabitsStorageService();
    await habits.reloadFromStorage();
    await habits.upsertHabitWithDeduplication(StoredHabit(
        id: 'h1', title: 'Run', category: 'Health', colorHex: '#4F6BFF',
        iconCodePoint: 0xe58b));
    await habits.toggleHabitCompletion('h1');
    await SubjectTasksService().saveTasks([
      SubjectTask(
          id: 'k1', subjectName: 'Math', title: 'Lab',
          dueDate: DateTime(2026, 11, 20), status: SubjectTaskStatus.notStarted,
          createdAt: DateTime(2026, 11, 1)),
    ]);
    await DeepWorkService().recordSession(DeepWorkSession(
        id: 'd1', taskGoal: 'Focus', durationMinutes: 25,
        completedMinutes: 25, startedAt: DateTime(2026, 11, 11, 11)));

    await habits.reloadFromStorage();
    expect(habits.allHabits.map((h) => h.id), ['h1']);
    expect(habits.isCompletedToday('h1'), isTrue);
    expect((await SubjectTasksService().getAllTasks()).single.id, 'k1');
    expect((await DeepWorkService().getCompletedSessions()).single.id, 'd1');
  });

  test('a backup carries the database lists; restore and reset work',
      () async {
    final store = TasksStorageService();
    await store.init();
    await store.addTask(task('t1'));
    final file = await AppDataService().exportFullBackupJson();
    final collectionsSection =
        (jsonDecode(file) as Map)['collections'] as Map<String, dynamic>;
    expect(collectionsSection.keys, contains(RecordStore.tasks));

    await AppDataService().resetAllDataToPristine();
    expect(store.allTasks, isEmpty);
    expect(await RecordStore.readJson(RecordStore.tasks), isNull);

    expect(await AppDataService().restoreFullBackupJson(file), isTrue);
    expect(store.allTasks.map((t) => t.id), contains('t1'));
    expect(await RecordStore.readJson(RecordStore.tasks), contains('t1'));
  });
}
