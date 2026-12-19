import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/month_stats.dart';
import 'package:daily_tracker_app/data/services/subject_tasks_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    RecordStore.useInMemorySqliteForTest(false);
    LogicalDateHelper.clock = DateTime.now;
  });

  test('HP-DATA-001: _PrefsBackend.clearAll clears writeText keys only', () async {
    SharedPreferences.setMockInitialValues({'unrelated_key': 'keep'});
    RecordStore.useInMemorySqliteForTest(false);

    await RecordStore.writeList(RecordStore.tasks, [
      {'id': 't1', 'title': 'Task 1'},
    ]);
    await RecordStore.writeText('sync_hashes_v1', '{"a":1}');
    await RecordStore.writeText('kpi_schedule_cache_v1', 'cached');

    await RecordStore.clearAll();

    expect(await RecordStore.readJson(RecordStore.tasks), isNull);
    expect(await RecordStore.readText('sync_hashes_v1'), isNull);
    expect(await RecordStore.readText('kpi_schedule_cache_v1'), isNull);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('unrelated_key'), 'keep');
  });

  test('HP-DATA-002: absorbFromPrefs keeps corrupt copy and removes bad key', () async {
    SharedPreferences.setMockInitialValues({
      RecordStore.tasks: '{not valid json',
    });
    RecordStore.useInMemorySqliteForTest(true);

    await RecordStore.absorbFromPrefs();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(RecordStore.tasks), isNull);
    expect(await RecordStore.readText('${RecordStore.tasks}_backup'), '{not valid json');
  });

  test('HP-DATA-003: writeRows rejects missing or empty id on SQLite', () async {
    SharedPreferences.setMockInitialValues({});
    RecordStore.useInMemorySqliteForTest(true);

    await expectLater(
      RecordStore.writeRows(
        RecordStore.tasks,
        upserts: [
          {'title': 'No id'},
        ],
        all: () => const [],
      ),
      throwsArgumentError,
    );

    await expectLater(
      RecordStore.writeRows(
        RecordStore.tasks,
        upserts: [
          {'id': '', 'title': 'Empty id'},
        ],
        all: () => const [],
      ),
      throwsArgumentError,
    );
  });

  test('HP-PERF-005: removeTexts deletes matching keys in one transaction', () async {
    SharedPreferences.setMockInitialValues({});
    RecordStore.useInMemorySqliteForTest(true);

    await RecordStore.writeText('cache_1', 'a');
    await RecordStore.writeText('cache_2', 'b');
    await RecordStore.writeText('keep_1', 'c');

    await RecordStore.removeTexts((k) => k.startsWith('cache_'));

    expect(await RecordStore.readText('cache_1'), isNull);
    expect(await RecordStore.readText('cache_2'), isNull);
    expect(await RecordStore.readText('keep_1'), 'c');
  });

  test('HP-RUN-001: SubjectTasksService.getAllTasks serializes with init', () async {
    final task = SubjectTask(
      id: 'st_1',
      subjectName: 'Math',
      title: 'Lab 1',
      dueDate: DateTime(2026, 12, 15),
      createdAt: DateTime(2026, 12, 10),
    );
    SharedPreferences.setMockInitialValues({});
    RecordStore.useInMemorySqliteForTest(true);
    await RecordStore.writeList(RecordStore.subjectTasks, [task.toMap()]);

    final svc = SubjectTasksService();
    final results = await Future.wait([
      svc.init().then((_) => svc.allTasks),
      svc.getAllTasks(),
    ]);

    expect(results[0].length, 1);
    expect(results[1].length, 1);
    expect(results[1].first.id, 'st_1');
  });

  test('HP-DATA-004 & HP-PERF-002: HabitsStorageService reload and current streak', () async {
    LogicalDateHelper.clock = () => DateTime(2026, 12, 10, 12, 0);
    SharedPreferences.setMockInitialValues({});
    RecordStore.useInMemorySqliteForTest(true);

    final habits = HabitsStorageService();
    await habits.clearAllHabitsData();

    final h = StoredHabit(
      id: 'h_streak',
      title: 'Read',
      category: 'Study',
      colorHex: '#4F6BFF',
      iconCodePoint: 0xe0ef,
      repeatType: 'Daily',
      frequency: 7,
      activeDays: const [1, 2, 3, 4, 5],
      createdAt: DateTime(2026, 12, 1, 10, 0),
    );
    await habits.saveAllHabits([h]);
    // 2026-12-10 is Thursday (4). Mark Mon(7), Tue(8), Wed(9) done; Thu(10) open.
    await habits.saveAllLogs([
      HabitLogRecord(id: 'h_streak_2026-12-07', habitId: 'h_streak', logicalDate: '2026-12-07'),
      HabitLogRecord(id: 'h_streak_2026-12-08', habitId: 'h_streak', logicalDate: '2026-12-08'),
      HabitLogRecord(id: 'h_streak_2026-12-09', habitId: 'h_streak', logicalDate: '2026-12-09'),
    ]);

    var notifications = 0;
    void onNotify() => notifications++;
    habits.addListener(onNotify);
    await habits.reloadFromStorage();
    habits.removeListener(onNotify);

    expect(notifications, 1);
    expect(habits.calculateCurrentStreak('h_streak'), 3);
    expect(habits.calculateBestStreak('h_streak'), 3);
  });

  test('HP-PERF-006: MonthStats counts planTotal and planDone accurately', () async {
    LogicalDateHelper.clock = () => DateTime(2026, 12, 10, 12, 0);
    SharedPreferences.setMockInitialValues({});
    RecordStore.useInMemorySqliteForTest(true);

    final tasks = TasksStorageService();
    await tasks.clearAll();
    await tasks.saveScheduleSlots([
      ScheduleSlotItem(
        id: 's1',
        logicalDate: '2026-12-05',
        startTime: '09:00',
        endTime: '10:00',
        title: 'Slot 1',
        category: 'Study',
        iconCodePoint: 0xe58b,
        colorHex: '#4F6BFF',
        isDone: true,
      ),
      ScheduleSlotItem(
        id: 's2',
        logicalDate: '2026-12-06',
        startTime: '11:00',
        endTime: '12:00',
        title: 'Slot 2',
        category: 'Study',
        iconCodePoint: 0xe58b,
        colorHex: '#4F6BFF',
        isDone: false,
      ),
      ScheduleSlotItem(
        id: 's3',
        logicalDate: '2026-11-30',
        startTime: '11:00',
        endTime: '12:00',
        title: 'Prev month',
        category: 'Study',
        iconCodePoint: 0xe58b,
        colorHex: '#4F6BFF',
        isDone: true,
      ),
    ]);

    final stats = MonthStats.compute(DateTime(2026, 12, 10));
    expect(stats.planTotal, 2);
    expect(stats.planDone, 1);
  });
}
