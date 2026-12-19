@Tags(['stress'])
library;

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'stress_limits.dart';

/// Large data in the real storage path (SQLite in memory, as on Android and
/// Windows). Time limits are in stress_limits.dart.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime(2026, 12, 3, 12);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    RecordStore.useInMemorySqliteForTest(true);
    LogicalDateHelper.clock = () => now;
  });
  tearDown(() {
    RecordStore.useInMemorySqliteForTest(false);
    LogicalDateHelper.clock = DateTime.now;
  });

  test('10 000 tasks: save, reload, every task comes back', () async {
    final store = TasksStorageService();
    await store.reloadFromStorage();
    final today = LogicalDateHelper.currentLogicalDate();
    final tasks = [
      for (var i = 0; i < 10000; i++)
        TaskItem(
          id: 't_$i',
          title: 'Task $i',
          // Spread over the last ~3 years.
          logicalDate:
              LogicalDateHelper.formatKey(LogicalDateHelper.addDays(today, -(i % 1100))),
          isCompleted: false,
          updatedAt: now,
        ),
    ];

    final save = Stopwatch()..start();
    await store.saveTasks(tasks);
    save.stop();

    final load = Stopwatch()..start();
    await store.reloadFromStorage();
    load.stop();

    reportTime('save 10 000 tasks', save);
    reportTime('load 10 000 tasks', load);
    expect(store.allTasks.length, 10000);
    expect(store.allTasks.map((t) => t.id).toSet().length, 10000);
    expect(save.elapsedMilliseconds, lessThan(StressLimits.save10kTasksMs));
    expect(load.elapsedMilliseconds, lessThan(StressLimits.load10kTasksMs));
  });

  test('3 years of history for 20 habits: reload, streaks, plan cover',
      () async {
    final store = HabitsStorageService();
    await store.init();
    await store.clearAllHabitsData();
    final today = LogicalDateHelper.currentLogicalDate();
    const habitCount = 20;
    const days = 3 * 365;
    await store.saveAllHabits([
      for (var h = 0; h < habitCount; h++)
        StoredHabit(
          id: 'h_$h',
          title: 'Habit $h',
          category: '',
          colorHex: '#4f6bff',
          iconCodePoint: 1,
          frequency: h.isEven ? 7 : 3,
          createdAt: LogicalDateHelper.addDays(today, -days),
        ),
    ]);
    // Every habit done on most days: ~19 000 log records.
    final logs = <HabitLogRecord>[
      for (var h = 0; h < habitCount; h++)
        for (var d = 0; d < days; d++)
          if ((d + h) % 7 != 3)
            () {
              final key = LogicalDateHelper.formatKey(
                  LogicalDateHelper.addDays(today, -d));
              return HabitLogRecord(
                id: 'h_${h}_$key',
                habitId: 'h_$h',
                logicalDate: key,
              );
            }(),
    ];

    final save = Stopwatch()..start();
    await store.saveAllLogs(logs);
    save.stop();

    final load = Stopwatch()..start();
    await store.reloadFromStorage();
    load.stop();

    final derived = Stopwatch()..start();
    final parts = List.generate(4, (_) => Stopwatch());
    var total = 0;
    for (var h = 0; h < habitCount; h++) {
      parts[0].start();
      total += store.getCompletedDateKeys('h_$h').length;
      parts[0].stop();
      parts[1].start();
      store.calculateCurrentStreak('h_$h');
      parts[1].stop();
      parts[2].start();
      store.calculateBestStreak('h_$h');
      parts[2].stop();
      parts[3].start();
      store.getCoveredDateKeys('h_$h');
      parts[3].stop();
    }
    derived.stop();
    for (final (i, n) in ['keys', 'current streak', 'best streak', 'cover'].indexed) {
      reportTime('  $n x$habitCount', parts[i]);
    }

    reportTime('save ${logs.length} habit logs', save);
    reportTime('load ${logs.length} habit logs', load);
    reportTime('streaks + cover for $habitCount habits', derived);
    // Every day is kept, however old (no history is lost).
    final kept = {for (final l in logs) '${l.habitId}|${l.logicalDate}'}.length;
    expect(total, kept);
    expect(save.elapsedMilliseconds, lessThan(StressLimits.saveHabitLogsMs));
    expect(load.elapsedMilliseconds, lessThan(StressLimits.loadHabitLogsMs));
    expect(derived.elapsedMilliseconds,
        lessThan(StressLimits.habitDerivedMs));

    // One tap with all that history: 100 marks on and off.
    final taps = Stopwatch()..start();
    for (var i = 0; i < 100; i++) {
      await store.toggleHabitCompletion('h_${i % habitCount}');
    }
    taps.stop();
    reportTime('100 habit marks', taps);
    expect(taps.elapsedMilliseconds / 100,
        lessThan(StressLimits.oneHabitMarkMs));
  });
}
