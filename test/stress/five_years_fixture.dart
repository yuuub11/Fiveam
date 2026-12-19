import 'dart:convert';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';

/// Five years of an active user, the same every run (no randomness):
/// the "before / after" numbers of the longevity plan
/// (docs/longevity-plan.md) are measured on this data.
///
/// Sizes (chosen as a heavy but real user):
/// - 6 plan slots per day (~11 000); tasks: the last week (6 per day)
///   and 300 never finished (done ones are purged daily by the app);
/// - 30 habits, each done on ~70 % of days (~38 000 marks);
/// - 3 000 Deep Work sessions (about 1.6 per day);
/// - 2 000 delete markers less than 400 days old.
class FiveYears {
  FiveYears._();

  static const days = 5 * 365 + 1; // 2026-12-03 back to 2021-12-03
  static const tasksPerDay = 6;
  static const overdueTasks = 300;
  static const slotsPerDay = 6;
  static const habitCount = 30;
  static const deepWorkSessions = 3000;
  static const tombstones = 2000;

  /// The fixed "now" of every test that uses this data.
  static final now = DateTime(2026, 12, 3, 12);

  static String _day(DateTime today, int back) =>
      LogicalDateHelper.formatKey(LogicalDateHelper.addDays(today, -back));

  /// Tasks as they stay after five years: a task done on an earlier day
  /// is purged at the day change (TasksStorageService
  /// .purgeCompletedTasksFromPastDays), so only the last week and the
  /// never-finished tasks are left. 6 per day for 7 days, 300 overdue.
  static List<TaskItem> tasks(DateTime today) => [
        for (var d = 0; d < 7; d++)
          for (var i = 0; i < tasksPerDay; i++)
            TaskItem(
              id: 'task_${d}_$i',
              title: 'Задача $i дня $d',
              logicalDate: _day(today, d),
              // Only today's may be done (older done ones are purged).
              isCompleted: d == 0 && i.isEven,
              updatedAt: now,
            ),
        for (var i = 0; i < overdueTasks; i++)
          TaskItem(
            id: 'overdue_$i',
            title: 'Прострочена $i',
            logicalDate: _day(today, 7 + i * (days - 8) ~/ overdueTasks),
            updatedAt: now,
          ),
      ];

  /// [count] tasks done on past days: what a backup restore or a long
  /// unopened app brings, purged at once on the next load.
  static List<TaskItem> donePastTasks(DateTime today, int count) => [
        for (var i = 0; i < count; i++)
          TaskItem(
            id: 'done_$i',
            title: 'Виконана $i',
            logicalDate: _day(today, 1 + i % 300),
            isCompleted: true,
            updatedAt: now,
          ),
      ];

  static List<ScheduleSlotItem> slots(DateTime today) => [
        for (var d = 0; d < days; d++)
          for (var i = 0; i < slotsPerDay; i++)
            ScheduleSlotItem(
              id: 'slot_${d}_$i',
              logicalDate: _day(today, d),
              startTime: '${(8 + i * 2).toString().padLeft(2, '0')}:00',
              endTime: '${(9 + i * 2).toString().padLeft(2, '0')}:30',
              title: 'Пара $i',
              category: '',
              iconCodePoint: 0,
              colorHex: '#4F6BFF',
            ),
      ];

  static List<StoredHabit> habits(DateTime today) => [
        for (var h = 0; h < habitCount; h++)
          StoredHabit(
            id: 'h_$h',
            title: 'Звичка $h',
            category: '',
            colorHex: '#4f6bff',
            iconCodePoint: 1,
            frequency: h % 3 == 0 ? 3 : 7,
            createdAt: LogicalDateHelper.addDays(today, -days),
          ),
      ];

  static List<HabitLogRecord> habitLogs(DateTime today) => [
        for (var h = 0; h < habitCount; h++)
          for (var d = 0; d < days; d++)
            // ~70 % of days: skip 3 of every 10.
            if ((d * 7 + h) % 10 >= 3)
              HabitLogRecord(
                id: 'h_${h}_${_day(today, d)}',
                habitId: 'h_$h',
                logicalDate: _day(today, d),
              ),
      ];

  static List<Map<String, dynamic>> deepWork() => [
        // Newest first, as DeepWorkService stores them.
        for (var i = 0; i < deepWorkSessions; i++)
          DeepWorkSession(
            id: 'dw_$i',
            taskGoal: 'Фокус $i',
            durationMinutes: 50,
            completedMinutes: 50,
            startedAt: now.subtract(Duration(hours: 14 * i)),
            endedAt: now.subtract(Duration(hours: 14 * i - 1)),
            isCompleted: true,
          ).toMap(),
      ];

  /// Delete markers as SyncService keeps them ({"kind:id": epoch ms}),
  /// spread over the last 390 days.
  static String tombstoneJson() => jsonEncode({
        for (var i = 0; i < tombstones; i++)
          'task:gone_$i': now
              .subtract(Duration(hours: i * 390 * 24 ~/ tombstones))
              .millisecondsSinceEpoch,
      });

  /// Writes all of it through the real stores (SQLite in memory).
  /// Call SyncService().resetTombstonesForTest() after it: the stores'
  /// saves below may load the markers before they are written.
  static Future<void> seed() async {
    final today = LogicalDateHelper.currentLogicalDate();
    final tasksStore = TasksStorageService();
    await tasksStore.reloadFromStorage();
    await tasksStore.saveTasks(tasks(today));
    await tasksStore.saveScheduleSlots(slots(today));

    final habitsStore = HabitsStorageService();
    await habitsStore.init();
    await habitsStore.clearAllHabitsData();
    await habitsStore.saveAllHabits(habits(today));
    await habitsStore.saveAllLogs(habitLogs(today));

    await RecordStore.writeList(RecordStore.deepWorkSessions, deepWork());
    await RecordStore.writeText('sync_tombstones_v1', tombstoneJson());
  }
}
