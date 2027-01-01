@Tags(['stress'])
library;

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';

import '../two_device_fixture.dart';
import 'stress_limits.dart';

Future<void> _fill() async {
  final today = LogicalDateHelper.currentLogicalDate();
  String day(int back) =>
      LogicalDateHelper.formatKey(LogicalDateHelper.addDays(today, -back));
  final now = LogicalDateHelper.clock();
  final t = TasksStorageService();
  await t.saveTasks([
    for (var i = 0; i < 5000; i++)
      TaskItem(
          id: 'task_$i', title: 'Task $i', logicalDate: day(i % 300), updatedAt: now),
  ]);
  await t.addScheduleSlots([
    for (var i = 0; i < 1000; i++)
      ScheduleSlotItem(
        id: 'plan_$i',
        logicalDate: day(i % 100),
        startTime: '${(8 + i ~/ 100).toString().padLeft(2, '0')}:00',
        endTime: '${(8 + i ~/ 100).toString().padLeft(2, '0')}:30',
        title: 'Plan $i',
        category: '',
        iconCodePoint: 0,
        colorHex: '#4F6BFF',
      ),
  ]);
  final h = HabitsStorageService();
  await h.saveAllHabits([
    for (var i = 0; i < 20; i++)
      StoredHabit(
        id: 'habit_$i',
        title: 'Habit $i',
        category: '',
        colorHex: '#4f6bff',
        iconCodePoint: 1,
        repeatType: i.isEven ? 'Weekly' : 'Monthly',
        frequency: i.isEven ? 3 : 10,
        createdAt: LogicalDateHelper.addDays(today, -730),
        updatedAt: now,
      ),
  ]);
  await h.saveAllLogs([
    for (var i = 0; i < 20; i++)
      for (var d = 1; d < 730; d++)
        if ((d * 7 + i) % 5 < 3)
          HabitLogRecord(
              id: HabitLogRecord.idFor('habit_$i', day(d)),
              habitId: 'habit_$i',
              logicalDate: day(d)),
  ]);
}

Future<void> Function() _workOffline(int from) => () async {
      final t = TasksStorageService();
      for (var i = from; i < from + 400; i++) {
        await t.deleteTask('task_$i');
      }
      for (var i = from + 400; i < from + 450; i++) {
        await t.toggleTask('task_$i');
      }
      for (var i = 0; i < 20; i++) {
        await HabitsStorageService().toggleHabitCompletion('habit_$i',
            timestamp: DateTime(2026, 12, from == 0 ? 28 : 27, 12));
      }
    };

void main() {
  setUp(() {
    LogicalDateHelper.clock = () => DateTime(2026, 12, 28, 12);
  });

  tearDown(() {
    LogicalDateHelper.clock = DateTime.now;
  });

  test('two devices with large data end up the same', () async {
    final cloud = await FakeCloud.start();
    final now = DateTime(2026, 12, 28, 12);
    final a = await Device.start(cloud, now);
    final b = await Device.start(cloud, now);
    Future<void> same() async {
      final x = (await a.state()).toSet(), y = (await b.state()).toSet();
      expect(x.difference(y).take(3), isEmpty);
      expect(y.difference(x).take(3), isEmpty);
    }

    try {
      await a.offline();
      await a.on(_fill);
      await a.online();
      final sw = Stopwatch()..start();
      expect(await a.sync(), isTrue);
      reportTime('first upload', sw);
      sw.reset();
      expect(await b.sync(), isTrue);
      reportTime('first download', sw);
      await same();
      expect(cloud.ids('tasks'), hasLength(5000));

      await Future.wait([a.offline(), b.offline()]);
      await Future.wait([a.on(_workOffline(0)), b.on(_workOffline(1000))]);
      await Future.wait([a.online(), b.online()]);
      sw.reset();
      expect(await Future.wait([a.sync(), b.sync()]), [true, true]);
      expect(await a.sync(), isTrue);
      expect(await b.sync(), isTrue);
      reportTime('both after offline work', sw);
      final s = await a.state();
      await same();
      expect(s.where((x) => x.startsWith('task ')), hasLength(4200));
      expect(s.where((x) => x.startsWith('slot ')), hasLength(1000));
      expect(s.where((x) => x.startsWith('task ') && x.endsWith(' true')),
          hasLength(100));
      expect(cloud.ids('tasks'), hasLength(4200));

      final n = cloud.requests;
      await a.sync();
      expect(cloud.requests - n, lessThan(10));
    } finally {
      a.stop();
      b.stop();
      await cloud.stop();
    }
  });
}
