import 'package:flutter/foundation.dart';

import '../../domain/models/habit.dart';
import '../../domain/models/planner_entities.dart';
import '../../domain/models/schedule_slot.dart';

/// What the stores need from cloud sync. They use this, not SyncService:
/// sync reads the stores, so a direct import would be a circle.
abstract interface class SyncPort {
  /// Set by SyncService.register() at the start of the app.
  static late SyncPort instance;

  /// The quota message while the server takes no more data.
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

  /// Merges every local habit day into the cloud (after a backup restore).
  Future<void> pushHabitYears();

  /// After a backup restore: reads the whole cloud again, so records made
  /// after the backup come back and all devices stay the same.
  Future<void> resyncAfterRestore();

  Future<void> pushSubjectTask(SubjectTask task);
  Future<void> pushSubjectTasks(List<SubjectTask> tasks);
  Future<void> deleteSubjectTask(String id);

  /// A test for records of [kind] that the cloud does not have yet.
  Future<bool Function(String id, Map<String, dynamic> data)> unsentTest(
    String kind,
  );
}
