import 'dart:convert';

import 'package:daily_tracker_app/data/services/deep_work_service.dart';
import 'package:daily_tracker_app/data/services/xp_ledger.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_tracker_app/data/services/cloud_kv_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('sessions from both devices are merged by id, newest first', () {
    final local = {
      'sessions': [
        {'id': 'a', 'endedAt': '2026-11-10T10:00:00'},
        {'id': 'b', 'endedAt': '2026-11-12T10:00:00'},
      ],
      'xp': 300,
    };
    final remote = {
      'sessions': [
        {'id': 'b', 'endedAt': '2026-11-12T10:00:00'},
        {'id': 'c', 'endedAt': '2026-11-14T10:00:00'},
      ],
      'xp': 500,
    };
    final merged = CloudKvService.mergeDeepWork(local, remote, true);
    final ids = (merged['sessions'] as List).map((s) => s['id']).toList();
    expect(ids, ['c', 'b', 'a']);
    expect(merged['xp'], 500);
  });

  test('XP of the newer side wins; broken data gives an empty list', () {
    final merged = CloudKvService.mergeDeepWork(
        {'sessions': 'bad', 'xp': 120}, {'xp': 'bad'}, false);
    expect(merged['sessions'], isEmpty);
    expect(merged['xp'], 120);
  });

  group('settings that did not reach the cloud', () {
    const waits = 'cloud_kv_dirty_v1_settings';
    final kv = CloudKvService();
    var status = 500;

    setUp(() => SharedPreferences.setMockInitialValues({}));
    tearDown(() => kv.useClientForTest(null, ''));

    void signIn() => kv.useClientForTest(
        SupabaseClient('http://127.0.0.1:1', 'anon',
            authOptions: const AuthClientOptions(autoRefreshToken: false),
            httpClient: MockClient((r) async => http.Response(
                status == 200 ? '{"updated_at":"2026-12-31T10:00:00Z"}' : '{}',
                status,
                request: r,
                headers: {'content-type': 'application/json'}))),
        'user-A');

    test('wait for the next try, then the mark goes away', () async {
      signIn();
      final p = await SharedPreferences.getInstance();
      status = 500;
      await kv.pushSettings();
      expect(p.getBool(waits), isTrue);
      status = 200;
      await kv.pushSettings();
      expect(p.getBool(waits) ?? false, isFalse);
    });

    test('focus minutes merged on a pull wait when the push fails', () async {
      SharedPreferences.setMockInitialValues({});
      final p = await SharedPreferences.getInstance();
      final ledger = XpLedger.fromJson(null, legacyXp: 50);
      await p.setString(DeepWorkService.xpLedgerKey, jsonEncode(ledger.toJson()));
      final row = {
        'key': 'deep_work',
        'updated_at': '2026-12-31T10:00:00Z',
        'value': {
          'sessions': const [],
          'xp': 10,
          'ledger': XpLedger.fromJson(null, legacyXp: 10).toJson(),
        },
      };
      status = 500;
      signIn();
      await kv.applyPulledRowForTest(row);
      expect(p.getBool('cloud_kv_dirty_v1_deep_work'), isTrue);
      status = 200;
      await kv.applyPulledRowForTest(row);
      expect(p.getBool('cloud_kv_dirty_v1_deep_work'), isNull);
    });

    test('without an account they do not wait', () async {
      await kv.pushSettings();
      final p = await SharedPreferences.getInstance();
      expect(p.containsKey(waits), isFalse);
    });
  });

  test('secrets are never in the synced settings', () {
    for (final k in CloudKvService.sharedSettingKeys) {
      expect(k.contains('key') || k.contains('token') || k.contains('path'),
          isFalse,
          reason: k);
    }
  });
}
