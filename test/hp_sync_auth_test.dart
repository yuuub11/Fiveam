import 'dart:async';
import 'dart:convert';

import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/cloud_kv_service.dart';
import 'package:daily_tracker_app/data/services/sync_codec.dart';
import 'package:daily_tracker_app/data/services/sync_echo_guard.dart';
import 'package:daily_tracker_app/data/services/sync_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  SupabaseClient makeClient(Future<http.Response> Function(http.Request) handler) =>
      SupabaseClient(
        'https://example.test',
        'anon',
        httpClient: MockClient((r) async {
          final res = await handler(r);
          return http.Response(
            res.body,
            res.statusCode,
            headers: res.headers,
            request: r,
          );
        }),
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      );

  http.Response jsonRes(Object body) => http.Response(
        jsonEncode(body),
        200,
        headers: {'content-type': 'application/json'},
      );

  setUp(() async {
    RecordStore.useInMemorySqliteForTest(true);
    SharedPreferences.setMockInitialValues({});
    final sync = SyncService();
    sync.forgetSyncState();
    sync.resetTombstonesForTest();
    sync.cloudLimit.value = null;
    await TasksStorageService().clearAll();
  });

  tearDown(() async {
    final sync = SyncService();
    sync.useClientForTest(null, '');
    sync.cloudLimit.value = null;
    RecordStore.useInMemorySqliteForTest(false);
  });

  test('HP-DATA-001: flushRemoteRowsForTest does nothing when signed out',
      () async {
    final sync = SyncService();
    sync.useClientForTest(makeClient((_) async => jsonRes([])), 'user_a');
    final task = TaskItem(
      id: 't_signout',
      title: 'Leak check',
      logicalDate: '2026-12-10',
      updatedAt: DateTime(2026, 12, 10, 12),
    );
    sync.onRemoteRowForTest('task', {
      'id': task.id,
      'sync_user_id': 'user_a',
      'data': task.toMap(),
    });
    // Simulate sign-out before the 200 ms batch timer fires.
    sync.useClientForTest(null, '');
    await sync.flushRemoteRowsForTest();

    final tasks = TasksStorageService().allTasks;
    expect(tasks.where((t) => t.id == task.id), isEmpty);
  });

  test('HP-DATA-001: pullTasks aborts if account changes mid-request', () async {
    final sync = SyncService();
    final gate = Completer<void>();
    final task = TaskItem(
      id: 't_mid_switch',
      title: 'Old account task',
      logicalDate: '2026-12-10',
      updatedAt: DateTime(2026, 12, 10, 12),
    );
    final client = makeClient((r) async {
      await gate.future;
      return jsonRes([
        {
          'id': task.id,
          'sync_user_id': 'user_a',
          'data': task.toMap(),
          'updated_at': '2026-12-10T12:00:00Z',
        },
      ]);
    });
    sync.useClientForTest(client, 'user_a');

    final pullFuture = sync.pullTasks();
    // Account switches while the HTTP request is in flight.
    await Future<void>.delayed(const Duration(milliseconds: 10));
    sync.useClientForTest(client, 'user_b');
    gate.complete();

    final count = await pullFuture;
    expect(count, 0);
    final tasks = TasksStorageService().allTasks;
    expect(tasks.where((t) => t.id == task.id), isEmpty);
  });

  test('HP-DATA-002: pullTasks loads persisted tombstones before filtering',
      () async {
    final sync = SyncService();
    // Persist a tombstone, then reset in-memory state (simulating fresh start).
    await sync.deleteTask('t_deleted');
    sync.resetTombstonesForTest();

    final task = TaskItem(
      id: 't_deleted',
      title: 'Should stay deleted',
      logicalDate: '2026-12-10',
      updatedAt: DateTime(2026, 12, 10, 12),
    );
    final client = makeClient((r) async {
      if (r.url.path.contains('study_os_deleted')) {
        return jsonRes([
          {'id': task.id},
        ]);
      }
      return jsonRes([
        {
          'id': task.id,
          'sync_user_id': 'user_a',
          'data': task.toMap(),
          'updated_at': '2026-12-10T12:00:00Z',
        },
      ]);
    });
    sync.useClientForTest(client, 'user_a');

    // Call pullTasks directly without calling pullTombstones() first.
    final pulled = await sync.pullTasks();
    expect(pulled, 0);
    expect(sync.isDeletedForTest('task', 't_deleted'), isTrue);
  });

  test('HP-DATA-003: batch pushChanged does not clobber newer concurrent push',
      () async {
    final sync = SyncService();
    final batchGate = Completer<void>();
    var firstBatch = true;
    final client = makeClient((r) async {
      if (r.url.path.contains('study_os_tasks') && r.method == 'POST') {
        if (firstBatch) {
          firstBatch = false;
          await batchGate.future;
          return jsonRes([
            {'id': 't_race'},
          ]);
        }
        return jsonRes({'id': 't_race', 'updated_at': '2026-12-10T12:05:00Z'});
      }
      return jsonRes([]);
    });
    sync.useClientForTest(client, 'user_a');

    final v1 = TaskItem(
      id: 't_race',
      title: 'v1',
      logicalDate: '2026-12-10',
      updatedAt: DateTime(2026, 12, 10, 12),
    ).toMap();
    final v2 = TaskItem(
      id: 't_race',
      title: 'v2',
      logicalDate: '2026-12-10',
      updatedAt: DateTime(2026, 12, 10, 12, 5),
    ).toMap();

    final batchFuture = sync.pushChangedForTest('task', [('t_race', v1)]);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    // A newer single-item push happens while the batch upsert is in flight.
    final singleFuture = sync.pushForTest('task', 't_race', v2);
    batchGate.complete();
    await Future.wait([batchFuture, singleFuture]);

    // Hash must reflect v2, not be overwritten by v1.
    expect(sync.needsPushForTest('task:t_race', v2), isFalse);
    expect(sync.needsPushForTest('task:t_race', v1), isTrue);
  });

  test('HP-RUN-001: CloudKvService.mergeDeepWork unions and sorts by ended_at',
      () {
    final merged = CloudKvService.mergeDeepWork(
      {
        'sessions': [
          {'id': 's1', 'ended_at': '2026-12-10T10:00:00Z'},
          {'id': 's2', 'ended_at': '2026-12-10T12:00:00Z'},
        ],
        'xp': 10,
      },
      {
        'sessions': [
          {'id': 's2', 'ended_at': '2026-12-10T12:00:00Z'},
          {'id': 's3', 'ended_at': '2026-12-10T11:00:00Z'},
        ],
        'xp': 20,
      },
      true,
    );
    final ids = [
      for (final s in merged['sessions'] as List) (s as Map)['id'],
    ];
    expect(ids, ['s2', 's3', 's1']);
    expect(merged['xp'], 20);
  });

  test('SyncEchoGuard matches canonicalized payloads regardless of key order',
      () {
    final guard = SyncEchoGuard();
    guard.rememberPush('task:1', {'b': 2, 'a': 1});
    expect(guard.isOwnPush('task:1', {'a': 1, 'b': 2}), isTrue);
    expect(
      SyncCodec.canonicalText({'a': 1, 'b': 2}),
      SyncCodec.canonicalText({'b': 2, 'a': 1}),
    );
  });
}
