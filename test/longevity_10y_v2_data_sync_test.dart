import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:daily_tracker_app/core/utils/server_clock.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/app_data_service.dart';
import 'package:daily_tracker_app/data/services/corrupt_copy.dart';
import 'package:daily_tracker_app/data/services/deep_work_service.dart';
import 'package:daily_tracker_app/data/services/sync_account_switch.dart';
import 'package:daily_tracker_app/data/services/ui_prefs_service.dart';
import 'package:daily_tracker_app/data/services/subject_tasks_service.dart';
import 'package:daily_tracker_app/data/services/sync_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('longevity_v2_test_');
    RecordStore.useInMemorySqliteForTest(true);
    ServerClock.resetForTest();
  });

  tearDown(() async {
    RecordStore.useInMemorySqliteForTest(false);
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('keepCorruptCopy stores in RecordStore.texts and not SharedPreferences',
      () async {
    final prefs = await SharedPreferences.getInstance();
    await keepCorruptCopy(prefs, 'habits_v3', '{"broken":true}');

    expect(prefs.getString('habits_v3_backup'), isNull);
    expect(await RecordStore.readText('habits_v3_backup'), '{"broken":true}');
  });

  test('RecordStore.checkpoint() completes without error', () async {
    await RecordStore.writeText('k1', 'v1');
    await RecordStore.checkpoint();
    expect(await RecordStore.readText('k1'), 'v1');
  });

  test('TasksStorageService exposes UnmodifiableListView for allTasks/allSlots',
      () async {
    final store = TasksStorageService();
    expect(store.allTasks, isA<UnmodifiableListView>());
    expect(store.allSlots, isA<UnmodifiableListView>());
    expect(store.slotsForDate('2026-01-01'), isEmpty);
    expect(store.slotsInMonth(2026, 1), isEmpty);
    expect(store.slotById('missing'), isNull);
  });

  test('AppDataService exports 3.1 with native collections and restores it',
      () async {
    final appData = AppDataService();
    final jsonStr = await appData.exportFullBackupJson();
    final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;

    expect(decoded['version'], '3.1');
    expect(decoded['collections'], isA<Map<String, dynamic>>());

    final ok = await appData.restoreFullBackupJson(
      jsonStr,
      restampAndPush: false,
    );
    expect(ok, isTrue);
  });

  test('AccountSwitch.backupAndClearLocal clears user-scoped KV keys',
      () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('goals', 'g');
    await prefs.setString('group_code', 'KP-11');
    await prefs.setString('hidden_subjects', '["Math"]');
    await prefs.setString('kpi_zoom_links_v1', '{}');
    await prefs.setString('kpi_custom_lessons_v1', '[]');
    await prefs.setString('item_categories_tasks', '{}');
    await prefs.setString('sync_unparsed_since_v1', '{}');
    await prefs.setBool('ui_numeric_dates', true);
    await prefs.setString(UiPrefsService.appIconKey, 'light');
    await DeepWorkService().setAllowedApps(['com.example.chat']);

    final ok = await AccountSwitch.backupAndClearLocal(
      prefs,
      'sync_account_switch_backup_v1_u1',
      (_) {},
    );
    expect(ok, isTrue);
    expect(prefs.getString('goals'), isNull);
    expect(prefs.getString('group_code'), isNull);
    expect(prefs.getString('hidden_subjects'), isNull);
    expect(prefs.getString('kpi_zoom_links_v1'), isNull);
    expect(prefs.getString('kpi_custom_lessons_v1'), isNull);
    expect(prefs.getString('item_categories_tasks'), isNull);
    expect(prefs.getString('sync_unparsed_since_v1'), isNull);
    expect(prefs.get('ui_numeric_dates'), isNull);
    expect(prefs.getString(UiPrefsService.appIconKey), 'light');
    expect(await DeepWorkService().getAllowedApps(), isEmpty);
  });

  test('TasksStorageService slot indexes stay fresh across all mutations',
      () async {
    final store = TasksStorageService();
    await store.clearAll();
    const d1 = '2026-12-12';
    const d2 = '2026-12-13';
    final s1 = ScheduleSlotItem(
      id: 'slot_idx_1',
      title: 'Deep work',
      category: 'Work',
      colorHex: '#FF4CAF50',
      iconCodePoint: 0xe88a,
      startTime: '09:00',
      endTime: '10:00',
      logicalDate: d1,
      updatedAt: DateTime.utc(2026, 12, 12, 9),
    );
    await store.addScheduleSlot(s1);
    expect(store.slotsForDate(d1).map((s) => s.id), ['slot_idx_1']);
    expect(store.slotsInMonth(2026, 12).map((s) => s.id), ['slot_idx_1']);
    expect(store.slotById('slot_idx_1')?.title, 'Deep work');

    await store.toggleScheduleSlot('slot_idx_1');
    expect(store.slotById('slot_idx_1')?.isDone, isTrue);

    await store.updateScheduleSlot(
      store.slotById('slot_idx_1')!.copyWith(title: 'Updated', logicalDate: d2),
    );
    expect(store.slotsForDate(d1), isEmpty);
    expect(store.slotsForDate(d2).map((s) => s.title), ['Updated']);

    await store.deleteScheduleSlot('slot_idx_1');
    expect(store.slotsForDate(d2), isEmpty);
    expect(store.slotById('slot_idx_1'), isNull);
  });

  test('AppDataService v3.1 restore respects restampAndPush flag', () async {
    final tasksStore = TasksStorageService();
    await tasksStore.clearAll();
    final oldStamp = DateTime.utc(2024, 1, 1, 12);
    await tasksStore.saveTasks([
      TaskItem(
        id: 't_v31',
        title: 'Task',
        category: 'Work',
        logicalDate: '2026-12-12',
        updatedAt: oldStamp,
      ),
    ]);
    final json = await AppDataService().exportFullBackupJson();

    await tasksStore.clearAll();
    expect(
      await AppDataService().restoreFullBackupJson(json, restampAndPush: false),
      isTrue,
    );
    expect(tasksStore.allTasks.single.updatedAt.toUtc(), oldStamp);

    await tasksStore.clearAll();
    expect(
      await AppDataService().restoreFullBackupJson(json, restampAndPush: true),
      isTrue,
    );
    expect(tasksStore.allTasks.single.updatedAt.isAfter(oldStamp), isTrue);
  });

  test('SubjectTasksService loadFailed guard blocks overwriting corrupt data',
      () async {
    RecordStore.useInMemorySqliteForTest(false);
    SharedPreferences.setMockInitialValues({
      RecordStore.subjectTasks: '{broken',
    });
    final svc = SubjectTasksService();
    await svc.init();
    expect(svc.loadFailed, isTrue);

    await svc.addTask(
      SubjectTask(
        id: 'sub_guard_1',
        subjectName: 'Math',
        title: 'HW',
        dueDate: DateTime.utc(2026, 12, 20),
        createdAt: DateTime.utc(2026, 12, 12),
      ),
    );
    expect(svc.allTasks, isEmpty);
    expect(
      (await SharedPreferences.getInstance()).getString(RecordStore.subjectTasks),
      '{broken',
    );
    await svc.clearAllTasks();
    expect(svc.loadFailed, isFalse);
  });

  test('Compact toMap omits null and default fields with lossless round-trip',
      () {
    final now = DateTime.utc(2026, 12, 12, 10);
    final task = TaskItem(
      id: 't_compact',
      title: 'Read',
      logicalDate: '2026-12-12',
      updatedAt: now,
    );
    final tMap = task.toMap();
    expect(tMap.containsKey('description'), isFalse);
    expect(tMap.containsKey('is_completed'), isFalse);
    expect(tMap.containsKey('priority'), isFalse);
    expect(tMap.containsKey('category'), isFalse);
    expect(tMap.containsKey('duration_minutes'), isFalse);
    final tBack = TaskItem.fromMap(tMap);
    expect(tBack.title, 'Read');
    expect(tBack.priority, PriorityLevel.medium);
    expect(tBack.category, 'General');
    expect(tBack.durationMinutes, 30);
    expect(tBack.isCompleted, isFalse);

    final slot = ScheduleSlotItem(
      id: 's_compact',
      title: 'Focus',
      category: 'Загальне',
      colorHex: '#4F6BFF',
      iconCodePoint: 0xe58b,
      startTime: '09:00',
      endTime: '10:00',
      logicalDate: '2026-12-12',
      updatedAt: now,
    );
    final sMap = slot.toMap();
    expect(sMap.containsKey('isDone'), isFalse);
    expect(sMap.containsKey('alarmEnabled'), isFalse);
    expect(sMap.containsKey('linkedTaskId'), isFalse);
    expect(sMap.containsKey('calendarEventId'), isFalse);
    final sBack = ScheduleSlotItem.fromMap(sMap);
    expect(sBack.title, 'Focus');
    expect(sBack.isDone, isFalse);
    expect(sBack.alarmEnabled, isTrue);

    final sub = SubjectTask(
      id: 'sub_compact',
      subjectName: 'Math',
      title: 'Lab 1',
      dueDate: now,
      createdAt: now,
      updatedAt: now,
    );
    final subMap = sub.toMap();
    expect(subMap.containsKey('description'), isFalse);
    expect(subMap.containsKey('status'), isFalse);
    expect(SubjectTask.fromMap(subMap).status, SubjectTaskStatus.notStarted);
  });

  test('SyncService.needsPullFromDigest skips unchanged tables', () {
    final sync = SyncService();
    sync.cursorsForTest['task'] = '2026-12-12T10:00:00.000Z';
    sync.cursorsForTest['slot'] = '2026-12-12T10:00:00.000Z';
    sync.cursorsForTest['archive'] = '2026-12-12T10:00:00.000Z';

    final digest = <String, dynamic>{
      'tasks': '2026-12-12T10:00:00.000Z',
      'slots': '2026-12-12T10:05:00.000Z',
      'archive': null,
      'habits': '2026-12-12T09:00:00.000Z',
    };

    expect(sync.needsPullFromDigest(null, 'tasks', 'task'), isTrue);
    expect(sync.needsPullFromDigest({'kv': null}, 'kv', 'none'), isFalse);
    expect(sync.needsPullFromDigest({}, 'kv', 'none'), isTrue);
    expect(sync.needsPullFromDigest(digest, 'tasks', 'task'), isFalse);
    expect(sync.needsPullFromDigest(digest, 'slots', 'slot'), isTrue);
    expect(sync.needsPullFromDigest(digest, 'archive', 'archive'), isFalse);
    expect(sync.needsPullFromDigest(digest, 'habits', 'habit'), isTrue);
  });
}
