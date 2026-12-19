import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/subject_tasks_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LogicalDateHelper.clock = () => DateTime(2026, 12, 3, 12);
  });
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  test('KPI task reminder ids stay in their own range', () {
    for (final id in ['a', 'voice_kpi_1', 'task-42', 'Лаба 3']) {
      final r = SubjectTasksService.deadlineReminderId(id);
      // The wide KPI range (stable_hash.dart): apart from plan items,
      // plan-task deadlines, goals and habits.
      expect(r, inInclusiveRange(1400000000, 1699999999));
      expect(SubjectTasksService.legacyDeadlineReminderId(id),
          inInclusiveRange(800000, 889999));
      expect(r, SubjectTasksService.deadlineReminderId(id),
          reason: 'stable between calls');
    }
  });

  test('a KPI task and a plan task with one id get different reminders', () {
    expect(SubjectTasksService.deadlineReminderId('same_id'),
        isNot(TasksStorageService.kpiReminderId('same_id')));
  });

  test('saving tasks without the alarm service ready does not throw',
      () async {
    final s = SubjectTasksService();
    await s.clearAllTasks();
    final task = SubjectTask(
      id: 'k1',
      subjectName: 'Фізика',
      title: 'Лаба 2',
      dueDate: DateTime(2026, 12, 5),
      status: SubjectTaskStatus.notStarted,
      createdAt: DateTime(2026, 12, 3),
    );
    await s.addTask(task);
    await s.updateTaskStatus('k1', SubjectTaskStatus.completed);
    await s.resyncAlarms();
    await s.deleteTask('k1');
    expect(s.allTasks, isEmpty);
  });
}
