import 'dart:convert';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Single plan items and new tasks are written as one row (SQLite). The
/// lists must come back in the same order after a reload, and the backup
/// export must hold the same records.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    LogicalDateHelper.clock = () => DateTime(2026, 11, 11, 12);
    SharedPreferences.setMockInitialValues({});
    RecordStore.useInMemorySqliteForTest(true);
  });
  tearDown(() {
    RecordStore.useInMemorySqliteForTest(false);
    LogicalDateHelper.clock = DateTime.now;
  });

  TaskItem task(String id) => TaskItem(
    id: id,
    title: 'Task $id',
    logicalDate: '2026-11-11',
    updatedAt: DateTime(2026, 11, 11),
  );

  ScheduleSlotItem slot(String id, String start, {String? title}) =>
      ScheduleSlotItem(
        id: id,
        logicalDate: '2026-11-11',
        startTime: start,
        endTime: start,
        title: title ?? 'Slot $id',
        category: '',
        iconCodePoint: 0xe58b,
        colorHex: '#4F6BFF',
      );

  List<String> ids(String? json) => [
    for (final e in jsonDecode(json ?? '[]') as List) '${e['id']}',
  ];

  test('new tasks stay on top after a reload', () async {
    final store = TasksStorageService();
    await store.reloadFromStorage();
    for (final id in ['a', 'b', 'c']) {
      await store.addTask(task(id));
    }
    final before = store.allTasks.map((t) => t.id).toList();
    expect(before, ['c', 'b', 'a']);
    await store.reloadFromStorage();
    expect(store.allTasks.map((t) => t.id).toList(), before);
    final export = await RecordStore.exportAll();
    expect(ids(export[RecordStore.tasks]), before);
  });

  test('plan items come back sorted by time after single-row writes', () async {
    final store = TasksStorageService();
    await store.reloadFromStorage();
    await store.addScheduleSlot(slot('s1', '12:00'));
    await store.addScheduleSlot(slot('s2', '08:00'));
    await store.addScheduleSlot(slot('s3', '10:00'));
    await store.toggleScheduleSlot('s2');
    // Moved to the start of the day: its stored row keeps its old place.
    await store.updateScheduleSlot(
      store.allSlots
          .firstWhere((s) => s.id == 's1')
          .copyWith(startTime: '06:00', endTime: '06:30'),
    );
    await store.deleteScheduleSlot('s3');

    final before = store.allSlots.map((s) => s.id).toList();
    expect(before, ['s1', 's2']);
    await store.reloadFromStorage();
    expect(store.allSlots.map((s) => s.id).toList(), before);
    expect(store.allSlots.firstWhere((s) => s.id == 's2').isDone, isTrue);
    expect(store.allSlots.firstWhere((s) => s.id == 's1').startTime, '06:00');

    // The backup holds the same records (any order: sorted on load).
    final export = await RecordStore.exportAll();
    expect(ids(export[RecordStore.slots]).toSet(), before.toSet());
  });

  test('prepend keeps several new rows in their order', () async {
    await RecordStore.writeList(RecordStore.tasks, [
      {'id': 'x'},
    ]);
    await RecordStore.writeRows(
      RecordStore.tasks,
      upserts: [
        {'id': 'n1'},
        {'id': 'n2'},
      ],
      all: () => const [],
      prepend: true,
    );
    expect(ids(await RecordStore.readJson(RecordStore.tasks)), [
      'n1',
      'n2',
      'x',
    ]);
  });
}
