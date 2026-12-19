import 'dart:convert';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/deep_work_service.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/subject_tasks_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:daily_tracker_app/presentation/screens/tasks_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

SubjectTask _task(String id, DateTime due) => SubjectTask(
      id: id,
      subjectName: 'Фізика',
      title: 'Лаба',
      dueDate: due,
      status: SubjectTaskStatus.notStarted,
      createdAt: DateTime(2026, 12, 1),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() {
    LogicalDateHelper.clock = DateTime.now;
    RecordStore.useInMemorySqliteForTest(false);
  });

  group('KPI task overdue follows the logical day', () {
    test('default 23:59 deadline is not overdue before 05:00 next day', () {
      // 02:00 on Dec 4 is still the logical day Dec 3.
      final now = DateTime(2026, 12, 4, 2);
      LogicalDateHelper.clock = () => now;
      final t = _task('a', DateTime(2026, 12, 3, 23, 59));
      expect(TasksScreenState.isOverdue(t, now), isFalse);
    });

    test('default 23:59 deadline is overdue from the next logical day', () {
      final now = DateTime(2026, 12, 4, 6);
      LogicalDateHelper.clock = () => now;
      final t = _task('a', DateTime(2026, 12, 3, 23, 59));
      expect(TasksScreenState.isOverdue(t, now), isTrue);
    });

    test('a set time counts to the minute', () {
      final now = DateTime(2026, 12, 3, 14);
      LogicalDateHelper.clock = () => now;
      expect(TasksScreenState.isOverdue(_task('a', DateTime(2026, 12, 3, 10)),
          now), isTrue);
      expect(TasksScreenState.isOverdue(_task('b', DateTime(2026, 12, 3, 18)),
          now), isFalse);
    });
  });

  group('Restore reload', () {
    test('habits reload takes the restored lists, and empty means empty',
        () async {
      SharedPreferences.setMockInitialValues({});
      RecordStore.useInMemorySqliteForTest(true);
      LogicalDateHelper.clock = () => DateTime(2026, 12, 3, 12);
      final store = HabitsStorageService();
      await store.reloadFromStorage();
      await store.saveAllHabits([
        StoredHabit(
            id: 'old',
            title: 'Old',
            category: '',
            colorHex: '#8B5CF6',
            iconCodePoint: 0),
      ]);
      // A restore writes the records straight into the store.
      await RecordStore.writeList(RecordStore.habits, [
        StoredHabit(
                id: 'restored',
                title: 'Restored',
                category: '',
                colorHex: '#8B5CF6',
                iconCodePoint: 0)
            .toMap(),
      ]);
      await RecordStore.writeList(RecordStore.habitLogs, const []);
      await store.reloadFromStorage();
      expect(store.allHabits.map((h) => h.id), ['restored']);
      expect(store.completedDateKeysView('restored'), isEmpty);
    });
  });

  group('KPI tasks from memory', () {
    test('after init, getAllTasks gives the saved list without a read',
        () async {
      SharedPreferences.setMockInitialValues({});
      RecordStore.useInMemorySqliteForTest(true);
      final s = SubjectTasksService();
      await s.init();
      await s.clearAllTasks();
      await s.addTask(_task('k1', DateTime(2026, 12, 9)));
      // Storage changed behind the service's back: memory stays the owner.
      await RecordStore.writeList(RecordStore.subjectTasks, const []);
      expect((await s.getAllTasks()).map((t) => t.id), ['k1']);
      // init reads storage again (a backup restore).
      await s.init();
      expect(await s.getAllTasks(), isEmpty);
    });
  });

  group('Deep Work history backup', () {
    // A broken stored session must never be lost by the next save. SQLite
    // adds the new session as its own row and leaves the stored rows (the
    // broken one too) as they are; the one-text store (web) writes the
    // whole list, so it keeps a copy of the raw text first.
    for (final sqlite in [true, false]) {
      test(
          sqlite
              ? 'SQLite: the broken session stays stored as it was'
              : 'one-text store: the raw text is kept before the next write',
          () async {
        SharedPreferences.setMockInitialValues({});
        RecordStore.useInMemorySqliteForTest(sqlite);
        await RecordStore.writeList(DeepWorkService.sessionsKey, [
          DeepWorkSession(
            id: 'good',
            taskGoal: 'Read',
            durationMinutes: 25,
            completedMinutes: 25,
            startedAt: DateTime(2026, 12, 1, 10),
            isCompleted: true,
          ).toMap(),
          {'id': 'broken', 'started_at': 42, 'duration_minutes': 'x'},
        ]);
        final raw = await RecordStore.readJson(DeepWorkService.sessionsKey);
        final good = await DeepWorkService().getCompletedSessions();
        expect(good.length < (jsonDecode(raw!) as List).length, isTrue,
            reason: 'the test record must be broken');
        await DeepWorkService().recordSession(DeepWorkSession(
          id: 'new',
          taskGoal: 'Write',
          durationMinutes: 25,
          completedMinutes: 25,
          startedAt: DateTime(2026, 12, 3, 10),
          isCompleted: true,
        ));
        final p = await SharedPreferences.getInstance();
        final backup = p.getString('${DeepWorkService.sessionsKey}_backup');
        if (sqlite) {
          final stored = jsonDecode(
              (await RecordStore.readJson(DeepWorkService.sessionsKey))!)
              as List;
          expect(stored.map((e) => (e as Map)['id']), ['new', 'good', 'broken']);
          expect(stored.last, {'id': 'broken', 'started_at': 42, 'duration_minutes': 'x'});
          expect(backup, isNull, reason: 'nothing was dropped, no copy needed');
        } else {
          expect(backup, raw);
        }
        final ids = (await DeepWorkService().getCompletedSessions())
            .map((s) => s.id);
        expect(ids.first, 'new');
        expect(ids, contains('good'));
        RecordStore.useInMemorySqliteForTest(false);
      });
    }
  });
}
