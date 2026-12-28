import '../../core/utils/error_log.dart';
import '../../core/utils/logical_date_helper.dart';
import '../../core/utils/stable_hash.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/corrupt_copy.dart';

import 'idb_driver.dart';
import 'record_store_native_stub.dart'
    if (dart.library.io) 'record_store_native.dart'
    as native;
import 'record_store_web_stub.dart'
    if (dart.library.js_interop) 'record_store_web.dart'
    as web_idb;

/// A store did not save a change: the write failed, or the store refused
/// it because its last read failed. The store has put its memory lists
/// back to what storage holds, so the screen shows the saved state.
class StorageWriteException implements Exception {
  const StorageWriteException(this.store, [this.cause]);

  final String store;
  final Object? cause;

  @override
  String toString() => 'StorageWriteException($store): $cause';
}

/// Lists of app records, named by their old SharedPreferences keys. SQLite on
/// Android and Windows (one row per record), IndexedDB on the web,
/// SharedPreferences as a fallback and in tests.
class RecordStore {
  RecordStore._();

  static const tasks = 'app_user_daily_tasks_v2';
  static const slots = 'app_user_schedule_slots_v2';
  static const habits = 'app_user_habits_v3';

  /// Old form of habit days (one row per done day). Read once and moved to
  /// [habitYears]; kept for older backups.
  static const habitLogs = 'app_habit_logs_v1';

  /// Habit days: one row per habit and year, the days as 366 bits
  /// (year_bits.dart), the same form as the cloud.
  static const habitYears = 'app_habit_years_v1';
  static const subjectTasks = 'subject_tasks_storage_v1';
  static const deepWorkSessions = 'deep_work_sessions_v1';

  /// Every collection kept here (also the keys a backup file uses).
  static const collections = {
    tasks,
    slots,
    habits,
    habitLogs,
    habitYears,
    subjectTasks,
    deepWorkSessions,
  };

  static _Backend? _backend;
  static Future<_Backend>? _opening;
  static bool _maintenancePending = false;

  /// Runs deferred SQLite compaction/vacuum once per day after first frame.
  static Future<void> runDeferredMaintenance() async {
    if (!_maintenancePending) return;
    _maintenancePending = false;
    final b = _backend;
    if (b is _SqliteBackend) {
      native.maintainDatabase(b.db);
    }
  }

  static Future<_Backend> _get() {
    final b = _backend;
    if (b != null) return Future.value(b);
    return _opening ??= _open()
        .then((b) {
          _backend = b;
          return b;
        })
        .whenComplete(() => _opening = null);
  }

  static Future<_Backend> _open() async {
    if (_forced != null) return _forced!;
    if (!kIsWeb) {
      final p = await SharedPreferences.getInstance();
      try {
        // The whole file is checked once a day (it reads every page);
        // a damaged header is caught at every open anyway.
        final today =
            LogicalDateHelper.formatKey(LogicalDateHelper.currentLogicalDate());
        final check = p.getString(_checkedDayKey) != today;
        final db = await native.openAppDatabase(check: check);
        if (db != null) {
          if (!(p.getBool(_onSqliteKey) ?? false)) {
            await p.setBool(_onSqliteKey, true);
          }
          if (check) {
            await p.setString(_checkedDayKey, today);
            _maintenancePending = true;
          }
          if (db.setAside != null) {
            ErrorLog.record(
                StateError('damaged database set aside: ${db.setAside}'),
                StackTrace.current);
            damagedDatabaseReplaced.value = true;
          }
          return _SqliteBackend(db);
        }
      } catch (e) {
        ErrorLog.note('RECORD STORE: SQLite not available', e);
        // The data is in the database already: the old prefs are empty, and an
        // empty list would be saved over it. Fail; the next call tries again.
        if (p.getBool(_onSqliteKey) ?? false) rethrow;
      }
    }
    if (kIsWeb) {
      final p = await SharedPreferences.getInstance();
      try {
        final driver = await web_idb.openBrowserIdbDriver();
        if (driver != null) {
          final backend = _IdbBackend(driver);
          await backend.ensureMigrated();
          if (!(p.getBool(_onIdbKey) ?? false)) {
            await p.setBool(_onIdbKey, true);
          }
          return backend;
        }
      } catch (e, st) {
        ErrorLog.record(e, st);
        debugPrint('[RECORD STORE] IndexedDB not available: $e');
        if (p.getBool(_onIdbKey) ?? false) rethrow;
      }
    }
    // No database on this device yet (a missing plugin in tests, an old
    // device, or web with IndexedDB disabled): the old store keeps working.
    return _PrefsBackend();
  }

  /// Keys of [readText] that move from SharedPreferences to IndexedDB on the
  /// web (not `*_fetched_at` and keys used only in prefs).
  @visibleForTesting
  static bool isMigratedTextKey(String k) {
    if (k.startsWith('kpi_schedule_cache_v3_') && !k.endsWith('_fetched_at')) {
      return true;
    }
    if (k.startsWith('kpi_exams_cache_v1_') && !k.endsWith('_fetched_at')) {
      return true;
    }
    if (k == 'kpi_groups_directory_cache_v1' ||
        k == 'calendar_events_cache_v1' ||
        k == 'sync_tombstones_v1' ||
        k == 'sync_hashes_v1' ||
        k == 'sync_pull_cursor_v1' ||
        k == 'sync_habit_day_ops_v1' ||
        k == 'sync_unparsed_since_v1') {
      return true;
    }
    return k.startsWith('sync_account_switch_backup_v1_');
  }

  static _Backend? _forced;

  /// Set once the database opened on this device.
  static const _onSqliteKey = 'record_store_on_sqlite_v1';

  /// Set once IndexedDB opened on this web origin.
  static const _onIdbKey = 'record_store_on_idb_v1';

  /// Bumped when another browser tab modifies IndexedDB so stores reload.
  static final ValueNotifier<int> externalChanges = ValueNotifier(0);

  /// The logical day of the last full database check.
  static const _checkedDayKey = 'record_store_checked_day_v1';

  /// True after the database file was found damaged at open and an empty
  /// one took its place (the damaged file is kept next to it). main.dart
  /// then restores the last automatic backup and tells the user.
  static final ValueNotifier<bool> damagedDatabaseReplaced =
      ValueNotifier(false);

  /// Tests: SQLite in memory (fresh each call), or null for the
  /// SharedPreferences store again.
  @visibleForTesting
  static void useInMemorySqliteForTest(bool on) {
    _backend?.close();
    _backend = null;
    _opening = null;
    _forced = on ? _SqliteBackend(native.openInMemoryDatabase()) : null;
  }

  /// Tests: inject an [IdbDriver] (or null to restore default backend).
  @visibleForTesting
  static void useIdbForTest(IdbDriver? driver) {
    _backend?.close();
    _backend = null;
    _opening = null;
    _forced = driver != null ? _IdbBackend(driver) : null;
  }

  /// Tests: every write throws (a full disk, a locked database).
  @visibleForTesting
  static bool failWritesForTest = false;

  static void _checkWrite() {
    if (failWritesForTest) throw StateError('write refused (test)');
  }

  /// True when records live in SQLite on this device.
  @visibleForTesting
  static Future<bool> get usesSqlite async => (await _get()) is _SqliteBackend;

  /// The JSON list of [collection], or null when it has none.
  static Future<String?> readJson(String collection) async =>
      (await _get()).readJson(collection);

  /// Individual JSON row strings of [collection] in stored order, or null
  /// when empty or unsupported by the backend. Avoids concatenating thousands
  /// of rows into one giant string on cold start.
  static Future<List<String>?> readRowStrings(String collection) async =>
      (await _get()).readRowStrings(collection);

  /// Replaces [collection] with [items] (each a map with an "id"). Only
  /// changed records are written. The list order is kept.
  static Future<void> writeList(
    String collection,
    List<Map<String, dynamic>> items,
  ) async {
    try {
      _checkWrite();
      await (await _get()).writeList(collection, items);
    } catch (e, st) {
      // The app shows a message (main.dart listens): a full disk must not
      // lose changes without a word.
      ErrorLog.record(e, st, tag: 'SAVE $collection');
      saveFailures.value++;
      rethrow;
    }
  }

  /// Adds [row] on top of [collection], or replaces the row with its id. False
  /// on the one-text store: the caller then saves the whole list.
  static Future<bool> prependRowIfSqlite(
    String collection,
    Map<String, dynamic> row,
  ) async {
    try {
      _checkWrite();
      final b = await _get();
      if (b is! _RowBackend) return false;
      await b.writeRows(collection, [row], const [], prepend: true);
      return true;
    } catch (e, st) {
      ErrorLog.record(e, st, tag: 'SAVE $collection');
      saveFailures.value++;
      rethrow;
    }
  }

  /// Writes only the given records: [upserts] (with an "id") and [deleteIds].
  /// The one-text store writes [all] instead. A new row goes last, or first
  /// with [prepend].
  static Future<void> writeRows(
    String collection, {
    List<Map<String, dynamic>> upserts = const [],
    List<String> deleteIds = const [],
    required List<Map<String, dynamic>> Function() all,
    bool prepend = false,
  }) async {
    try {
      _checkWrite();
      final b = await _get();
      if (b is _RowBackend) {
        await b.writeRows(collection, upserts, deleteIds, prepend: prepend);
      } else {
        await b.writeList(collection, all());
      }
    } catch (e, st) {
      ErrorLog.record(e, st, tag: 'SAVE $collection');
      saveFailures.value++;
      rethrow;
    }
  }

  /// Counts failed saves of record lists in this run.
  static final ValueNotifier<int> saveFailures = ValueNotifier(0);

  /// Counts a save that a store refused itself (its last read failed), so
  /// the app shows the same message as for a failed write.
  static void reportSkippedSave() => saveFailures.value++;

  /// Every collection as JSON text, for a backup file (the old keys).
  static Future<Map<String, String>> exportAll() async {
    final out = <String, String>{};
    for (final c in collections) {
      final j = await readJson(c);
      if (j != null) out[c] = j;
    }
    return out;
  }

  /// A backup restore wrote collections into SharedPreferences (the file
  /// format): move them into the database. A collection the file did not
  /// have ([inFile] lacks it) is emptied, as the old store did.
  static Future<void> absorbFromPrefs({Set<String>? inFile}) async {
    final b = await _get();
    await b.absorbFromPrefs();
    if (inFile == null || b is! _RowBackend) return;
    for (final c in collections) {
      if (!inFile.contains(c)) await b.writeList(c, const []);
    }
  }

  /// Restores collections directly into the active backend without passing
  /// multi-MB JSON strings through `SharedPreferences` / `localStorage`.
  static Future<void> restoreCollections(
    Map<String, String> collectionsJson,
  ) async {
    final b = await _get();
    final p = await SharedPreferences.getInstance();
    for (final c in collections) {
      final raw = collectionsJson[c];
      if (raw == null) {
        await b.writeList(c, const []);
        continue;
      }
      final items = await _decodeListForRestore(p, c, raw);
      if (items != null) {
        await b.writeList(c, items);
      }
    }
  }

  static Future<List<Map<String, dynamic>>?> _decodeListForRestore(
    SharedPreferences p,
    String collection,
    String raw, {
    Future<String?> Function(String key)? readText,
    Future<void> Function(String key, String value)? writeText,
  }) async {
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (e, st) {
      ErrorLog.record(e, st);
    }
    if (decoded is List) {
      return [
        for (final e in decoded)
          if (e is Map) Map<String, dynamic>.from(e),
      ];
    }
    await keepCorruptCopy(
      p,
      collection,
      raw,
      readText: readText,
      writeText: writeText,
    );
    return null;
  }

  /// Full reset: every collection and every text is emptied.
  static Future<void> clearAll() async {
    final b = await _get();
    await b.clearAll();
    if (b is _IdbBackend) {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_onIdbKey, true);
    } else if (b is _SqliteBackend) {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_onSqliteKey, true);
    }
  }

  /// One large text that is not a record list (a server cache, the sync
  /// state). In SQLite: on Windows each prefs write rewrites the whole file.
  static Future<String?> readText(String key) async =>
      (await _get()).readText(key);

  /// Stores [value] under [key]; null removes it.
  static Future<void> writeText(String key, String? value) async {
    _checkWrite();
    await (await _get()).writeText(key, value);
  }

  /// Removes every text whose key passes [test].
  static Future<void> removeTexts(bool Function(String key) test) async =>
      (await _get()).removeTexts(test);

  /// Flushes the WAL to the main database file on native platforms.
  static Future<void> checkpoint() async {
    final b = await _get();
    if (b is _SqliteBackend) {
      await b._checkpoint();
    }
  }

  /// Whether persistent storage was granted on Web (`null` on native or unknown).
  static final ValueNotifier<bool?> webStoragePersisted = ValueNotifier<bool?>(null);
}

abstract class _Backend {
  Future<String?> readJson(String collection);
  Future<List<String>?> readRowStrings(String collection) async => null;
  Future<void> writeList(String collection, List<Map<String, dynamic>> items);
  Future<void> absorbFromPrefs();
  Future<void> clearAll();
  Future<String?> readText(String key);
  Future<void> writeText(String key, String? value);
  Future<void> removeTexts(bool Function(String key) test);
  void close() {}
}

abstract class _RowBackend extends _Backend {
  Future<void> writeRows(
    String collection,
    List<Map<String, dynamic>> upserts,
    List<String> deleteIds, {
    bool prepend = false,
  });
}

/// The old store: one JSON text per collection in SharedPreferences.
class _PrefsBackend extends _Backend {
  static const _textIndexKey = 'record_store_text_keys_v1';

  Future<Set<String>> _textKeys(SharedPreferences p) async =>
      (p.getStringList(_textIndexKey) ?? const <String>[]).toSet();

  @override
  Future<String?> readJson(String collection) async =>
      (await SharedPreferences.getInstance()).getString(collection);

  @override
  Future<void> writeList(
    String collection,
    List<Map<String, dynamic>> items,
  ) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(collection, jsonEncode(items));
  }

  @override
  Future<void> absorbFromPrefs() async {} // already there

  @override
  Future<void> clearAll() async {
    final p = await SharedPreferences.getInstance();
    for (final c in RecordStore.collections) {
      await p.remove(c);
    }
    for (final k in await _textKeys(p)) {
      await p.remove(k);
    }
    await p.remove(_textIndexKey);
  }

  @override
  Future<String?> readText(String key) async =>
      (await SharedPreferences.getInstance()).getString(key);

  @override
  Future<void> writeText(String key, String? value) async {
    final p = await SharedPreferences.getInstance();
    final keys = await _textKeys(p);
    if (value == null) {
      await p.remove(key);
      if (keys.remove(key)) {
        await p.setStringList(_textIndexKey, keys.toList());
      }
    } else {
      await p.setString(key, value);
      if (keys.add(key)) {
        await p.setStringList(_textIndexKey, keys.toList());
      }
    }
  }

  @override
  Future<void> removeTexts(bool Function(String key) test) async {
    final p = await SharedPreferences.getInstance();
    final keys = await _textKeys(p);
    var indexChanged = false;
    for (final k in p.getKeys().where(test).toList()) {
      await p.remove(k);
      if (keys.remove(k)) indexChanged = true;
    }
    if (indexChanged) {
      await p.setStringList(_textIndexKey, keys.toList());
    }
  }
}

/// Compact 62-bit fingerprint of a JSON row string, replacing full raw JSON
/// strings in [_SqliteBackend._mirror] to save ~2.8 MB of RAM on 5-year DBs.
final class _RowSig {
  const _RowSig(this.len, this.h1, this.h2);

  final int len;
  final int h1;
  final int h2;

  static _RowSig of(String s) {
    var a = 0x811c9dc5 & 0x7fffffff;
    var b = 0x01000193 & 0x7fffffff;
    for (var i = 0; i < s.length; i++) {
      final c = s.codeUnitAt(i);
      a = fnvMul(a ^ c) & 0x7fffffff;
      b = ((((b + c) & 0x7fffffff) + ((b << 6) & 0x7fffffff)) ^ (b >> 2)) &
          0x7fffffff;
    }
    return _RowSig(s.length, a, b);
  }

  @override
  bool operator ==(Object other) =>
      other is _RowSig && other.len == len && other.h1 == h1 && other.h2 == h2;

  @override
  int get hashCode => Object.hash(len, h1, h2);
}

/// SQLite: table `records(coll, rid, pos, data)`. A compact fingerprint of
/// what the database holds is kept in memory, so a save compares and writes
/// only the changed rows without retaining full JSON bodies in RAM.
class _SqliteBackend extends _RowBackend {
  _SqliteBackend(this.db) {
    db.execute('''
      create table if not exists records (
        coll text not null,
        rid text not null,
        pos integer not null,
        data text not null,
        primary key (coll, rid)
      )''');
    db.execute(
      'create table if not exists meta (k text primary key, v text not null)',
    );
    db.execute(
      'create table if not exists texts (k text primary key, v text not null)',
    );
    db.execute(
      'create index if not exists idx_records_coll_pos on records(coll, pos)',
    );
    native.runSchemaMigrations(db);
  }

  native.AppStatement? _upsertStmt;
  native.AppStatement? _deleteStmt;
  final Set<String> _cleanedTextPrefs = {};
  final Map<String, ({int min, int max})> _posBounds = {};

  Future<void> _checkpoint() async {
    db.execute('pragma wal_checkpoint(truncate)');
  }

  final native.AppDatabase db;
  final Map<String, Map<String, (int, _RowSig)>> _mirror = {};

  /// Loads [collection] into memory; the first time on this device, its
  /// old SharedPreferences value moves into the database.
  Future<Map<String, (int, _RowSig)>> _rows(String collection) {
    final have = _mirror[collection];
    if (have != null) return Future.value(have);
    // Two first reads share one load, or the second would replace the first's
    // rows. Block body on purpose: with an arrow whenComplete waits for
    // itself.
    return _loading[collection] ??= _load(collection).whenComplete(() {
      _loading.remove(collection);
    });
  }

  final Map<String, Future<Map<String, (int, _RowSig)>>> _loading = {};

  Future<Map<String, (int, _RowSig)>> _load(String collection) async =>
      (await _loadWithStrings(collection)).$1;

  Future<(Map<String, (int, _RowSig)>, List<String>)> _loadWithStrings(
    String collection,
  ) async {
    final migrated = db.select('select v from meta where k = ?', [
      'moved:$collection',
    ]);
    if (migrated.isEmpty) await _moveFromPrefs(collection);
    final rows = <String, (int, _RowSig)>{};
    final out = <String>[];
    for (final r in db.select(
      'select rid, pos, data from records where coll = ? order by pos asc',
      [collection],
    )) {
      final data = r['data'] as String;
      rows[r['rid'] as String] = (r['pos'] as int, _RowSig.of(data));
      out.add(data);
    }
    return (_mirror[collection] = rows, out);
  }

  Future<List<Map<String, dynamic>>?> _decodePrefsList(
    SharedPreferences p,
    String collection,
    String raw,
  ) async {
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (e, st) {
      // Not silent: kept in the error log (type and place only).
      ErrorLog.record(e, st);
    }
    if (decoded is List) {
      return [
        for (final e in decoded)
          if (e is Map) Map<String, dynamic>.from(e),
      ];
    }
    // Unreadable: kept as a backup copy before the key is removed.
    await keepCorruptCopy(p, collection, raw);
    return null;
  }

  Future<void> _moveFromPrefs(String collection) async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(collection);
    if (raw != null) {
      final items = await _decodePrefsList(p, collection, raw);
      if (items != null) _replace(collection, items);
    }
    db.execute('insert or replace into meta (k, v) values (?, ?)', [
      'moved:$collection',
      DateTime.now().toIso8601String(),
    ]);
    // The database holds it now; the old copy would only go stale.
    if (raw != null) await p.remove(collection);
  }

  /// Row key of each item: its id; a repeated or missing id gets a suffix,
  /// so no record is lost.
  static List<(String, String)> _keyed(List<Map<String, dynamic>> items) {
    final seen = <String, int>{};
    final out = <(String, String)>[];
    for (var i = 0; i < items.length; i++) {
      final base = '${items[i]['id'] ?? '#$i'}';
      final n = seen[base] = (seen[base] ?? 0) + 1;
      out.add((n == 1 ? base : '$base#$n', jsonEncode(items[i])));
    }
    return out;
  }

  /// Gap between the places of a renumbered list, so that a later item can
  /// go between two neighbours without renumbering the whole list.
  static const int _placeGap = 1024;

  /// The place of each row, rising in list order. A place that still fits
  /// stays, so one change does not rewrite the rows after it.
  static List<int> _places(
    List<String> ids,
    Map<String, (int, _RowSig)> old,
  ) {
    final n = ids.length;
    final stored = [for (final id in ids) old[id]?.$1];
    final anchors = _risingIndexes(stored);
    List<int> renumbered() => [for (var i = 0; i < n; i++) i * _placeGap];
    if (anchors.isEmpty) return renumbered();
    final out = List<int>.filled(n, 0);
    var from = 0; // first index not placed yet
    int? lo; // place of the last anchored row before [from]
    for (final at in [...anchors, n]) {
      final hi = at < n ? stored[at] : null;
      final count = at - from;
      if (count > 0) {
        if (lo != null && (hi == null || hi - lo - 1 >= count)) {
          for (var t = 0; t < count; t++) {
            out[from + t] = lo + 1 + t;
          }
        } else if (lo == null && hi != null) {
          for (var t = 0; t < count; t++) {
            out[from + t] = hi - count + t;
          }
        } else {
          return renumbered();
        }
      }
      if (at < n) {
        out[at] = hi!;
        lo = hi;
        from = at + 1;
      }
    }
    return out;
  }

  /// Indexes (ascending) of a longest run of strictly rising values in [v];
  /// null entries are skipped. Patience sorting, O(n log n).
  static List<int> _risingIndexes(List<int?> v) {
    final tails = <int>[]; // tails[k]: index that ends a run of length k+1
    final before = List<int>.filled(v.length, -1);
    for (var i = 0; i < v.length; i++) {
      final x = v[i];
      if (x == null) continue;
      var lo = 0, hi = tails.length;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        if (v[tails[mid]]! < x) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      if (lo > 0) before[i] = tails[lo - 1];
      if (lo == tails.length) {
        tails.add(i);
      } else {
        tails[lo] = i;
      }
    }
    final out = <int>[];
    var k = tails.isEmpty ? -1 : tails.last;
    while (k != -1) {
      out.add(k);
      k = before[k];
    }
    return out.reversed.toList();
  }

  /// Writes the difference between the database and [items].
  void _replace(String collection, List<Map<String, dynamic>> items) {
    final old =
        _mirror[collection] ??
        {
          for (final r in db.select(
            'select rid, pos, data from records where coll = ?',
            [collection],
          ))
            r['rid'] as String: (
              r['pos'] as int,
              _RowSig.of(r['data'] as String),
            ),
        };
    final keyed = _keyed(items);
    final places = _places([for (final k in keyed) k.$1], old);
    final next = <String, (int, _RowSig)>{};
    final nextJson = <String, String>{};
    for (var i = 0; i < keyed.length; i++) {
      final id = keyed[i].$1;
      final json = keyed[i].$2;
      next[id] = (places[i], _RowSig.of(json));
      nextJson[id] = json;
    }
    _writeRows((upsert, delete) {
      for (final e in next.entries) {
        if (old[e.key] != e.value) {
          upsert.execute([collection, e.key, e.value.$1, nextJson[e.key]!]);
        }
      }
      for (final k in old.keys) {
        if (!next.containsKey(k)) delete.execute([collection, k]);
      }
    });
    _mirror[collection] = next;
    _posBounds.remove(collection);
  }

  @override
  Future<List<String>?> readRowStrings(String collection) async {
    final have = _mirror[collection];
    if (have == null && !_loading.containsKey(collection)) {
      final future = _loadWithStrings(collection);
      final derived = future.then((v) => v.$1).whenComplete(() {
        _loading.remove(collection);
      });
      _loading[collection] = derived;
      // Callers below await `future`; ignore duplicate unhandled errors on `derived`.
      derived.ignore();
      final (_, out) = await future;
      return out.isEmpty ? null : out;
    }
    final rows = await _rows(collection);
    if (rows.isEmpty) return null;
    return [
      for (final r in db.select(
        'select data from records where coll = ? order by pos asc',
        [collection],
      ))
        r['data'] as String,
    ];
  }

  @override
  Future<String?> readJson(String collection) async {
    final list = await readRowStrings(collection);
    if (list == null || list.isEmpty) return null;
    return '[${list.join(',')}]';
  }

  @override
  Future<void> writeList(
    String collection,
    List<Map<String, dynamic>> items,
  ) async {
    await _rows(collection);
    _replace(collection, items);
  }

  @override
  Future<void> writeRows(
    String collection,
    List<Map<String, dynamic>> upserts,
    List<String> deleteIds, {
    bool prepend = false,
  }) async {
    final rows = await _rows(collection);
    var bounds = _posBounds[collection];
    if (bounds == null) {
      var minP = 0;
      var maxP = -1;
      for (final r in rows.values) {
        if (r.$1 > maxP) maxP = r.$1;
        if (r.$1 < minP) minP = r.$1;
      }
      bounds = (min: minP, max: maxP);
    }
    var nextPos = bounds.max + 1;
    var firstPos = bounds.min;
    final changes = <String, (int, _RowSig)>{};
    final changeJson = <String, String>{};
    // Prepended rows keep their own order: the last one gets the lowest
    // place first.
    for (final m in prepend ? upserts.reversed : upserts) {
      final rawId = m['id'];
      if (rawId == null || '$rawId'.isEmpty) {
        throw ArgumentError.value(
          rawId,
          'id',
          'RecordStore.writeRows requires a non-empty id',
        );
      }
      final id = '$rawId';
      final pos =
          rows[id]?.$1 ?? changes[id]?.$1 ?? (prepend ? --firstPos : nextPos++);
      final json = jsonEncode(m);
      changes[id] = (pos, _RowSig.of(json));
      changeJson[id] = json;
    }
    _writeRows((upsert, delete) {
      for (final e in changes.entries) {
        if (rows[e.key] != e.value) {
          upsert.execute([collection, e.key, e.value.$1, changeJson[e.key]!]);
        }
      }
      for (final id in deleteIds) {
        if (rows.containsKey(id)) delete.execute([collection, id]);
      }
    });
    // The memory copy changes only after the commit.
    rows.addAll(changes);
    deleteIds.forEach(rows.remove);
    if (deleteIds.isNotEmpty) {
      _posBounds.remove(collection);
    } else {
      _posBounds[collection] = (min: firstPos, max: nextPos - 1);
    }
  }

  @override
  Future<void> absorbFromPrefs() async {
    final p = await SharedPreferences.getInstance();
    for (final c in RecordStore.collections) {
      final raw = p.getString(c);
      if (raw == null) continue;
      final items = await _decodePrefsList(p, c, raw);
      if (items != null) {
        await _rows(c);
        _replace(c, items);
      }
      await p.remove(c);
    }
  }

  @override
  Future<void> clearAll() async {
    // One transaction: a failure half-way leaves the store as it was.
    _transaction(() {
      db.execute('delete from records');
      db.execute('delete from texts');
      // A wiped store must not take old prefs values in again.
      for (final c in RecordStore.collections) {
        db.execute('insert or replace into meta (k, v) values (?, ?)', [
          'moved:$c',
          DateTime.now().toIso8601String(),
        ]);
      }
    });
    _mirror.clear();
    _posBounds.clear();
    try {
      db.execute('vacuum');
      db.execute('pragma wal_checkpoint(truncate)');
    } catch (e) {
      ErrorLog.note('DB VACUUM', e);
    }
  }

  /// Runs [body] in one transaction. `begin` is inside the try, so a busy
  /// database (an antivirus or indexer holds the file) fails cleanly; a
  /// rollback runs only for an open transaction and cannot hide the error.
  void _transaction(void Function() body) {
    var open = false;
    try {
      db.execute('begin');
      open = true;
      body();
      db.execute('commit');
      open = false;
    } catch (_) {
      if (open) {
        try {
          db.execute('rollback');
        } catch (e) {
          ErrorLog.note('DB ROLLBACK', e);
        }
      }
      rethrow;
    }
  }

  /// [_transaction] with the two row statements; they are closed whatever
  /// happens (a failed second prepare no longer leaks the first).
  void _writeRows(
    void Function(native.AppStatement upsert, native.AppStatement delete) body,
  ) {
    final u = _upsertStmt ??= db.prepare(
      'insert or replace into records (coll, rid, pos, data) values (?, ?, ?, ?)',
    );
    final d = _deleteStmt ??= db.prepare(
      'delete from records where coll = ? and rid = ?',
    );
    _transaction(() => body(u, d));
  }

  String? _text(String key) {
    final rows = db.select('select v from texts where k = ?', [key]);
    return rows.isEmpty ? null : rows.first['v'] as String;
  }

  @override
  Future<String?> readText(String key) async {
    final have = _text(key);
    if (have != null) return have;
    // Left in SharedPreferences by an older version: move it here.
    final p = await SharedPreferences.getInstance();
    final old = p.getString(key);
    if (old == null) return null;
    // "or ignore": a write that came during the await is newer.
    db.execute('insert or ignore into texts (k, v) values (?, ?)', [key, old]);
    await p.remove(key);
    return _text(key);
  }

  @override
  Future<void> writeText(String key, String? value) async {
    if (value == null) {
      db.execute('delete from texts where k = ?', [key]);
    } else {
      db.execute('insert or replace into texts (k, v) values (?, ?)', [
        key,
        value,
      ]);
    }
    // An old copy must not come back at the next read.
    if (_cleanedTextPrefs.add(key)) {
      final p = await SharedPreferences.getInstance();
      if (p.containsKey(key)) await p.remove(key);
    }
  }

  @override
  Future<void> removeTexts(bool Function(String key) test) async {
    final keys = [
      for (final r in db.select('select k from texts')) r['k'] as String,
    ].where(test).toList();
    if (keys.isNotEmpty) {
      _transaction(() {
        for (final k in keys) {
          db.execute('delete from texts where k = ?', [k]);
        }
      });
    }
    final p = await SharedPreferences.getInstance();
    for (final k in p.getKeys().where(test).toList()) {
      await p.remove(k);
    }
  }

  @override
  void close() {
    _upsertStmt?.dispose();
    _upsertStmt = null;
    _deleteStmt?.dispose();
    _deleteStmt = null;
    db.close();
  }
}

/// Web IndexedDB backend with serialized writes, compact `_RowSig` mirror,
/// atomic `localStorage -> IndexedDB` migration, and multi-tab sync.
class _IdbBackend extends _RowBackend {
  _IdbBackend(this.driver) {
    _extSub = driver.externalChanges.listen((ev) {
      if (ev.cleared) {
        _mirror.clear();
      } else {
        for (final c in ev.collections) {
          _mirror.remove(c);
        }
      }
      RecordStore.externalChanges.value++;
    });
  }

  final IdbDriver driver;
  final Map<String, Map<String, (int, _RowSig)>> _mirror = {};
  final Map<String, Future<Map<String, (int, _RowSig)>>> _loading = {};
  StreamSubscription<ExternalStoreChange>? _extSub;
  Future<void> _queue = Future<void>.value();
  Future<void>? _migrating;

  Future<T> _serial<T>(Future<T> Function() op) {
    final run = _queue.then((_) => op());
    _queue = run.then((_) {}, onError: (_) {});
    return run;
  }

  /// A failed start is not kept: the next read tries again.
  Future<void> ensureMigrated() =>
      _migrating ??= _runInitialMigration().onError((Object e, StackTrace st) {
        _migrating = null;
        Error.throwWithStackTrace(e, st);
      });

  Future<void> _runInitialMigration() async {
    await driver.open();
    if (await driver.readMeta('migrated_from_prefs') == '1') return;
    await driver.migrateFromPrefsOnce(() async {
      if (await driver.readMeta('migrated_from_prefs') == '1') return;
      final p = await SharedPreferences.getInstance();
      final movedKeys = <String>[];

      for (final c in RecordStore.collections) {
        final raw = p.getString(c);
        if (raw != null) {
          final items = await RecordStore._decodeListForRestore(
            p,
            c,
            raw,
            readText: driver.readText,
            writeText: driver.writeText,
          );
          if (items != null) {
            await _replaceUnlocked(c, items, broadcast: false);
          }
          movedKeys.add(c);
        }
        await driver.writeMeta('moved:$c', DateTime.now().toIso8601String());
      }

      final textKeys = <String>{
        ...(p.getStringList(_PrefsBackend._textIndexKey) ?? const <String>[]),
        for (final k in p.getKeys())
          if (!RecordStore.collections.contains(k) &&
              k != _PrefsBackend._textIndexKey &&
              RecordStore.isMigratedTextKey(k))
            k,
      };
      for (final k in textKeys) {
        final v = p.get(k);
        if (v is String) {
          await driver.writeText(k, v);
          movedKeys.add(k);
        }
      }
      if (p.containsKey(_PrefsBackend._textIndexKey)) {
        movedKeys.add(_PrefsBackend._textIndexKey);
      }

      await driver.writeMeta('migrated_from_prefs', '1');
      for (final k in movedKeys) {
        await p.remove(k);
      }
    });
  }

  Future<Map<String, (int, _RowSig)>> _rows(String collection) {
    final have = _mirror[collection];
    if (have != null) return Future.value(have);
    return _loading[collection] ??= _load(collection).whenComplete(() {
      _loading.remove(collection);
    });
  }

  Future<Map<String, (int, _RowSig)>> _load(String collection) async {
    await ensureMigrated();
    final rows = await driver.readRows(collection);
    final map = <String, (int, _RowSig)>{};
    for (final r in rows) {
      map[r.rid] = (r.pos, _RowSig.of(r.data));
    }
    return _mirror[collection] = map;
  }

  Future<void> _replaceUnlocked(
    String collection,
    List<Map<String, dynamic>> items, {
    bool broadcast = true,
  }) async {
    final rawRows = await driver.readRows(collection);
    final old = <String, (int, _RowSig)>{
      for (final r in rawRows) r.rid: (r.pos, _RowSig.of(r.data)),
    };
    final keyed = _SqliteBackend._keyed(items);
    final places = _SqliteBackend._places([for (final k in keyed) k.$1], old);
    final next = <String, (int, _RowSig)>{};
    final upserts = <IdbRow>[];
    for (var i = 0; i < keyed.length; i++) {
      final id = keyed[i].$1;
      final json = keyed[i].$2;
      final sig = _RowSig.of(json);
      final entry = (places[i], sig);
      next[id] = entry;
      if (old[id] != entry) {
        upserts.add(IdbRow(id, places[i], json));
      }
    }
    final deletes = <String>[
      for (final k in old.keys)
        if (!next.containsKey(k)) k,
    ];
    await driver.writeRowBatch(collection, upserts, deletes);
    _mirror[collection] = next;
    if (broadcast) {
      driver.broadcastChange(collections: {collection});
    }
    unawaited(driver.requestPersistOnce());
  }

  @override
  Future<List<String>?> readRowStrings(String collection) async {
    await ensureMigrated();
    final rawRows = await driver.readRows(collection);
    if (rawRows.isEmpty) {
      _mirror[collection] = {};
      return null;
    }
    rawRows.sort((a, b) => a.pos.compareTo(b.pos));
    _mirror[collection] = {
      for (final r in rawRows) r.rid: (r.pos, _RowSig.of(r.data)),
    };
    return [for (final r in rawRows) r.data];
  }

  @override
  Future<String?> readJson(String collection) async {
    final list = await readRowStrings(collection);
    if (list == null || list.isEmpty) return null;
    return '[${list.join(',')}]';
  }

  @override
  Future<void> writeList(
    String collection,
    List<Map<String, dynamic>> items,
  ) =>
      _serial(() async {
        await ensureMigrated();
        await _replaceUnlocked(collection, items);
      });

  @override
  Future<void> writeRows(
    String collection,
    List<Map<String, dynamic>> upserts,
    List<String> deleteIds, {
    bool prepend = false,
  }) =>
      _serial(() async {
        await ensureMigrated();
        final rows = await _rows(collection);
        var nextPos = -1;
        var firstPos = 0;
        for (final r in rows.values) {
          if (r.$1 > nextPos) nextPos = r.$1;
          if (r.$1 < firstPos) firstPos = r.$1;
        }
        nextPos++;
        final changes = <String, (int, _RowSig)>{};
        final toWrite = <IdbRow>[];
        for (final m in prepend ? upserts.reversed : upserts) {
          final rawId = m['id'];
          if (rawId == null || '$rawId'.isEmpty) {
            throw ArgumentError.value(
              rawId,
              'id',
              'RecordStore.writeRows requires a non-empty id',
            );
          }
          final id = '$rawId';
          final pos = rows[id]?.$1 ??
              changes[id]?.$1 ??
              (prepend ? --firstPos : nextPos++);
          final json = jsonEncode(m);
          final entry = (pos, _RowSig.of(json));
          changes[id] = entry;
          if (rows[id] != entry) {
            toWrite.add(IdbRow(id, pos, json));
          }
        }
        final toDelete = <String>[
          for (final id in deleteIds)
            if (rows.containsKey(id)) id,
        ];
        await driver.writeRowBatch(collection, toWrite, toDelete);
        rows.addAll(changes);
        for (final id in deleteIds) {
          rows.remove(id);
        }
        driver.broadcastChange(collections: {collection});
        unawaited(driver.requestPersistOnce());
      });

  @override
  Future<void> absorbFromPrefs() => _serial(() async {
        await ensureMigrated();
        final p = await SharedPreferences.getInstance();
        final changed = <String>{};
        for (final c in RecordStore.collections) {
          final raw = p.getString(c);
          if (raw == null) continue;
          final items = await RecordStore._decodeListForRestore(
            p,
            c,
            raw,
            readText: driver.readText,
            writeText: driver.writeText,
          );
          if (items != null) {
            await _replaceUnlocked(c, items, broadcast: false);
            changed.add(c);
          }
          await p.remove(c);
        }
        if (changed.isNotEmpty) {
          driver.broadcastChange(collections: changed);
        }
      });

  @override
  Future<void> clearAll() => _serial(() async {
        await driver.open();
        final now = DateTime.now().toIso8601String();
        final meta = <String, String>{
          'migrated_from_prefs': '1',
          for (final c in RecordStore.collections) 'moved:$c': now,
        };
        await driver.clearAllData(metaToKeep: meta);
        _mirror.clear();
        driver.broadcastChange(cleared: true);
      });

  @override
  Future<String?> readText(String key) async {
    await ensureMigrated();
    final have = await driver.readText(key);
    if (have != null) return have;
    final p = await SharedPreferences.getInstance();
    if (p.getString(key) == null) return null;
    // In the write queue: a newer write must not be replaced by the old text.
    return _serial(() async {
      final newer = await driver.readText(key);
      final old = p.getString(key);
      if (newer != null || old == null) return newer;
      await driver.writeText(key, old);
      await p.remove(key);
      return old;
    });
  }

  @override
  Future<void> writeText(String key, String? value) => _serial(() async {
        await ensureMigrated();
        await driver.writeText(key, value);
        final p = await SharedPreferences.getInstance();
        if (p.containsKey(key)) await p.remove(key);
        driver.broadcastChange(texts: true);
        unawaited(driver.requestPersistOnce());
      });

  @override
  Future<void> removeTexts(bool Function(String key) test) => _serial(() async {
        await ensureMigrated();
        final keys = (await driver.listTextKeys()).where(test).toList();
        await driver.removeTexts(keys);
        final p = await SharedPreferences.getInstance();
        for (final k in p.getKeys().where(test).toList()) {
          await p.remove(k);
        }
        if (keys.isNotEmpty) driver.broadcastChange(texts: true);
      });

  @override
  void close() {
    _extSub?.cancel();
    _extSub = null;
    driver.close();
  }
}
