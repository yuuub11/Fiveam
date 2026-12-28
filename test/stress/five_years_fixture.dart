import 'dart:convert';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';

class FiveYears {
  FiveYears._();

  static const days = 5 * 365 + 1;
  static const tasksPerDay = 6;
  static const overdueTasks = 300;
  static const slotsPerDay = 6;
  static const habitCount = 30;
  static const deepWorkSessions = 3000;
  static const tombstones = 2000;

  static final now = DateTime(2026, 12, 3, 12);

  static String _day(DateTime today, int back) =>
      LogicalDateHelper.formatKey(LogicalDateHelper.addDays(today, -back));

  static List<TaskItem> tasks(DateTime today) => [
        for (var d = 0; d < 7; d++)
          for (var i = 0; i < tasksPerDay; i++)
            TaskItem(
              id: 'task_${d}_$i',
              title: 'Задача $i дня $d',
              logicalDate: _day(today, d),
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
            if ((d * 7 + h) % 10 >= 3)
              HabitLogRecord(
                id: 'h_${h}_${_day(today, d)}',
                habitId: 'h_$h',
                logicalDate: _day(today, d),
              ),
      ];

  static List<Map<String, dynamic>> deepWork() => [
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

  static String tombstoneJson() => jsonEncode({
        for (var i = 0; i < tombstones; i++)
          'task:gone_$i': now
              .subtract(Duration(hours: i * 390 * 24 ~/ tombstones))
              .millisecondsSinceEpoch,
      });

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
