import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/subject_tasks_service.dart';
import 'package:daily_tracker_app/data/services/sync_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _RlsDenied implements Exception {
  const _RlsDenied();
}

class FakeCloud {
  FakeCloud._(this._http);
  final HttpServer _http;
  int get port => _http.port;

  final tables = <String, Map<String, Map<String, dynamic>>>{};

  int? failAfter;
  String? failReadsOf;
  int requests = 0;
  DateTime _last = DateTime.utc(2000);

  static Future<FakeCloud> start() async {
    final c = FakeCloud._(await HttpServer.bind('127.0.0.1', 0));
    c._http.listen(c._answer);
    return c;
  }

  Future<void> stop() => _http.close(force: true);

  Map<String, Map<String, dynamic>> table(String name) => tables[name] ??= {};

  Set<String> ids(String name, {String? userId}) => {
        for (final r in table('study_os_$name').values)
          if (userId == null || r['sync_user_id'] == userId) '${r['id']}',
      };

  String _now() {
    final t = DateTime.now().toUtc();
    _last = t.isAfter(_last) ? t : _last.add(const Duration(microseconds: 1));
    if (_last.microsecond == 0) {
      _last = _last.add(const Duration(microseconds: 1));
    }
    return _last.toIso8601String();
  }

  static bool _deletedTable(String t) => t == 'study_os_deleted';
  static String _timeOf(String t) => _deletedTable(t) ? 'deleted_at' : 'updated_at';

  void _write(String t, String userId, Map<String, dynamic> row) {
    final claimed = row['sync_user_id'];
    if (claimed != null && '$claimed' != userId) {
      throw const _RlsDenied();
    }
    final key = _deletedTable(t)
        ? '$userId:${row['kind']}:${row['id']}'
        : '$userId:${row['id']}';
    table(t)[key] = {
      ...?table(t)[key],
      ...row,
      'sync_user_id': userId,
      _timeOf(t): _now(),
    };
  }

  static String _userIdOf(HttpRequest r) {
    final raw = r.headers.value('x-test-user-id') ?? r.headers.value('apikey');
    if (raw == null || raw.isEmpty || raw == 'anon') return 'user-1';
    return raw;
  }

  Future<void> _answer(HttpRequest r) async {
    final String body;
    try {
      body = await utf8.decodeStream(r);
    } on HttpException {
      return;
    }
    requests++;
    Object? out;
    var code = 200;
    final left = failAfter;
    final readFails =
        r.method == 'GET' && r.uri.pathSegments.last == failReadsOf;
    if (readFails || (left != null && left <= 0)) {
      code = 503;
      out = {'message': 'down'};
    } else {
      if (left != null) failAfter = left - 1;
      try {
        out = _run(
          r.method,
          r.uri,
          body.isEmpty ? null : jsonDecode(body),
          _userIdOf(r),
        );
        if (out is List &&
            '${r.headers['accept']}'.contains('vnd.pgrst.object')) {
          out = out.first;
        }
      } on _RlsDenied {
        code = 403;
        out = {
          'code': '42501',
          'message': 'new row violates row-level security policy',
        };
      }
    }
    r.response
      ..statusCode = code
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(out));
    await r.response.close();
  }

  Object? _run(String method, Uri uri, Object? body, String userId) {
    if (uri.path.contains('/realtime/')) return const <String, dynamic>{};
    final name = uri.pathSegments.last;
    if (uri.path.contains('/rpc/')) return _rpc(name, body as Map? ?? {}, userId);
    final where = _filter(uri.queryParametersAll);
    switch (method) {
      case 'POST':
        final rows = [
          for (final x in body is List ? body : [body])
            Map<String, dynamic>.from(x as Map),
        ];
        for (final x in rows) {
          _write(name, userId, x);
        }
        return rows
            .map((x) => {
                  ...x,
                  'sync_user_id': userId,
                  'updated_at': _last.toIso8601String(),
                })
            .toList();
      case 'DELETE':
        table(name).removeWhere(
            (_, x) => x['sync_user_id'] == userId && where(x));
        return [];
    }
    final time = _timeOf(name);
    final rows = table(name)
        .values
        .where((x) => x['sync_user_id'] == userId && where(x))
        .toList()
      ..sort((a, b) {
        for (final k in [time, 'id', 'kind']) {
          final c = '${a[k]}'.compareTo('${b[k]}');
          if (c != 0) return c;
        }
        return 0;
      });
    final limit = int.tryParse(uri.queryParameters['limit'] ?? '');
    return limit == null ? rows : rows.take(limit).toList();
  }

  static bool Function(Map<String, dynamic>) _filter(
      Map<String, List<String>> query) {
    final tests = <bool Function(Map<String, dynamic>)>[];
    bool Function(Map<String, dynamic>) one(String col, String op, String v) {
      int cmp(Map<String, dynamic> r) {
        final a = '${r[col]}';
        if (!col.endsWith('_at')) return a.compareTo(v);
        return DateTime.parse(a).compareTo(DateTime.parse(v));
      }

      return switch (op) {
        'eq' => (r) => cmp(r) == 0,
        'gt' => (r) => cmp(r) > 0,
        'gte' => (r) => cmp(r) >= 0,
        _ => throw StateError('filter $op'),
      };
    }

    bool Function(Map<String, dynamic>) term(String t) {
      final a = t.indexOf('.'), b = t.indexOf('.', a + 1);
      return one(t.substring(0, a), t.substring(a + 1, b), t.substring(b + 1));
    }

    query.forEach((col, values) {
      if (const {'select', 'order', 'limit', 'offset', 'on_conflict', 'columns'}
          .contains(col)) {
        return;
      }
      for (final v in values) {
        if (col == 'or') {
          final parts = <bool Function(Map<String, dynamic>)>[];
          for (final m in RegExp(r'and\(([^)]*)\)|([^,()]+)')
              .allMatches(v.substring(1, v.length - 1))) {
            final group = m[1];
            if (group == null) {
              parts.add(term(m[2]!));
            } else {
              final all = group.split(',').map(term).toList();
              parts.add((r) => all.every((f) => f(r)));
            }
          }
          tests.add((r) => parts.any((f) => f(r)));
        } else if (v.startsWith('in.(')) {
          final ids = v
              .substring(4, v.length - 1)
              .split(',')
              .map((s) => s.replaceAll('"', ''))
              .toSet();
          tests.add((r) => ids.contains('${r[col]}'));
        } else {
          final dot = v.indexOf('.');
          if (dot > 0) {
            tests.add(one(col, v.substring(0, dot), v.substring(dot + 1)));
          }
        }
      }
    });
    return (r) => tests.every((f) => f(r));
  }

  Object? _rpc(String name, Map p, String userId) {
    String? newest(String t) {
      String? m;
      for (final r in table('study_os_$t').values) {
        if (r['sync_user_id'] != userId) continue;
        final v = '${r[_timeOf('study_os_$t')]}';
        if (m == null || v.compareTo(m) > 0) m = v;
      }
      return m;
    }

    List<int> bitsOf(String habit, int year) {
      final row = table('study_os_habit_years')['$userId:${habit}_y$year'];
      return row == null
          ? List.filled(46, 0)
          : [...base64Decode('${(row['data'] as Map)['bits']}')];
    }

    void save(String habit, int year, List<int> bits) =>
        _write('study_os_habit_years', userId, {
          'id': '${habit}_y$year',
          'sync_user_id': userId,
          'data': {'habit_id': habit, 'year': year, 'bits': base64Encode(bits)},
        });

    void setDay(String habit, String day, bool done) {
      final d = DateTime.parse('${day}T00:00:00Z');
      final n = d.difference(DateTime.utc(d.year)).inDays;
      final b = bitsOf(habit, d.year);
      b[n ~/ 8] = done ? b[n ~/ 8] | 1 << n % 8 : b[n ~/ 8] & ~(1 << n % 8);
      save(habit, d.year, b);
    }

    Map merge(Map x) {
      final habit = '${x['habit_id'] ?? x['p_habit_id']}';
      final year = (x['year'] ?? x['p_year']) as int;
      final b = bitsOf(habit, year);
      final add = base64Decode('${x['bits'] ?? x['p_bits']}');
      for (var i = 0; i < b.length && i < add.length; i++) {
        b[i] |= add[i];
      }
      save(habit, year, b);
      return {'habit_id': habit, 'year': year, 'bits': base64Encode(b)};
    }

    switch (name) {
      case 'study_os_sync_digest':
        return {
          for (final t in const [
            'tasks', 'habits', 'habit_logs', 'habit_years', 'subject_tasks',
            'slots', 'deleted', 'kv', 'archive',
          ])
            t: newest(t),
        };
      case 'study_os_set_habit_days':
        final ops = p['p_ops'] as List;
        for (final o in ops) {
          setDay('${o['habit_id']}', '${o['day']}', o['done'] as bool);
        }
        return ops.length;
      case 'study_os_set_habit_day':
        setDay('${p['p_habit_id']}', '${p['p_day']}', p['p_done'] as bool);
        return null;
      case 'study_os_merge_habit_years':
        return [for (final x in p['p_items'] as List) merge(x as Map)];
      case 'study_os_merge_habit_year':
        return merge(p)['bits'];
    }
    return null;
  }
}

typedef _Job = ({Future<Object?> Function() run, SendPort reply});

class Device {
  Device._(this._isolate, this._port, this._cloud, this.userId);
  final Isolate _isolate;
  final SendPort _port;
  final FakeCloud _cloud;
  final String userId;

  static Future<Device> start(
    FakeCloud cloud,
    DateTime now, {
    String userId = 'user-1',
  }) async {
    final ready = ReceivePort();
    final isolate = await Isolate.spawn(_main, ready.sendPort);
    final d = Device._(isolate, await ready.first as SendPort, cloud, userId);
    await d.clock(now);
    await d.online();
    return d;
  }

  static Future<void> _main(SendPort ready) async {
    SettingsService.systemLanguage = () => 'uk';
    SyncService.register();
    SharedPreferences.setMockInitialValues({});
    RecordStore.useInMemorySqliteForTest(true);
    final port = ReceivePort();
    ready.send(port.sendPort);
    await for (final job in port.cast<_Job>()) {
      try {
        job.reply.send((await job.run(), null));
      } catch (e, st) {
        job.reply.send((null, '$e\n$st'));
      }
    }
  }

  Future<T> on<T>(Future<T> Function() job) async {
    final reply = ReceivePort();
    _port.send((run: job as Future<Object?> Function(), reply: reply.sendPort));
    final (value, error) = await reply.first as (Object?, String?);
    if (error != null) throw StateError(error);
    return value as T;
  }

  Future<void> clock(DateTime now) =>
      on(() async => LogicalDateHelper.clock = () => now);

  Future<void> online() => _connect(_cloud.port, userId);
  Future<void> _connect(int port, String owner) => on(() async {
        SyncService().useClientForTest(
            SupabaseClient('http://127.0.0.1:$port', owner,
                authOptions: const AuthClientOptions(autoRefreshToken: false)),
            owner);
        await TasksStorageService().init();
        await HabitsStorageService().init();
        await SubjectTasksService().init();
      });

  Future<void> offline() =>
      on(() async => SyncService().useClientForTest(null, ''));

  Future<bool> sync() => on(() async {
        await Future<void>.delayed(const Duration(milliseconds: 60));
        await SyncService().syncAll();
        return !SyncService().lastSyncFailed;
      });

  Future<List<String>> state() => on(() async {
        final h = HabitsStorageService();
        return [
          for (final t in TasksStorageService().allTasks)
            'task ${t.id} ${t.title} ${t.logicalDate} ${t.isCompleted}',
          for (final s in TasksStorageService().allSlots)
            'slot ${s.id} ${s.title} ${s.logicalDate} ${s.startTime} ${s.isDone}',
          for (final s in await SubjectTasksService().getAllTasks())
            'subject ${s.id} ${s.title} ${s.status.name}',
          for (final x in h.allHabits)
            'habit ${x.id} ${x.title} ${(h.getCompletedDateKeys(x.id).toList()..sort()).join(',')} '
                '${h.calculateCurrentStreak(x.id)}/${h.calculateBestStreak(x.id)}',
        ]..sort();
      });

  void stop() => _isolate.kill(priority: Isolate.immediate);
}
