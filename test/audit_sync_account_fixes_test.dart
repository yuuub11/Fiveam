import 'dart:async';
import 'dart:convert';

import 'package:daily_tracker_app/core/utils/error_log.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/ai_consent.dart';
import 'package:daily_tracker_app/data/services/cloud_kv_service.dart';
import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';
import 'package:daily_tracker_app/data/services/secure_session_storage.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/sync_account_switch.dart';
import 'package:daily_tracker_app/data/services/sync_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/data/services/ui_prefs_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _ThrowingSecureStorage extends FlutterSecureStorage {
  const _ThrowingSecureStorage();

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    throw PlatformException(code: 'keystore_failed');
  }

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    return null;
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    ErrorLog.clearForTest();
    SharedPreferences.setMockInitialValues({});
    SettingsService.secretsNotKept.value = false;
    SettingsService().forgetCache();
    SyncService().forgetSyncState();
    SyncService().useClientForTest(null, '');
    GeminiVoiceService.resetForTest();
  });

  tearDown(() {
    SecureSessionStorage.isAndroidForTest = null;
    GeminiVoiceService.resetForTest();
    LogicalDateHelper.clock = DateTime.now;
    SyncService().useClientForTest(null, '');
    CloudKvService().useClientForTest(null, '');
  });

  group('SettingsService SecretStore failure', () {
    test('saveSettings returns false when SecretStore.write fails', () async {
      const channel =
          MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'write') {
          throw PlatformException(code: 'write_err');
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      SettingsService().forgetCache();
      final ok = await SettingsService().saveSettings(
        UserSettings(geminiApiKey: 'AIza-secret-test-key'),
      );
      expect(ok, isFalse);
      expect(SettingsService.secretsNotKept.value, isTrue);
    });
  });

  group('forgetDeletedAccount email isolation', () {
    test('User B sign-in after forgetDeletedAccount clears local data', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final p = await SharedPreferences.getInstance();
      await p.setString('sync_last_user_id_v1', 'user-a');
      await p.setString('sync_last_user_email_v1', 'Alice@Example.com');
      await p.setString('goals', 'Alice secret goal');
      await RecordStore.writeList(RecordStore.tasks, [
        TaskItem(
          id: 't1',
          title: 'Alice task',
          logicalDate: '2026-12-21',
          updatedAt: DateTime(2026, 12, 21),
        ).toMap(),
      ]);

      await SyncService().forgetDeletedAccount();
      expect(p.getString('sync_last_user_id_v1'), isNull);
      expect(p.getString('sync_last_user_email_v1'), 'alice@example.com');

      final ok = await SyncService().clearIfAccountChangedForTest(
        'user-b',
        'Bob@Example.com',
      );
      expect(ok, isTrue);
      expect(p.getString('goals'), isNull);
      expect(p.getString('sync_last_user_id_v1'), 'user-b');
      expect(p.getString('sync_last_user_email_v1'), 'bob@example.com');
    });

    test('same email re-sign-in after forgetDeletedAccount preserves local data', () async {
      final p = await SharedPreferences.getInstance();
      await p.setString('sync_last_user_id_v1', 'user-a-old');
      await p.setString('sync_last_user_email_v1', 'Alice@Example.com');
      await p.setString('goals', 'Keep my goal');

      await SyncService().forgetDeletedAccount();
      final ok = await SyncService().clearIfAccountChangedForTest(
        'user-a-new',
        '  alice@example.com ',
      );
      expect(ok, isTrue);
      expect(p.getString('goals'), 'Keep my goal');
      expect(p.getString('sync_last_user_id_v1'), 'user-a-new');
    });
  });

  group('AccountSwitch.backupAndClearLocal ui and deep work cleanup', () {
    test('clears ui_* except appIconKey and clears deep work keys', () async {
      SharedPreferences.setMockInitialValues({
        UiPrefsService.appIconKey: 'light',
        'ui_complete_preset_v1': 'tap',
        'ui_show_weekly_goal_v1': false,
        'ui_kpi_tab_name_v1': 'CustomKPI',
        'deep_work_allowed_apps_v1': ['com.example.app'],
        'deep_work_active_xp_session_v1': 'active',
        'deep_work_battery_asked_v1': true,
      });
      await UiPrefsService().init();
      expect(UiPrefsService().preset, 'tap');
      expect(UiPrefsService().appIcon, 'light');

      final p = await SharedPreferences.getInstance();
      final ok = await AccountSwitch.backupAndClearLocal(
        p,
        'sync_account_switch_backup_v1_prev',
        (_) {},
      );
      expect(ok, isTrue);
      expect(p.getString(UiPrefsService.appIconKey), 'light');
      expect(p.getString('ui_complete_preset_v1'), isNull);
      expect(p.getBool('ui_show_weekly_goal_v1'), isNull);
      expect(p.getString('ui_kpi_tab_name_v1'), isNull);
      expect(p.getStringList('deep_work_allowed_apps_v1'), isNull);
      expect(p.getString('deep_work_active_xp_session_v1'), isNull);
      expect(p.getBool('deep_work_battery_asked_v1'), isNull);
      expect(UiPrefsService().preset, 'swipe');
      expect(UiPrefsService().appIcon, 'light');
    });
  });

  group('SyncService epoch guard across account switch', () {
    test('stale syncAll aborts and new account starts fresh syncAll', () async {
      final startedA = Completer<void>();
      final slowDigest = Completer<http.Response>();
      var bRequests = 0;

      SupabaseClient clientFor(String owner, {Completer<http.Response>? hold}) {
        return SupabaseClient(
          'http://127.0.0.1:1',
          'anon',
          authOptions: const AuthClientOptions(autoRefreshToken: false),
          httpClient: MockClient((r) async {
            if (owner == 'user-a' && hold != null && !hold.isCompleted) {
              if (!startedA.isCompleted) startedA.complete();
              return hold.future;
            }
            if (owner == 'user-b') {
              bRequests++;
            }
            if (r.url.path.contains('study_os_sync_digest')) {
              return http.Response(
                jsonEncode({
                  'deleted': null,
                  'tasks': null,
                  'slots': null,
                  'habits': null,
                  'habit_years': null,
                  'habit_logs': null,
                  'subject_tasks': null,
                  'archive': null,
                }),
                200,
                request: r,
                headers: {'content-type': 'application/json'},
              );
            }
            return http.Response(
              '[]',
              200,
              request: r,
              headers: {'content-type': 'application/json'},
            );
          }),
        );
      }

      final sync = SyncService();
      await TasksStorageService().clearAll();
      sync.useClientForTest(clientFor('user-a', hold: slowDigest), 'user-a');
      final epochA = sync.sessionEpochForTest;
      final runA = sync.syncAll();

      await startedA.future;
      sync.useClientForTest(null, '');
      sync.useClientForTest(clientFor('user-b'), 'user-b');
      expect(sync.sessionEpochForTest, greaterThan(epochA));

      final runB = sync.syncAll();
      expect(identical(runA, runB), isFalse);

      final resB = await runB;
      expect(bRequests, greaterThan(0));
      expect(resB['tasks'], 0);

      slowDigest.complete(
        http.Response(
          jsonEncode({'deleted': null}),
          200,
          headers: {'content-type': 'application/json'},
        ),
      );
      final resA = await runA;
      expect(resA, {'tasks': 0, 'slots': 0, 'habits': 0, 'logs': 0, 'subjects': 0});
    });
  });

  group('SettingsService concurrency', () {
    test('concurrent updateSettings preserves both token and theme', () async {
      FlutterSecureStorage.setMockInitialValues({});
      await SettingsService().saveSettings(
        UserSettings(
          colorPaletteId: 'auto',
          googleCalendarConnected: true,
          googleCalendarEmail: 'u@test.com',
        ),
      );

      final results = await Future.wait([
        SettingsService().updateSettings(
          (s) => s.copyWith(googleCalendarAccessToken: 'tok-123'),
        ),
        SettingsService().updateSettings(
          (s) => s.copyWith(colorPaletteId: 'amoled_pitch'),
        ),
      ]);

      expect(results, [true, true]);
      final current = SettingsService().cachedSettings;
      expect(current.googleCalendarAccessToken, 'tok-123');
      expect(current.colorPaletteId, 'amoled_pitch');
    });
  });

  group('CloudKvService.runSuppressed and resync bool', () {
    test('runSuppressed cancels pending debounce and suppresses changes', () async {
      var upsertCalls = 0;
      final kv = CloudKvService();
      kv.useClientForTest(
        SupabaseClient(
          'http://127.0.0.1:1',
          'anon',
          authOptions: const AuthClientOptions(autoRefreshToken: false),
          httpClient: MockClient((r) async {
            if (r.method == 'POST') upsertCalls++;
            return http.Response(
              '{"updated_at":"2026-12-31T10:00:00Z"}',
              200,
              request: r,
              headers: {'content-type': 'application/json'},
            );
          }),
        ),
        'user-kv',
      );

      final result = await kv.runSuppressed(() async {
        await SettingsService().saveSettings(
          UserSettings(colorPaletteId: 'amoled_pitch'),
        );
        return 42;
      });
      expect(result, 42);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(upsertCalls, 0);
    });

    test('resync(force: true) returns true on success and false on error', () async {
      var status = 500;
      final kv = CloudKvService();
      kv.useClientForTest(
        SupabaseClient(
          'http://127.0.0.1:1',
          'anon',
          authOptions: const AuthClientOptions(autoRefreshToken: false),
          httpClient: MockClient((r) async {
            if (status != 200) {
              return http.Response('{}', status, request: r);
            }
            if (r.method == 'GET') {
              return http.Response(
                '[]',
                200,
                request: r,
                headers: {'content-type': 'application/json'},
              );
            }
            return http.Response(
              '{"updated_at":"2026-12-31T10:00:00Z"}',
              200,
              request: r,
              headers: {'content-type': 'application/json'},
            );
          }),
        ),
        'user-kv',
      );

      expect(await kv.resync(force: true), isFalse);
      status = 200;
      expect(await kv.resync(force: true), isTrue);
    });
  });

  group('SecureSessionStorage Android keystore failure', () {
    test('does not fall back to SharedPreferences on Android', () async {
      SecureSessionStorage.isAndroidForTest = true;
      final store = SecureSessionStorage(
        'sb-test-auth-token',
        storage: const _ThrowingSecureStorage(),
      );
      await store.initialize();
      await store.persistSession('secret-jwt-payload');

      final p = await SharedPreferences.getInstance();
      expect(p.getString('sb-test-auth-token'), isNull);
      expect(await store.accessToken(), 'secret-jwt-payload');
      expect(SettingsService.secretsNotKept.value, isTrue);

      await store.removePersistedSession();
      expect(await store.accessToken(), isNull);
    });
  });

  group('GeminiVoiceService.clearLimits and surrogate-pair truncation', () {
    test('clearLimits resets rate-limited models', () async {
      SharedPreferences.setMockInitialValues({...AiConsent.allForTest});
      LogicalDateHelper.clock = () => DateTime(2026, 12, 21, 10);
      final asked = <String>[];
      var callNo = 0;
      http.Response okResp() => http.Response.bytes(
        utf8.encode(
          jsonEncode({
            'candidates': [
              {
                'finishReason': 'STOP',
                'content': {
                  'parts': [
                    {
                      'text': jsonEncode({
                        'items': [
                          {
                            'type': 'task',
                            'title': 'Buy milk',
                            'logical_date': '2026-12-21',
                          },
                        ],
                      }),
                    },
                  ],
                },
              },
            ],
          }),
        ),
        200,
      );
      GeminiVoiceService.httpForTest = MockClient((r) async {
        final model = r.url.pathSegments.last.split(':').first;
        asked.add(model);
        callNo++;
        if (callNo == 1) {
          return http.Response(
            '{"error":{"code":429,"details":[{"retryDelay":"30000s"}]}}',
            429,
          );
        }
        if (callNo == 3 || callNo == 5) {
          return http.Response('{}', 503);
        }
        return okResp();
      });

      final ai = GeminiVoiceService(apiKey: 'AIza-clear-limit-test');
      await ai.parseSpeechToSchedule('buy milk', targetUiLanguage: 'en');
      final limitedModel = asked.first;

      await ai.parseSpeechToSchedule('buy milk', targetUiLanguage: 'en');
      expect(asked.where((m) => m == limitedModel).length, 1);

      GeminiVoiceService.clearLimits();
      await ai.parseSpeechToSchedule('buy milk', targetUiLanguage: 'en');
      expect(asked.where((m) => m == limitedModel).length, 2);
    });

    test('GeminiParsedItem._str does not split surrogate pairs at boundary', () {
      final rawTitle = '${'a' * 199}🔥tail';
      final item = GeminiParsedItem.fromJson({
        'type': 'task',
        'title': rawTitle,
        'logical_date': '2026-12-21',
      });
      expect(item.title.length, 199);
      expect(item.title, 'a' * 199);
      expect(() => utf8.encode(item.title), returnsNormally);
      for (final unit in item.title.codeUnits) {
        expect(unit >= 0xD800 && unit <= 0xDFFF, isFalse);
      }

      final exactFit = '${'a' * 198}🔥tail';
      final item2 = GeminiParsedItem.fromJson({
        'type': 'task',
        'title': exactFit,
        'logical_date': '2026-12-21',
      });
      expect(item2.title, '${'a' * 198}🔥');
    });
  });
}
