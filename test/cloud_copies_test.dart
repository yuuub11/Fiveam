import 'dart:convert';

import 'package:daily_tracker_app/data/services/cloud_kv_service.dart';
import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';
import 'package:daily_tracker_app/data/services/r2_archive_service.dart';
import 'package:daily_tracker_app/data/services/sync_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

http.Response _json(Object? body, [int code = 200]) =>
    http.Response(jsonEncode(body), code,
        headers: {'content-type': 'application/json; charset=utf-8'});

String _session() {
  String part(Object o) =>
      base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
  final token = '${part({'alg': 'none'})}.'
      '${part({'exp': 4102444800, 'sub': 'user-1'})}.sig';
  return jsonEncode({
    'access_token': token,
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'r',
    'user': {
      'id': 'user-1',
      'aud': 'authenticated',
      'created_at': '2026-12-01T00:00:00Z',
      'app_metadata': <String, Object>{},
      'user_metadata': <String, Object>{},
    },
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a failed archive read is an error, and the next sync tries again',
      () async {
    final client = SupabaseClient(
      'https://example.test',
      'anon',
      httpClient: MockClient((r) async {
        final a = r.url.path.contains('/rpc/') ? _json(null) : _json([]);
        return http.Response.bytes(a.bodyBytes, 200,
            headers: a.headers, request: r);
      }),
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    await client.auth.setInitialSession(_session());
    var calls = 0;
    var down = true;
    R2ArchiveService().configureForTest(
      baseUrl: 'https://r2.test',
      client: MockClient((_) async {
        calls++;
        return down ? _json({}, 503) : _json({'objects': <Object>[]});
      }),
    );
    final sync = SyncService()
      ..forgetSyncState()
      ..useClientForTest(client, 'user-1');
    addTearDown(() {
      R2ArchiveService().configureForTest();
      sync.useClientForTest(null, '');
    });

    await sync.syncAll();
    expect(calls, 1);
    expect(sync.lastSyncFailed, isTrue);
    down = false;
    await sync.syncAll();
    expect(calls, 2);
    expect(sync.lastSyncFailed, isFalse);
    await sync.syncAll();
    expect(calls, 2);
  });

  test('own exams and done-task counts come from the cloud', () async {
    final p = await SharedPreferences.getInstance();
    final tasks = TasksStorageService();
    await p.setString(TasksStorageService.doneCountsKey, '{"2026-11": 9}');
    await tasks.reloadFromStorage();
    await CloudKvService().applyRowForTest({
      'sync_user_id': 'user-1',
      'key': 'settings',
      'updated_at': '2026-12-20T10:00:00Z',
      'value': {
        'kpi_exams': {
          'g1': {
            'e1': {
              'id': 'e1',
              'subject': 'Math',
              'date': '2027-01-10T00:00:00.000',
            },
          },
        },
        'done_counts': {'2026-10': 4, '2026-11': 2},
      },
    }, user: 'user-1');

    final exams = await KpiScheduleService().getCustomExams(groupId: 'g1');
    expect(exams.map((e) => e.subject), ['Math']);
    expect(tasks.doneInMonth('2026-10'), 4);
    expect(tasks.doneInMonth('2026-11'), 9);
  });
}
