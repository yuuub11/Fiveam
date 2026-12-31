import 'dart:convert';
import 'dart:math';

import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/android_widget_service.dart';
import 'package:daily_tracker_app/data/services/app_data_service.dart';
import 'package:daily_tracker_app/data/services/backup_service.dart';
import 'package:daily_tracker_app/data/services/cloud_kv_service.dart';
import 'package:daily_tracker_app/data/services/deep_work_service.dart';
import 'package:daily_tracker_app/data/services/r2_archive_service.dart';
import 'package:daily_tracker_app/data/services/secret_store.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/sync_account_switch.dart';
import 'package:daily_tracker_app/data/services/sync_service.dart';
import 'package:daily_tracker_app/data/services/xp_ledger.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _mine = 'MINE';

const _userSettings = {
  'daily_goal': _mine,
  'weekly_goal': _mine,
  'monthly_goal': _mine,
  'group_code': _mine,
  'group_id': _mine,
  'hidden_subjects': [_mine],
  'google_calendar_email': _mine,
  'google_calendar_id': _mine,
  'selected_calendar_id': _mine,
  'selected_calendar_name': _mine,
  'google_calendar_connected': true,
  'google_calendar_sync': true,
  'calendar_sync_target': 'google',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<Map<String, String>> secrets() async =>
      const FlutterSecureStorage().readAll();

  test('an account change leaves nothing of the first account', () async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({
      SettingsService.settingsKey:
          jsonEncode({..._userSettings, 'language': 'en'}),
      'goals': _mine,
      'group_code': _mine,
      'hidden_subjects': [_mine],
      'kpi_custom_exams_v1_1': _mine,
      'form_draft_task': _mine,
      'item_categories_v1': [_mine],
      'kpi_deadline_shown_7': _mine,
      'alarm_at_7': 1,
      'alarm_title_7': _mine,
      'calendar_events_done_v1': [_mine],
      'phone_pending_habit_deletes_v1': [_mine],
      'habit_calendar_event_ids_v1': _mine,
      'exam_calendar_event_ids_v1': _mine,
    });
    await SecretStore.write(
        {for (final f in SecretStore.fields) f: '$_mine-$f'});
    SettingsService().forgetCache();
    final before = await SettingsService().getSettings();
    expect(before.geminiApiKey, startsWith(_mine));

    final p = await SharedPreferences.getInstance();
    const backup = 'sync_account_switch_backup_v1_a';
    expect(await AccountSwitch.backupAndClearLocal(p, backup, (_) {}), isTrue);

    expect((await secrets()).toString(), isNot(contains(_mine)));
    for (final k in p.getKeys()) {
      if (k == backup) continue;
      expect('${p.get(k)}', isNot(contains(_mine)), reason: k);
    }
    final copy = await RecordStore.readText(backup);
    for (final f in SecretStore.fields) {
      expect(copy, isNot(contains('$_mine-$f')));
    }
    final now = SettingsService().cachedSettings;
    expect(now.googleCalendarEmail ?? '', isEmpty);
    expect(now.groupCode, isNot(_mine));
    expect(now.isCalendarSyncEnabled, isFalse);
    expect(now.geminiApiKey ?? '', isEmpty);
    expect(now.language, 'en');
  });

  test('an account change and a full reset empty the Android widgets',
      () async {
    const channel = MethodChannel('com.dailytracker/widget');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (c) async {
      calls.add(c.method);
      return null;
    });
    AndroidWidgetService.androidForTest = true;
    addTearDown(() {
      AndroidWidgetService.androidForTest = false;
      messenger.setMockMethodCallHandler(channel, null);
    });
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    SettingsService().forgetCache();
    final p = await SharedPreferences.getInstance();
    await AccountSwitch.backupAndClearLocal(
        p, 'sync_account_switch_backup_v1_w', (_) {});
    expect(calls, contains('clearWidgetData'));

    calls.clear();
    await AppDataService().resetAllDataToPristine();
    expect(calls, contains('clearWidgetData'));
  });

  test('no private field is in the synced settings', () {
    final shared = CloudKvService.sharedSettingKeys.toSet();
    expect(
        shared.intersection({
          ...SecretStore.fields,
          ...BackupService.localOnlySettingsFields,
          'google_calendar_email',
          'google_calendar_id',
          'google_calendar_connected',
          'google_calendar_sync',
          'calendar_sync_target',
          'selected_calendar_id',
          'selected_calendar_name',
        }),
        isEmpty);
    for (final k in shared) {
      expect(k, isNot(matches(RegExp('secret|email|token|key|path|account'))));
    }
  });

  test('a full reset removes every secret', () async {
    FlutterSecureStorage.setMockInitialValues({
      for (final f in [...SecretStore.fields, 'notion_api_key'])
        'fiveam_secret_$f': _mine,
    });
    expect(await SecretStore.clear(), isTrue);
    expect((await secrets()).toString(), isNot(contains(_mine)));
  });

  test('a backup holds no key and no path; a restore keeps the ones here',
      () async {
    const local = {
      'gemini_api_key': _mine,
      'obsidian_vault_path': _mine,
      'google_calendar_refresh_token': _mine,
    };
    SharedPreferences.setMockInitialValues({
      SettingsService.settingsKey: jsonEncode({...local, 'language': 'uk'}),
    });
    var p = await SharedPreferences.getInstance();
    final dump = BackupService.dump(p);
    expect(jsonEncode(dump), isNot(contains(_mine)));

    await BackupService.restore(
        p, jsonDecode(jsonEncode(dump)) as Map<String, dynamic>);
    p = await SharedPreferences.getInstance();
    final s = jsonDecode(p.getString(SettingsService.settingsKey)!) as Map;
    for (final e in local.entries) {
      expect(s[e.key], e.value);
    }
  });

  test('a restore that fails on the way puts the old data back', () async {
    SharedPreferences.setMockInitialValues({'deep_work_total_xp_v1': 7});
    RecordStore.failWritesForTest = true;
    addTearDown(() => RecordStore.failWritesForTest = false);
    final ok = await AppDataService().restoreFullBackupJson(jsonEncode({
      'prefs': {
        'deep_work_total_xp_v1': {'t': 'i', 'v': 99},
      },
    }));
    expect(ok, isFalse);
    expect((await SharedPreferences.getInstance()).getInt('deep_work_total_xp_v1'), 7);
  });

  group('archive', () {
    var status = 200;
    Object? thrown;
    final sizes = <int>[];

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      status = 200;
      thrown = null;
      sizes.clear();
      R2ArchiveService().configureForTest(
        baseUrl: 'https://r2.test',
        client: MockClient((r) async {
          if (thrown != null) throw thrown!;
          if (r.url.path == '/items') {
            sizes.add((jsonDecode(r.body)['ids'] as List).length);
          }
          return http.Response('{"objects":[]}', status);
        }),
      );
      SyncService().resetTombstonesForTest();
    });
    tearDown(() {
      R2ArchiveService().configureForTest();
      SyncService().resetTombstonesForTest();
    });

    test('501 deletes go in two requests', () async {
      await SyncService().deleteTasks([for (var i = 0; i < 501; i++) 't$i']);
      expect(await SyncService().flushR2DeletesForTest('jwt'), 0);
      expect(sizes, [500, 1]);
    });

    test('a refusal, a limit and no network keep the deletes', () async {
      await SyncService().deleteTasks(['t1', 't2']);
      for (final code in [401, 403, 429, 500]) {
        status = code;
        expect(await SyncService().flushR2DeletesForTest('jwt'), 2,
            reason: '$code');
      }
      thrown = http.ClientException('offline');
      expect(await SyncService().flushR2DeletesForTest('jwt'), 2);
      thrown = null;
      status = 200;
      expect(await SyncService().flushR2DeletesForTest('jwt'), 0);
    });

    test('a refused pull does not move the cursor', () async {
      for (final code in [401, 403, 429]) {
        status = code;
        final r = await R2ArchiveService().pullArchives(accessToken: 'x');
        expect(r.months, isEmpty);
        expect(r.cursor, isNull);
      }
    });
  });

  group('Deep Work XP', () {
    test('three devices end with one number in any order', () {
      final random = Random(7);
      for (var i = 0; i < 200; i++) {
        XpLedger make() => XpLedger(random.nextInt(2), {
              for (final d in ['a', 'b', 'c'])
                if (random.nextInt(3) != 0) d: random.nextInt(500) + 1,
            });
        final x = make(), y = make(), z = make();
        const m = XpLedger.merge;
        expect(m(m(x, y), z), m(x, m(y, z)));
        expect(m(x, y).total, m(y, x).total);
        expect(m(m(z, x), y).total, m(m(y, z), x).total);
      }
    });

    test('a session id follows its end time only', () {
      final end = DateTime(2026, 11, 10, 4, 59);
      expect(DeepWorkService.sessionIdFor(end),
          isNot(DeepWorkService.sessionIdFor(
              end.add(const Duration(minutes: 1)))));
    });
  });
}
