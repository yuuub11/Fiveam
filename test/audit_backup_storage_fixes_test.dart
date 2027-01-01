import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:daily_tracker_app/core/utils/error_log.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/app_data_service.dart';
import 'package:daily_tracker_app/data/services/backup_export.dart';
import 'package:daily_tracker_app/data/services/backup_service.dart';
import 'package:daily_tracker_app/data/services/external_calendar_service.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

TaskItem _task(String id) => TaskItem(
      id: id,
      title: 'Task $id',
      logicalDate: '2026-12-07',
      updatedAt: DateTime(2026, 12, 7),
    );

ScheduleSlotItem _slot(String id, {String? calendarEventId}) =>
    ScheduleSlotItem(
      id: id,
      logicalDate: '2026-12-07',
      startTime: '09:00',
      endTime: '10:00',
      title: 'Slot $id',
      category: 'Study',
      iconCodePoint: 0xe58b,
      colorHex: '#4F6BFF',
      calendarEventId: calendarEventId,
      updatedAt: DateTime(2026, 12, 7),
    );

StoredHabit _habit(String id) => StoredHabit(
      id: id,
      title: 'Habit $id',
      description: '',
      category: 'Health',
      colorHex: '#4F46E5',
      iconCodePoint: 0xe838,
      frequencyLabel: 'Daily',
      streakDays: 0,
      routine: '',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('backup validation and cross-account scrubbing', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      ErrorLog.clearForTest();
      RecordStore.failWritesForTest = false;
      backupOwnerIdOverrideForTest = null;
      RecordStore.useInMemorySqliteForTest(true);
      SettingsService().forgetCache();
      await SettingsService().reloadFromStorage();
      await TasksStorageService().reloadFromStorage();
      await HabitsStorageService().reloadFromStorage();
    });

    tearDown(() {
      backupOwnerIdOverrideForTest = null;
      RecordStore.failWritesForTest = false;
      RecordStore.useInMemorySqliteForTest(false);
    });

    test('rejects empty and arbitrary JSON without wiping local data', () async {
      await TasksStorageService().saveTasks([_task('keep1')]);
      final emptyStatus = await AppDataService().restoreFullBackupJsonDetailed(
        '{}',
        restampAndPush: false,
      );
      expect(emptyStatus, BackupRestoreStatus.invalidFormat);

      final bogusStatus = await AppDataService().restoreFullBackupJsonDetailed(
        jsonEncode({'fiveam_settings': 1}),
        restampAndPush: false,
      );
      expect(bogusStatus, BackupRestoreStatus.invalidFormat);
      expect(TasksStorageService().allTasks.map((t) => t.id), ['keep1']);
    });

    test('rejects malformed v3.1 collection items without wiping data', () async {
      await TasksStorageService().saveTasks([_task('keep2')]);
      final badTasks = jsonEncode({
        'version': '3.1',
        'collections': {
          RecordStore.tasks: ['not-a-map'],
        },
      });
      expect(
        await AppDataService().restoreFullBackupJsonDetailed(
          badTasks,
          restampAndPush: false,
        ),
        BackupRestoreStatus.invalidFormat,
      );

      final badYearRow = jsonEncode({
        'version': '3.1',
        'collections': {
          RecordStore.habitYears: [
            {'habit_id': 'h1', 'year': '2026', 'bits': 'invalid'},
          ],
        },
      });
      expect(
        await AppDataService().restoreFullBackupJsonDetailed(
          badYearRow,
          restampAndPush: false,
        ),
        BackupRestoreStatus.invalidFormat,
      );
      expect(TasksStorageService().allTasks.map((t) => t.id), ['keep2']);
    });

    test('rejects corrupt app_user_settings_v1 JSON without wiping data', () async {
      await TasksStorageService().saveTasks([_task('keep3')]);
      final p = await SharedPreferences.getInstance();
      await expectLater(
        () => BackupService.restore(p, {
          BackupService.settingsKey: {'t': 's', 'v': '{corrupt'},
        }),
        throwsFormatException,
      );

      final corruptBackup = jsonEncode({
        'prefs': {
          BackupService.settingsKey: {'t': 's', 'v': '{corrupt'},
          'deep_work_total_xp_v1': {'t': 'i', 'v': 42},
        },
      });
      expect(
        await AppDataService().restoreFullBackupJsonDetailed(
          corruptBackup,
          restampAndPush: false,
        ),
        BackupRestoreStatus.invalidFormat,
      );
      expect(p.getInt('deep_work_total_xp_v1'), isNull);
      expect(TasksStorageService().allTasks.map((t) => t.id), ['keep3']);
    });

    test('scrubs google_calendar_* fields on export and restore', () async {
      SharedPreferences.setMockInitialValues({
        BackupService.settingsKey: jsonEncode({
          'language': 'en',
          'google_calendar_connected': true,
          'google_calendar_email': 'ownerA@example.com',
          'google_calendar_id': 'calA',
          'selected_calendar_id': 'selA',
          'selected_calendar_name': 'Work',
          'calendar_sync_target': 'google',
        }),
      });
      SettingsService().forgetCache();
      await SettingsService().reloadFromStorage();

      final exported = jsonDecode(await exportBackupJson()) as Map<String, dynamic>;
      final exportedSettings = exported['settings'] as Map<String, dynamic>;
      expect(exportedSettings.containsKey('google_calendar_connected'), isFalse);
      expect(exportedSettings.containsKey('google_calendar_email'), isFalse);
      expect(exportedSettings.containsKey('google_calendar_id'), isFalse);

      final dumpedPrefs = exported['prefs'] as Map<String, dynamic>;
      final dumpedSettingsRaw =
          (dumpedPrefs[BackupService.settingsKey] as Map)['v'] as String;
      final dumpedSettings = jsonDecode(dumpedSettingsRaw) as Map<String, dynamic>;
      expect(dumpedSettings['language'], 'en');
      for (final field in const [
        'google_calendar_connected',
        'google_calendar_email',
        'google_calendar_id',
        'selected_calendar_id',
        'selected_calendar_name',
        'calendar_sync_target',
      ]) {
        expect(dumpedSettings.containsKey(field), isFalse);
      }
    });

    test('includes owner_hash and strips calendarEventId on cross-account restore',
        () async {
      backupOwnerIdOverrideForTest = () => 'user-a';
      await TasksStorageService().saveScheduleSlots([
        _slot('s1', calendarEventId: 'gcal_evt_123'),
      ]);
      final raw = await exportBackupJson();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      expect(decoded['owner_hash'], isA<String>());
      expect((decoded['owner_hash'] as String).length, 64);

      backupOwnerIdOverrideForTest = () => 'user-b';
      final status = await AppDataService().restoreFullBackupJsonDetailed(
        raw,
        restampAndPush: false,
      );
      expect(status, BackupRestoreStatus.ok);
      expect(TasksStorageService().allSlots.length, 1);
      expect(TasksStorageService().allSlots.first.calendarEventId, isNull);
    });

    test('omits owner_hash when signed out', () async {
      backupOwnerIdOverrideForTest = () => null;
      final decoded = jsonDecode(await exportBackupJson()) as Map<String, dynamic>;
      expect(decoded.containsKey('owner_hash'), isFalse);
    });
  });

  group('ExternalCalendarService done state reload', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({
        ExternalCalendarService.doneKey: ['2026-12-07|evt_1'],
      });
      SettingsService().forgetCache();
      await SettingsService().reloadFromStorage();
      ExternalCalendarService().reset();
    });

    test('ensureMonth reloads done state after reset', () async {
      final cal = ExternalCalendarService();
      expect(cal.isDone('2026-12-07', 'evt_1'), isFalse);
      await cal.ensureMonth(DateTime(2026, 12, 7));
      expect(cal.isDone('2026-12-07', 'evt_1'), isTrue);
    });
  });

  group('ErrorLog flush, background refresh, and network classification', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      ErrorLog.clearForTest();
    });

    test('flush awaits disk write and refreshFromBackground merges entries',
        () async {
      await ErrorLog.loadInBackground();
      ErrorLog.note('BG_TASK', StateError('bg fail'));
      await ErrorLog.flush();

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(ErrorLog.backgroundKey), contains('[BG_TASK]'));

      ErrorLog.clearForTest();
      await ErrorLog.load();
      await prefs.setString(
        ErrorLog.backgroundKey,
        jsonEncode(['2026-12-07 10:00 [BG_LATE] StateError']),
      );
      await ErrorLog.refreshFromBackground();

      expect(
        ErrorLog.entries.any((e) => e.contains('[BG_LATE]')),
        isTrue,
      );
      expect(prefs.getString(ErrorLog.backgroundKey), isNull);
    });

    test('classifies concrete Dart network exception types as NETWORK', () {
      ErrorLog.note('SYNC', const SocketException('offline'));
      ErrorLog.note('SYNC', TimeoutException('slow'));
      ErrorLog.note('SYNC', http.ClientException('reset'));
      expect(
        ErrorLog.entries.every((e) => e.contains('[NETWORK]')),
        isTrue,
      );
    });
  });

  group('Storage corruption logging and write serialization', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      ErrorLog.clearForTest();
      TasksStorageService.corruptionDetected.value = false;
      HabitsStorageService.corruptionDetected.value = false;
      RecordStore.useInMemorySqliteForTest(false);
    });

    test('TasksStorageService logs corruption and flips corruptionDetected',
        () async {
      SharedPreferences.setMockInitialValues({
        RecordStore.tasks: '{not-valid-json',
      });
      await TasksStorageService().reloadFromStorage();
      expect(TasksStorageService.corruptionDetected.value, isTrue);
      expect(
        ErrorLog.entries.any((e) => e.contains('[TASKS CORRUPT]')),
        isTrue,
      );
    });

    test('HabitsStorageService logs corruption and flips corruptionDetected',
        () async {
      SharedPreferences.setMockInitialValues({
        RecordStore.habits: '{not-valid-json',
      });
      await HabitsStorageService().reloadFromStorage();
      expect(HabitsStorageService.corruptionDetected.value, isTrue);
      expect(
        ErrorLog.entries.any((e) => e.contains('[HABITS CORRUPT]')),
        isTrue,
      );
    });

    test('TasksStorageService serializes concurrent clearAll and addTask',
        () async {
      RecordStore.useInMemorySqliteForTest(true);
      addTearDown(() => RecordStore.useInMemorySqliteForTest(false));
      await TasksStorageService().reloadFromStorage();
      await TasksStorageService().addTask(_task('old'));

      await Future.wait([
        TasksStorageService().clearAll(),
        TasksStorageService().addTask(_task('after_clear')),
      ]);

      expect(
        TasksStorageService().allTasks.map((t) => t.id).toList(),
        ['after_clear'],
      );
      await TasksStorageService().reloadFromStorage();
      expect(
        TasksStorageService().allTasks.map((t) => t.id).toList(),
        ['after_clear'],
      );
    });

    test('HabitsStorageService serializes concurrent clearAllHabitsData and addHabit',
        () async {
      RecordStore.useInMemorySqliteForTest(true);
      addTearDown(() => RecordStore.useInMemorySqliteForTest(false));
      await HabitsStorageService().reloadFromStorage();
      await HabitsStorageService().addHabit(_habit('old_h'));

      await Future.wait([
        HabitsStorageService().clearAllHabitsData(),
        HabitsStorageService().addHabit(_habit('new_h')),
      ]);

      expect(
        HabitsStorageService().allHabits.map((h) => h.id).toList(),
        ['new_h'],
      );
      await HabitsStorageService().reloadFromStorage();
      expect(
        HabitsStorageService().allHabits.map((h) => h.id).toList(),
        ['new_h'],
      );
    });
  });
}
