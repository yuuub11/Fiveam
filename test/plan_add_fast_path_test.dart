import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

ScheduleSlotItem _slot(String id, String start, {String title = 'Item'}) =>
    ScheduleSlotItem(
      id: id,
      logicalDate: '2026-12-03',
      startTime: start,
      endTime: '23:00',
      title: title,
      category: '',
      iconCodePoint: 0,
      colorHex: '#4F6BFF',
    );

/// Adding a plan item inserts it in order (no full sort) and runs the task
/// migration only when a task is affected: the results must be the same.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LogicalDateHelper.clock = () => DateTime(2026, 12, 3, 12);
  });
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  bool sorted(List<ScheduleSlotItem> l) {
    for (var i = 1; i < l.length; i++) {
      if (LogicalDateHelper.compareTimes(l[i - 1].startTime, l[i].startTime) >
          0) {
        return false;
      }
    }
    return true;
  }

  test('an add after an unsorted restore leaves the plan sorted', () async {
    final store = TasksStorageService();
    await store.init();
    await store.saveScheduleSlots(
        [_slot('c', '15:00'), _slot('a', '07:00'), _slot('b', '10:00')]);
    await store.addScheduleSlot(_slot('d', '09:00'));
    final times = [
      for (final s in store.allSlots)
        if (['a', 'b', 'c', 'd'].contains(s.id)) s.startTime
    ];
    expect(times, ['07:00', '09:00', '10:00', '15:00']);
    expect(sorted(store.allSlots), isTrue);
  });

  test('a new plan item keeps a task of the same title, not a linked one',
      () async {
    final store = TasksStorageService();
    await store.init();
    await store.addTask(TaskItem(
      id: 'gym_task',
      title: 'Gym',
      logicalDate: '2026-12-03',
      category: '',
      updatedAt: DateTime(2026, 12, 3, 10),
    ));
    expect(store.allTasks.any((t) => t.id == 'gym_task'), isTrue);
    await store.addScheduleSlot(_slot('gym_slot', '18:00', title: ' gym '));
    expect(store.allTasks.any((t) => t.id == 'gym_task'), isTrue);
    await store.addScheduleSlot(_slot('slot_gym_task', '20:00', title: 'Gym'));
    expect(store.allTasks.any((t) => t.id == 'gym_task'), isFalse);
    // Another day's task with the same title stays.
    await store.addTask(TaskItem(
      id: 'gym_other_day',
      title: 'Gym',
      logicalDate: '2026-12-04',
      category: '',
      updatedAt: DateTime(2026, 12, 3, 10),
    ));
    await store.addScheduleSlot(_slot('other', '19:00', title: 'Read'));
    expect(store.allTasks.any((t) => t.id == 'gym_other_day'), isTrue);
  });
}
