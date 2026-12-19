import 'dart:convert';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    RecordStore.useInMemorySqliteForTest(true);
    LogicalDateHelper.clock = () => DateTime(2026, 12, 11, 10, 0);
  });

  tearDown(() {
    RecordStore.useInMemorySqliteForTest(false);
    LogicalDateHelper.clock = DateTime.now;
  });

  test('readRowStrings preserves order and _RowSig detects diffs/deletes',
      () async {
    await RecordStore.writeList(RecordStore.tasks, [
      {'id': 'a', 'title': 'One'},
      {'id': 'b', 'title': 'Two'},
      {'id': 'c', 'title': 'Three'},
    ]);

    final rows1 = await RecordStore.readRowStrings(RecordStore.tasks);
    expect(rows1, isNotNull);
    expect(rows1!.length, 3);
    expect(jsonDecode(rows1[0])['id'], 'a');
    expect(jsonDecode(rows1[2])['id'], 'c');

    // Modify 'b', delete 'a', keep 'c'
    await RecordStore.writeList(RecordStore.tasks, [
      {'id': 'b', 'title': 'Two updated'},
      {'id': 'c', 'title': 'Three'},
    ]);

    final rows2 = await RecordStore.readRowStrings(RecordStore.tasks);
    expect(rows2!.length, 2);
    expect(jsonDecode(rows2[0])['title'], 'Two updated');
    expect(jsonDecode(rows2[1])['id'], 'c');

    // writeRows single update + prepend
    await RecordStore.writeRows(
      RecordStore.tasks,
      upserts: [
        {'id': 'z', 'title': 'Prepended'},
      ],
      deleteIds: ['c'],
      all: () => const [],
      prepend: true,
    );
    final rows3 = await RecordStore.readRowStrings(RecordStore.tasks);
    expect(rows3!.length, 2);
    expect(jsonDecode(rows3[0])['id'], 'z');
    expect(jsonDecode(rows3[1])['id'], 'b');
  });

  test('TasksStorageService skips corrupt rows via readRowStrings and keeps backup',
      () async {
    await RecordStore.writeRows(
      RecordStore.slots,
      upserts: [
        ScheduleSlotItem(
          id: 's1',
          title: 'Good',
          startTime: '09:00',
          endTime: '10:00',
          logicalDate: '2026-12-11',
          category: 'General',
          iconCodePoint: 0,
          colorHex: '#8EA2F7',
        ).toMap(),
      ],
      all: () => const [],
    );
    // Inject a corrupt row directly into SQLite via writeRows raw-ish map
    await RecordStore.writeRows(
      RecordStore.slots,
      upserts: [
        {'id': 'bad_slot', 'title': 12345}, // missing startTime -> fromMap fails
      ],
      all: () => const [],
    );

    final svc = TasksStorageService();
    await svc.reloadFromStorage();
    expect(svc.allSlots.map((s) => s.id), ['s1']);
    expect(await RecordStore.readText('${RecordStore.slots}_backup'), isNotNull);
  });

  test('purgeCompletedTasksFromPastDays does not rewrite slots', () async {
    final svc = TasksStorageService();
    await svc.reloadFromStorage();
    await svc.addScheduleSlot(
      ScheduleSlotItem(
        id: 'slot_1',
        title: 'Slot',
        startTime: '09:00',
        endTime: '10:00',
        logicalDate: '2026-12-11',
        category: 'General',
        iconCodePoint: 0,
        colorHex: '#8EA2F7',
      ),
    );
    await svc.addTask(
      TaskItem(
        id: 'old_done',
        title: 'Done yesterday',
        logicalDate: '2026-12-10',
        isCompleted: true,
        completedAtDate: '2026-12-10',
        updatedAt: DateTime.utc(2026, 12, 10),
      ),
    );

    await svc.checkAndPurgeCompletedPastTasks();
    expect(svc.allTasks, isEmpty);
    expect(svc.allSlots.map((s) => s.id), ['slot_1']);
  });
}
