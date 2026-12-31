import 'dart:convert';

import 'package:daily_tracker_app/core/utils/error_log.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/r2_archive_service.dart';
import 'package:daily_tracker_app/data/services/sync_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    RecordStore.useInMemorySqliteForTest(true);
  });

  tearDown(() {
    R2ArchiveService().configureForTest(client: null, baseUrl: null);
    RecordStore.useInMemorySqliteForTest(false);
  });

  void configure(http.Client client) => R2ArchiveService()
      .configureForTest(client: client, baseUrl: 'https://r2.test');

  test('R2ArchiveService is a safe no-op when unconfigured', () async {
    R2ArchiveService().configureForTest(baseUrl: '');
    final res = await R2ArchiveService().pullArchives(accessToken: 'tok');
    expect(res.months, isEmpty);
    expect(res.cursor, isNull);
    expect(
      await R2ArchiveService().uploadMonth(
        accessToken: 'tok',
        kind: 'slot',
        month: '2026-01',
        items: const [
          {'id': 's1'},
        ],
      ),
      isFalse,
    );
  });

  test('R2ArchiveService pulls changed months and advances cursor', () async {
    final seenPaths = <String>[];
    final mock = MockClient((req) async {
      seenPaths.add('${req.method} ${req.url.path}?${req.url.query}');
      expect(req.headers['Authorization'], 'Bearer jwt_123');
      if (req.url.path == '/manifest') {
        return http.Response(
          jsonEncode({
            'objects': [
              {
                'id': 'slot_2026-01',
                'updated_at': '2026-02-01T03:00:00.000Z',
                'size': 120,
              },
            ],
          }),
          200,
        );
      }
      if (req.url.path == '/archive/slot_2026-01') {
        return http.Response(
          jsonEncode({
            'kind': 'slot',
            'month': '2026-01',
            'items': [
              {
                'id': 'slot_r2_1',
                'logicalDate': '2026-01-15',
                'startTime': '09:00',
                'endTime': '10:00',
                'title': 'Archived slot',
                'updatedAt': '2026-01-15T10:00:00.000Z',
              },
            ],
          }),
          200,
        );
      }
      return http.Response('not found', 404);
    });

    R2ArchiveService().configureForTest(
      client: mock,
      baseUrl: 'https://r2.example.workers.dev/',
    );

    final res = await R2ArchiveService().pullArchives(
      accessToken: 'jwt_123',
      sinceCursor: '2026-01-01T00:00:00.000Z',
    );
    expect(res.months.length, 1);
    expect(res.cursor, '2026-02-01T03:00:00.000Z');
    expect(seenPaths.first,
        'GET /manifest?since=2025-12-31T23%3A59%3A30.000Z');

    final store = TasksStorageService();
    await store.clearAll();
    final items = [
      for (final m in res.months)
        for (final e in m['items'] as List)
          ScheduleSlotItem.fromMap(Map<String, dynamic>.from(e as Map)),
    ];
    await store.applyRemoteSlots(items);
    await store.applyRemoteSlots(items);
    expect(store.slotsForDate('2026-01-15').length, 1);
    expect(store.slotById('slot_r2_1')?.title, 'Archived slot');
  });

  test('uploadMonth, removeItems and deleteAll send the expected requests',
      () async {
    final seen = <String, String>{};
    var status = 200;
    configure(MockClient((req) async {
      seen['${req.method} ${req.url.path}'] = req.body;
      return http.Response('{}', status);
    }));
    final r2 = R2ArchiveService();
    expect(
      await r2.uploadMonth(
        accessToken: 't',
        kind: 'task',
        month: '2026-01',
        items: const [
          {'id': 't1'},
        ],
      ),
      isTrue,
    );
    expect(
        await r2.removeItems(accessToken: 't', kind: 'task', ids: ['t1']),
        isTrue);
    expect(await r2.deleteAll(accessToken: 't'), isTrue);
    expect(jsonDecode(seen['PUT /archive/task_2026-01']!)['items'], [
      {'id': 't1'},
    ]);
    expect(jsonDecode(seen['DELETE /items']!), {
      'kind': 'task',
      'ids': ['t1'],
    });
    expect(seen.containsKey('DELETE /account'), isTrue);

    status = 500;
    expect(await r2.deleteAll(accessToken: 't'), isFalse);
    expect(await r2.deleteAll(accessToken: ''), isFalse);
    r2.configureForTest(baseUrl: '');
    expect(await r2.deleteAll(accessToken: ''), isTrue);
  });

  group('pull cursor', () {
    Future<({List<Map<String, dynamic>> months, String? cursor})> pull(
        Map<String, http.Response> byMonth) {
      configure(MockClient((req) async {
        if (req.url.path == '/manifest') {
          return http.Response(
              jsonEncode({
                'objects': [
                  for (final m in byMonth.keys)
                    {
                      'id': 'slot_2026-$m',
                      'updated_at': '2026-12-${m}T03:00:00.000Z',
                    },
                ],
              }),
              200);
        }
        return byMonth[req.url.path.split('-').last]!;
      }));
      return R2ArchiveService().pullArchives(accessToken: 't');
    }

    http.Response good() => http.Response('{"kind":"slot","items":[]}', 200);

    test('stops before a month that failed', () async {
      final r = await pull({
        '01': good(),
        '02': http.Response('', 500),
        '03': good(),
      });
      expect(r.months.length, 2);
      expect(r.cursor, '2026-12-01T03:00:00.000Z');
    });

    test('does not move when the first month failed', () async {
      final r = await pull({'01': http.Response('', 503), '02': good()});
      expect(r.cursor, isNull);
    });

    test('moves past a removed and an unreadable month', () async {
      final r = await pull({
        '01': http.Response('', 404),
        '02': http.Response('{broken', 200),
      });
      expect(r.months, isEmpty);
      expect(r.cursor, '2026-12-02T03:00:00.000Z');
    });
  });

  test('a pull looks 30 seconds back and takes a known month once', () async {
    final paths = <String>[];
    final months = {'slot_2026-01': '2026-02-01T03:00:00.000Z'};
    configure(MockClient((r) async {
      if (r.url.path != '/manifest') {
        paths.add(r.url.path);
        return http.Response('{"kind":"slot","items":[]}', 200);
      }
      paths.add('since=${r.url.queryParameters['since']}');
      return http.Response(
          jsonEncode({
            'objects': [
              for (final e in months.entries)
                {'id': e.key, 'updated_at': e.value},
            ],
          }),
          200);
    }));
    final r2 = R2ArchiveService();
    final first = await r2.pullArchives(accessToken: 't');
    expect(first.cursor, '2026-02-01T03:00:00.000Z');

    paths.clear();
    months['slot_2025-12'] = '2026-02-01T03:00:00.000Z';
    final second =
        await r2.pullArchives(accessToken: 't', sinceCursor: first.cursor);
    expect(paths,
        ['since=2026-02-01T02:59:30.000Z', '/archive/slot_2025-12']);
    expect(second.months, hasLength(1));
    expect(second.cursor, isNull);

    paths.clear();
    await r2.pullArchives(accessToken: 't', sinceCursor: 'not a date');
    expect(paths.first, 'since=not a date');
  });

  test('a delete that skipped unreadable months is in the error log', () async {
    configure(MockClient(
        (_) async => http.Response('{"removed":1,"corrupt":2}', 200)));
    await ErrorLog.clear();
    expect(
        await R2ArchiveService()
            .removeItems(accessToken: 't', kind: 'slot', ids: ['a']),
        isTrue);
    expect(ErrorLog.asText(), contains('skipped 2 unreadable'));
  });

  test('a delete waits for the archive and is sent once', () async {
    final sync = SyncService();
    sync.resetTombstonesForTest();
    var status = 500;
    final bodies = <Map<String, dynamic>>[];
    configure(MockClient((req) async {
      if (req.url.path == '/items') {
        bodies.add(jsonDecode(req.body) as Map<String, dynamic>);
        return http.Response('{}', status);
      }
      return http.Response('{"objects":[]}', 200);
    }));
    await sync.deleteTasks(['s1', 's2']);
    await sync.deleteHabit('h1');

    expect(await sync.flushR2DeletesForTest('jwt'), 2);
    status = 200;
    expect(await sync.flushR2DeletesForTest('jwt'), 0);
    expect(await sync.flushR2DeletesForTest('jwt'), 0);
    expect(bodies, [
      for (var i = 0; i < 2; i++)
        {
          'kind': 'task',
          'ids': ['s1', 's2'],
        },
    ]);
  });

  test('a record made again leaves the archive delete queue', () async {
    final sync = SyncService();
    sync.resetTombstonesForTest();
    configure(MockClient((_) async => http.Response('', 500)));
    await sync.deleteTask('t1');
    expect(await sync.flushR2DeletesForTest('jwt'), 1);
    await sync.pushForTest('task', 't1', {'id': 't1'});
    expect(await sync.flushR2DeletesForTest('jwt'), 0);
  });
}
