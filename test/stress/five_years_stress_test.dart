@Tags(['stress'])
library;

import 'dart:convert';
import 'dart:io' show ProcessInfo;

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/deep_work_service.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/month_stats.dart';
import 'package:daily_tracker_app/data/services/sync_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'five_years_fixture.dart';
import 'stress_limits.dart';

/// Longevity plan, session 2: the app with five years of data
/// (five_years_fixture.dart), SQLite in memory as on Android and Windows,
/// no network. The `[stress]` lines are the "before" numbers in
/// docs/longevity-plan.md. One seed for the whole file; the tests run in
/// order and the last ones change the data.
/// All done habit days in memory.
int _markedDays() => HabitsStorageService().allHabits.fold(
    0, (n, h) => n + HabitsStorageService().completedDateKeysView(h.id).length);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    RecordStore.useInMemorySqliteForTest(true);
    LogicalDateHelper.clock = () => FiveYears.now;
    await FiveYears.seed();
    // The markers are read again from storage (seed wrote them last).
    SyncService().resetTombstonesForTest();
  });
  tearDownAll(() {
    RecordStore.useInMemorySqliteForTest(false);
    LogicalDateHelper.clock = DateTime.now;
  });

  test('cold load of tasks, plan and habits', () async {
    final rssBefore = ProcessInfo.currentRss;
    final sw = Stopwatch()..start();
    await TasksStorageService().reloadFromStorage();
    await HabitsStorageService().reloadFromStorage();
    sw.stop();
    reportTime('5y: cold load of tasks, plan, habits', sw);
    debugPrint('[stress] 5y: RSS change on load: '
        '${((ProcessInfo.currentRss - rssBefore) / 1048576).toStringAsFixed(1)} MB '
        '(noisy, for reference only)');

    final tasks = TasksStorageService();
    expect(tasks.allTasks.length,
        7 * FiveYears.tasksPerDay + FiveYears.overdueTasks);
    expect(tasks.allSlots.length, FiveYears.days * FiveYears.slotsPerDay);
    expect(_markedDays(), greaterThan(0));
    expect(sw.elapsedMilliseconds, lessThan(StressLimits.fiveYearLoadMs));
  });

  test('what the stores keep in memory (JSON size of the caches)', () {
    final tasks = TasksStorageService();
    int bytes(Iterable<Map<String, dynamic>> rows) =>
        utf8.encode(jsonEncode(rows.toList())).length;
    final t = bytes(tasks.allTasks.map((e) => e.toMap()));
    final s = bytes(tasks.allSlots.map((e) => e.toMap()));
    // Habit marks live as day strings in one set per habit (no record
    // objects since session 5): ~10 bytes of text per day.
    final l = _markedDays() * 10;
    String mb(int b) => (b / 1048576).toStringAsFixed(1);
    debugPrint('[stress] 5y: in memory: tasks ${mb(t)} MB '
        '(${tasks.allTasks.length}), plan ${mb(s)} MB '
        '(${tasks.allSlots.length}), habit days ~${mb(l)} MB '
        '(${_markedDays()}); total ${mb(t + s + l)} MB');
    // Kept as a number to compare with session 5, not a limit: today
    // everything is in memory by design.
    expect(t + s + l, greaterThan(0));
  });

  test('statistics: this month and the whole year', () {
    final today = LogicalDateHelper.currentLogicalDate();
    final month = Stopwatch()..start();
    final m = MonthStats.compute(today);
    month.stop();
    final year = Stopwatch()..start();
    for (var i = 0; i < 12; i++) {
      MonthStats.compute(DateTime(today.year, today.month - i));
    }
    year.stop();
    reportTime('5y: statistics of one month', month);
    reportTime('5y: statistics of 12 months', year);
    expect(m.habitPossible, greaterThan(0));
    expect(year.elapsedMilliseconds, lessThan(StressLimits.fiveYearStatsYearMs));
  });

  test('Deep Work: 20 sessions saved on top of 3 000', () async {
    final sw = Stopwatch()..start();
    for (var i = 0; i < 20; i++) {
      await DeepWorkService().recordSession(DeepWorkSession(
        id: 'dw_new_$i',
        taskGoal: 'New $i',
        durationMinutes: 25,
        completedMinutes: 25,
        startedAt: FiveYears.now,
        endedAt: FiveYears.now,
        isCompleted: true,
      ));
    }
    sw.stop();
    reportTime('5y: 20 Deep Work sessions saved', sw);
    final all = await DeepWorkService().getCompletedSessions();
    expect(all.length, FiveYears.deepWorkSessions + 20);
    expect(sw.elapsedMilliseconds / 20,
        lessThan(StressLimits.fiveYearOneDeepWorkMs));
  });

  test('500 habit marks offline (day changes wait for the network)',
      () async {
    final store = HabitsStorageService();
    final sw = Stopwatch()..start();
    for (var i = 0; i < 500; i++) {
      await store.toggleHabitCompletion('h_${i % FiveYears.habitCount}');
    }
    sw.stop();
    reportTime('5y: 500 habit marks', sw);
    expect(SyncService().isConfigured, isFalse);
    expect(sw.elapsedMilliseconds / 500,
        lessThan(StressLimits.fiveYearOneHabitMarkMs));
  });

  test('200 task deletes offline with 2 000 delete markers', () async {
    final store = TasksStorageService();
    final ids = [for (var i = 0; i < 200; i++) 'overdue_$i'];
    final sw = Stopwatch()..start();
    for (final id in ids) {
      await store.deleteTask(id);
    }
    sw.stop();
    reportTime('5y: 200 task deletes (taps)', sw);
    expect(store.allTasks.any((t) => t.id == ids.first), isFalse);
    expect(sw.elapsedMilliseconds / 200,
        lessThan(StressLimits.fiveYearOneDeleteMs));
  });

  // The taps above send the delete to SyncService without waiting. The
  // two tests below wait for that work: the delete marker or the day change
  // is stored before the next one (what session 3 of the plan changes).

  test('sync: 200 delete markers stored, with 2 000 already there', () async {
    final sw = Stopwatch()..start();
    for (var i = 0; i < 200; i++) {
      await SyncService().deleteTask('sync_gone_$i');
    }
    sw.stop();
    reportTime('5y: 200 delete markers stored', sw);
    expect(SyncService().isDeletedForTest('task', 'sync_gone_0'), isTrue);
    expect(SyncService().isDeletedForTest('task', 'sync_gone_199'), isTrue);
    // The old markers were loaded, not lost.
    expect(SyncService().isDeletedForTest('task', 'gone_0'), isTrue);
    expect(sw.elapsedMilliseconds / 200,
        lessThan(StressLimits.fiveYearOneMarkerMs));
  });

  test('sync: 500 habit day changes queued offline', () async {
    final today = LogicalDateHelper.currentLogicalDate();
    final sw = Stopwatch()..start();
    for (var i = 0; i < 500; i++) {
      await SyncService().pushHabitLog(HabitLogRecord(
        id: 'q_$i',
        habitId: 'h_${i % FiveYears.habitCount}',
        logicalDate: LogicalDateHelper.formatKey(
            LogicalDateHelper.addDays(today, -(i ~/ FiveYears.habitCount))),
      ));
    }
    sw.stop();
    reportTime('5y: 500 habit day changes queued', sw);
    expect(SyncService().dayOpsForTest.length, greaterThanOrEqualTo(17));
    expect(sw.elapsedMilliseconds / 500,
        lessThan(StressLimits.fiveYearOneDayOpMs));
  });

  test('sync: 11 000 delete markers at once (deleteTasks)', () async {
    final ids = [for (var i = 0; i < 11000; i++) 'bulk_gone_$i'];
    final sw = Stopwatch()..start();
    await SyncService().deleteTasks(ids);
    sw.stop();
    reportTime('5y: 11 000 delete markers in one batch', sw);
    expect(SyncService().isDeletedForTest('task', 'bulk_gone_10999'), isTrue);
    expect(sw.elapsedMilliseconds, lessThan(StressLimits.fiveYearBulk11kMs));
  });

  test('bulk clean-up: 1 000 tasks done on past days, purged on load',
      () async {
    final store = TasksStorageService();
    final today = LogicalDateHelper.currentLogicalDate();
    await store.saveTasks(
        [...store.allTasks, ...FiveYears.donePastTasks(today, 1000)]);
    final rssBefore = ProcessInfo.currentRss;
    final sw = Stopwatch()..start();
    await store.reloadFromStorage();
    sw.stop();
    reportTime('5y: load that purges 1 000 done tasks', sw);
    debugPrint('[stress] 5y: RSS change on that load: '
        '${((ProcessInfo.currentRss - rssBefore) / 1048576).toStringAsFixed(1)} MB '
        '(noisy, for reference only)');
    expect(store.allTasks.any((t) => t.id.startsWith('done_')), isFalse);
    expect(sw.elapsedMilliseconds, lessThan(StressLimits.fiveYearPurge1000Ms));
  });
}
