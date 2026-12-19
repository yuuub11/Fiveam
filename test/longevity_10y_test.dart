import 'dart:async';
import 'dart:io';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/db/idb_driver.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/db/record_store_native.dart';
import 'package:daily_tracker_app/data/services/alarm_service.dart';
import 'package:daily_tracker_app/data/services/auto_backup_service.dart';
import 'package:daily_tracker_app/data/services/local_copies.dart';
import 'package:daily_tracker_app/data/services/backup_service.dart';
import 'package:daily_tracker_app/data/services/corrupt_copy.dart';
import 'package:daily_tracker_app/data/services/feedback_service.dart';
import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';
import 'package:daily_tracker_app/data/services/google_calendar_service.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/sync_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _TestIdbDriver implements IdbDriver {
  final Map<String, Map<String, IdbRow>> records = {};
  final Map<String, String> texts = {};
  final Map<String, String> meta = {};
  final _ctrl = StreamController<ExternalStoreChange>.broadcast();

  @override
  Stream<ExternalStoreChange> get externalChanges => _ctrl.stream;

  @override
  Future<void> open() async {}

  @override
  Future<List<IdbRow>> readRows(String coll) async =>
      List<IdbRow>.of(records[coll]?.values ?? const []);

  @override
  Future<void> writeRowBatch(
    String coll,
    List<IdbRow> upserts,
    List<String> deletes,
  ) async {
    final map = records.putIfAbsent(coll, () => {});
    for (final r in upserts) {
      map[r.rid] = r;
    }
    for (final d in deletes) {
      map.remove(d);
    }
  }

  @override
  Future<String?> readText(String key) async => texts[key];

  @override
  Future<void> writeText(String key, String? value) async {
    if (value == null) {
      texts.remove(key);
    } else {
      texts[key] = value;
    }
  }

  @override
  Future<List<String>> listTextKeys() async => texts.keys.toList();

  @override
  Future<void> removeTexts(List<String> keys) async {
    for (final k in keys) {
      texts.remove(k);
    }
  }

  @override
  Future<String?> readMeta(String key) async => meta[key];

  @override
  Future<void> writeMeta(String key, String value) async {
    meta[key] = value;
  }

  @override
  Future<void> migrateFromPrefsOnce(Future<void> Function() body) => body();

  @override
  Future<void> clearAllData({Map<String, String> metaToKeep = const {}}) async {
    records.clear();
    texts.clear();
    meta
      ..clear()
      ..addAll(metaToKeep);
  }

  @override
  void broadcastChange({
    Set<String> collections = const {},
    bool texts = false,
    bool cleared = false,
  }) {}

  @override
  Future<void> requestPersistOnce() async {}

  @override
  void close() => _ctrl.close();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    LogicalDateHelper.clock = DateTime.now;
    RecordStore.useInMemorySqliteForTest(false);
    RecordStore.useIdbForTest(null);
    LocalCopies.dirForTest = null;
    KpiScheduleService.httpForTest = null;
    SyncService().useClientForTest(null, '');
    SyncService().cloudLimit.value = null;
  });

  group('Batch A: Web IDB migration & SQLite maintenance', () {
    test('IDB migration skips non-string prefs and preserves prefs-only keys', () async {
      SharedPreferences.setMockInitialValues({
        'kpi_schedule_cache_v3_6342': '{"ok":true}',
        'kpi_schedule_cache_v3_6342_fetched_at': 123456789,
        'kpi_current_week_number_cached_v1': 2,
        'kpi_task_deadline_ids_v2': true,
        'sync_pending_deletes_v1': ['a', 'b'],
        'kpi_zoom_links_v1': '{"1":"https://zoom.us"}',
        'sync_last_user_id_v1': 'user-1',
        'sync_hashes_v1': '{"task:1":42}',
      });
      final driver = _TestIdbDriver();
      RecordStore.useIdbForTest(driver);

      expect(await RecordStore.readText('kpi_schedule_cache_v3_6342'), '{"ok":true}');
      expect(await RecordStore.readText('sync_hashes_v1'), '{"task:1":42}');

      final prefs = await SharedPreferences.getInstance();
      // Non-migrated prefs keys remain untouched in SharedPreferences.
      expect(prefs.getInt('kpi_schedule_cache_v3_6342_fetched_at'), 123456789);
      expect(prefs.getInt('kpi_current_week_number_cached_v1'), 2);
      expect(prefs.getBool('kpi_task_deadline_ids_v2'), isTrue);
      expect(prefs.getStringList('sync_pending_deletes_v1'), ['a', 'b']);
      expect(prefs.getString('kpi_zoom_links_v1'), '{"1":"https://zoom.us"}');
      expect(prefs.getString('sync_last_user_id_v1'), 'user-1');
    });

    test('SQLite single-pass readRowStrings, clearAll VACUUM, and .broken-* cap', () async {
      final dir = await Directory.systemTemp.createTemp('fiveam_broken_cap_');
      try {
        final dbPath = '${dir.path}${Platform.pathSeparator}fiveam.db';
        for (var i = 1; i <= 4; i++) {
          final f = File(dbPath);
          await f.writeAsString('not-sqlite-$i');
          final opened = openCheckedDatabase(dbPath, check: true);
          opened.close();
          await Future<void>.delayed(const Duration(milliseconds: 15));
        }
        final broken = dir
            .listSync()
            .whereType<File>()
            .where((f) {
              final n = f.uri.pathSegments.last;
              return n.startsWith('fiveam.db.broken-') &&
                  !n.endsWith('-wal') &&
                  !n.endsWith('-shm');
            })
            .toList();
        expect(broken.length, lessThanOrEqualTo(2));
      } finally {
        await dir.delete(recursive: true);
      }

      RecordStore.useInMemorySqliteForTest(true);
      await RecordStore.writeList(RecordStore.tasks, [
        {'id': 't1', 'title': 'A'},
        {'id': 't2', 'title': 'B'},
      ]);
      final rows = await RecordStore.readRowStrings(RecordStore.tasks);
      expect(rows, hasLength(2));
      await RecordStore.clearAll();
      expect(await RecordStore.readRowStrings(RecordStore.tasks), isNull);
    });
  });

  group('Batch B: Alarm orphan & expired cleanup', () {
    test('pruneExpiredAlarmPrefs removes expired alarms and orphan alarm_kind_* keys', () async {
      final now = DateTime(2027, 5, 10, 12, 0);
      SharedPreferences.setMockInitialValues({
        // Expired one-shot
        'alarm_at_1001': now.subtract(const Duration(days: 2)).millisecondsSinceEpoch,
        'alarm_title_1001': 'Old slot',
        'alarm_kind_1001': 'plan',
        // Orphan metadata (no alarm_at_1002)
        'alarm_kind_1002': 'kpiDeadlines',
        'alarm_title_1002': 'Orphan KPI',
        // Active future one-shot
        'alarm_at_1003': now.add(const Duration(hours: 2)).millisecondsSinceEpoch,
        'alarm_title_1003': 'Future slot',
        // Habit (must survive even without recent alarm_at)
        'alarm_is_habit_1700000001': true,
        'alarm_title_1700000001': 'Water',
        'alarm_at_1700000001': now.subtract(const Duration(days: 5)).millisecondsSinceEpoch,
      });

      final removed = await AlarmService().pruneExpiredAlarmPrefs(now: now);
      expect(removed, greaterThanOrEqualTo(5));

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('alarm_at_1001'), isFalse);
      expect(prefs.containsKey('alarm_kind_1001'), isFalse);
      expect(prefs.containsKey('alarm_kind_1002'), isFalse);
      expect(prefs.containsKey('alarm_title_1002'), isFalse);
      expect(prefs.getString('alarm_title_1003'), 'Future slot');
      expect(prefs.getString('alarm_title_1700000001'), 'Water');
    });
  });

  group('Batch C: Local 10-year leaks & KPI math', () {
    test('BackupService excludes _backup_2..5 and keepCorruptCopy truncates >200k everywhere', () async {
      expect(BackupService.isBackedUpKey('app_user_habits_v3_backup'), isFalse);
      expect(BackupService.isBackedUpKey('app_user_habits_v3_backup_2'), isFalse);
      expect(BackupService.isBackedUpKey('app_user_habits_v3_backup_5'), isFalse);
      expect(BackupService.isBackedUpKey('app_user_settings_v1'), isTrue);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final huge = 'x' * 250000;
      await keepCorruptCopy(prefs, 'test_key', huge);
      final saved = prefs.getString('test_key_backup')!;
      expect(saved.length, lessThan(205000));
      expect(saved, contains('[truncated 250000]'));
    });

    test('GoogleCalendarService prunes >90d habit event IDs, caps exam IDs, clears pending tags', () async {
      final now = DateTime(2028, 6, 15);
      final pruned = GoogleCalendarService.pruneHabitEventIds({
        'h1_2028-01-01': 'ev1',
        'h1_2028-06-10': 'ev2',
        'non_date_key': 'ev3',
      }, now: now);
      expect(pruned.containsKey('h1_2028-01-01'), isFalse);
      expect(pruned['h1_2028-06-10'], 'ev2');
      expect(pruned['non_date_key'], 'ev3');

      final manyExams = {for (var i = 0; i < 120; i++) 'ex_$i': 'ev_$i'};
      final capped = GoogleCalendarService.capExamEventIds(manyExams, maxEntries: 100);
      expect(capped.length, 100);
      expect(capped.containsKey('ex_0'), isFalse);
      expect(capped['ex_119'], 'ev_119');

      SharedPreferences.setMockInitialValues({
        'google_pending_tag_deletes_v1': ['habit:abc'],
      });
      await SettingsService().getSettings();
      await GoogleCalendarService().disconnectGoogleCalendar();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('google_pending_tag_deletes_v1'), isFalse);
    });

    test('TasksStorageService prunes dead _taskOrder IDs on delete and init', () async {
      SharedPreferences.setMockInitialValues({
        'app_task_manual_order_v1': ['t1', 'dead_task', 't2'],
      });
      RecordStore.useInMemorySqliteForTest(true);
      await RecordStore.writeList(RecordStore.tasks, [
        TaskItem(
          id: 't1',
          title: 'One',
          logicalDate: '2026-12-10',
          updatedAt: DateTime(2026, 12, 10),
        ).toMap(),
        TaskItem(
          id: 't2',
          title: 'Two',
          logicalDate: '2026-12-10',
          updatedAt: DateTime(2026, 12, 10),
        ).toMap(),
      ]);
      final store = TasksStorageService();
      await store.reloadFromStorage();
      expect(store.taskOrder, ['t1', 't2']);

      await store.deleteTask('t1');
      expect(store.taskOrder, ['t2']);
    });

    test('AutoBackupService cleans stray .tmp files on maybeBackup', () async {
      final dir = await Directory.systemTemp.createTemp('fiveam_autobackup_tmp_');
      LocalCopies.dirForTest = dir;
      try {
        final now = DateTime.utc(2027, 1, 10, 12);
        final good = File(
          '${dir.path}${Platform.pathSeparator}fiveam-auto-${AutoBackupService.stampOf(now)}.json',
        );
        await good.writeAsString('{}');
        final stray = File(
          '${dir.path}${Platform.pathSeparator}fiveam-auto-2027-01-01T00-00-00.json.tmp',
        );
        await stray.writeAsString('partial');

        final did = await AutoBackupService().maybeBackup(now: now);
        expect(did, isFalse);
        expect(await stray.exists(), isFalse);
        expect(await good.exists(), isTrue);
      } finally {
        await dir.delete(recursive: true);
      }
    });

    test('KpiScheduleService: 2028-01-31 / 02-01 same parity, 2029-09-01 weekend, YYYY-MM-DD cache', () async {
      // 2028-01-31 is Monday, 2028-02-01 is Tuesday of the same week.
      expect(
        KpiScheduleService.semesterWeekNumber(DateTime(2028, 1, 31)),
        KpiScheduleService.semesterWeekNumber(DateTime(2028, 2, 1)),
      );
      // 2029-09-01 is Saturday -> semester starts Monday 2029-09-03 (week 1).
      expect(KpiScheduleService.semesterWeekNumber(DateTime(2029, 9, 3)), 1);
      expect(KpiScheduleService.semesterWeekNumber(DateTime(2029, 9, 10)), 2);

      // Stale >21d cached API week falls back to semester math instead of extrapolating.
      LogicalDateHelper.clock = () => DateTime(2029, 9, 3, 12);
      SharedPreferences.setMockInitialValues({
        'kpi_current_week_number_cached_v1': 2,
        'kpi_current_week_number_cached_v1_day': '2029-06-01',
      });
      final kpi = KpiScheduleService();
      kpi.debugSetApiWeek(null, DateTime(2029, 9, 3));
      KpiScheduleService.httpForTest = MockClient((_) async => http.Response('err', 500));
      final w = await kpi.fetchCurrentWeekNumber();
      expect(w, 1);
    });
  });

  group('Batch D & E: Sync guards, CloudKv, AI model override, FeedbackService', () {
    test('SyncService: _flushDayOpsOnce keeps op on false, _mergeHabitYears skips _noteSynced on null', () async {
      SharedPreferences.setMockInitialValues({});
      LogicalDateHelper.clock = () => DateTime(2026, 11, 17, 12);
      await HabitsStorageService().init(replace: true);
      await HabitsStorageService().saveAllHabits([
        StoredHabit(
          id: 'h1',
          title: 'Run',
          category: '',
          colorHex: '#4f6bff',
          iconCodePoint: 1,
          createdAt: DateTime(2026, 11, 1),
        ),
      ]);
      await HabitsStorageService().toggleHabitCompletion('h1');

      final mockClient = SupabaseClient(
        'https://example.supabase.co',
        'anon-key',
        httpClient: MockClient((req) async {
          if (req.url.path.endsWith('/rpc/study_os_set_habit_day')) {
            return http.Response(
              'false',
              200,
              headers: {'content-type': 'application/json'},
              request: req,
            );
          }
          if (req.url.path.endsWith('/rpc/study_os_merge_habit_year')) {
            return http.Response(
              'null',
              200,
              headers: {'content-type': 'application/json'},
              request: req,
            );
          }
          if (req.url.path.endsWith('/rpc/study_os_quota_status')) {
            return http.Response(
              '{"blocked":false,"bytes":1048576,"limit":1048576}',
              200,
              headers: {'content-type': 'application/json'},
              request: req,
            );
          }
          return http.Response(
            '[]',
            200,
            headers: {'content-type': 'application/json'},
            request: req,
          );
        }),
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      );
      final sync = SyncService();
      sync.useClientForTest(mockClient, 'user-1');
      sync.dayOpsForTest['h1|2026-11-17'] = true;
      await sync.syncAll();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(sync.dayOpsForTest.containsKey('h1|2026-11-17'), isTrue);
      expect(sync.cloudLimit.value, 'full');
      expect(
        sync.needsPushForTest('year:h1_y2026', {
          'habit_id': 'h1',
          'year': 2026,
          'bits': HabitsStorageService().yearBitsOf('h1', 2026),
        }),
        isTrue,
      );
    });

    test('UserSettings.customAiModel round-trip & GeminiVoiceService.resolvedModels', () async {
      SharedPreferences.setMockInitialValues({});
      await SettingsService().getSettings();
      final s = SettingsService().cachedSettings.copyWith(customAiModel: 'gemini-4.0-flash');
      await SettingsService().saveSettings(s);
      await SettingsService().reloadFromStorage();
      expect(SettingsService().cachedSettings.customAiModel, 'gemini-4.0-flash');

      final order = GeminiVoiceService.resolvedModels(
        const ['m1', 'm2', 'm3'],
        cached: 'm2',
        override: '  custom-m  ',
      );
      expect(order, ['custom-m', 'm2', 'm1', 'm3']);
    });

    test('FeedbackService.windowsName stops assuming Windows 11 at build >= 30000', () {
      expect(
        FeedbackService.windowsName('"Windows 10 Home" 10.0 (Build 26300)'),
        'Windows 11 Home (build 26300)',
      );
      expect(
        FeedbackService.windowsName('"Windows 10 Pro" 10.0 (Build 19045)'),
        'Windows 10 Pro (build 19045)',
      );
      expect(
        FeedbackService.windowsName('"Windows 12 Pro" 10.0 (Build 31000)'),
        'Windows 12 Pro (build 31000)',
      );
    });
  });
}
