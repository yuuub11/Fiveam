import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:daily_tracker_app/data/services/sync_service.dart';

/// The quota trigger skips a row without an error: the upsert then returns
/// no row. Such records must stay unsynced, so they go up later.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<String> calls;

  SupabaseClient client(http.Response Function(http.Request) answer) =>
      SupabaseClient(
        'https://example.test',
        'anon',
        httpClient: MockClient((r) async {
          calls.add('${r.method} ${r.url.path}');
          final a = answer(r);
          return http.Response(
            a.body,
            a.statusCode,
            headers: a.headers,
            request: r,
          );
        }),
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      );

  http.Response json(Object body) => http.Response(
    jsonEncode(body),
    200,
    headers: {'content-type': 'application/json'},
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    calls = [];
    SyncService().cloudLimit.value = null;
  });

  tearDown(() {
    SyncService().useClientForTest(null, '');
    SyncService().cloudLimit.value = null;
  });

  test('syncedInBatch keeps only the ids the server returned', () {
    final rows = [
      {'id': 'a'},
      {'id': 'b'},
      {'id': 'c'},
    ];
    expect(
      SyncService.syncedInBatch(rows, [
        {'id': 'c'},
        {'id': 'a'},
      ]),
      {0, 2},
    );
    expect(SyncService.syncedInBatch(rows, const []), isEmpty);
    expect(SyncService.syncedInBatch(rows, null), isEmpty);
  });

  // PostgREST answers a single-object request with no row with 406. The
  // client turns the old wording into null and throws on the new one.
  for (final details in [
    'Results contain 0 rows',
    'The result contains 0 rows',
  ]) {
    test('a single push the quota skipped stays unsynced ($details)', () async {
      final s = SyncService();
      s.useClientForTest(
        client(
          (r) => r.url.path.contains('/rpc/')
              ? json({})
              : http.Response(
                  jsonEncode({
                    'code': 'PGRST116',
                    'details': details,
                    'message':
                        'JSON object requested, multiple (or no) rows returned',
                  }),
                  406,
                  headers: {'content-type': 'application/json'},
                ),
        ),
        'user-1',
      );
      final data = {'title': 'x'};
      await s.pushForTest('subject', 's1', data);
      await pumpEventQueue();
      expect(s.needsPushForTest('subject:s1', data), isTrue);
      // The quota was asked after the skip.
      expect(
        calls.any((c) => c.contains('/rpc/study_os_quota_status')),
        isTrue,
      );
    });
  }

  test('a single push the server saved is synced', () async {
    final s = SyncService();
    s.useClientForTest(
      client(
        (_) => json({'updated_at': DateTime.now().toUtc().toIso8601String()}),
      ),
      'user-1',
    );
    final data = {'title': 'y'};
    await s.pushForTest('subject', 's2', data);
    await pumpEventQueue();
    expect(s.needsPushForTest('subject:s2', data), isFalse);
  });

  test('a batch marks only the returned rows as synced', () async {
    final s = SyncService();
    s.useClientForTest(
      client(
        (r) => r.url.path.contains('/rpc/')
            ? json({})
            : json([
                {'id': 'b1'},
              ]),
      ),
      'user-1',
    );
    final a = {'title': 'one'}, b = {'title': 'two'};
    final n = await s.pushChangedForTest('subject', [('b1', a), ('b2', b)]);
    expect(n, 1);
    expect(s.needsPushForTest('subject:b1', a), isFalse);
    expect(s.needsPushForTest('subject:b2', b), isTrue);
  });

  test('over a quota nothing is sent', () async {
    final s = SyncService();
    s.useClientForTest(client((_) => json(const [])), 'user-1');
    s.cloudLimit.value = 'day';
    final data = {'title': 'z'};
    await s.pushForTest('subject', 's3', data);
    await pumpEventQueue();
    expect(await s.pushChangedForTest('subject', [('s4', data)]), 0);
    expect(calls.where((c) => c.startsWith('POST /rest/')), isEmpty);
    expect(s.needsPushForTest('subject:s3', data), isTrue);
  });
}
