import 'package:flutter/foundation.dart';

import '../../domain/models/habit.dart';
import '../../domain/models/planner_entities.dart';
import '../../domain/models/schedule_slot.dart';

abstract interface class SyncPort {
  static late SyncPort instance;

  ValueListenable<String?> get cloudLimit;

  Future<void> pushTask(TaskItem task);
  Future<void> pushTasks(List<TaskItem> tasks);
  Future<void> deleteTask(String taskId);
  Future<void> deleteTasks(Iterable<String> taskIds);

  Future<void> pushSlot(ScheduleSlotItem slot);
  Future<void> pushSlots(List<ScheduleSlotItem> slots);
  Future<void> deleteSlot(String slotId);

  Future<void> pushHabit(StoredHabit habit);
  Future<void> deleteHabit(String habitId);
  Future<void> pushHabitLog(HabitLogRecord record);
  Future<void> deleteHabitLog(String habitId, String logicalDate);

  Future<void> pushHabitYears();

  Future<void> resyncAfterRestore();

  Future<void> pushSubjectTask(SubjectTask task);
  Future<void> pushSubjectTasks(List<SubjectTask> tasks);
  Future<void> deleteSubjectTask(String id);

  Future<bool Function(String id, Map<String, dynamic> data)> unsentTest(
    String kind,
  );

  Future<bool Function(String id)> deletedTest(String kind);
}
