import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math';

import 'package:web/web.dart' as web;

import '../../core/utils/error_log.dart';
import 'idb_driver.dart';
import 'record_store.dart';

Future<IdbDriver?> openBrowserIdbDriver() async {
  final driver = BrowserIdbDriver();
  await driver.open();
  return driver;
}

/// Web IndexedDB driver (`fiveam_db`, v1) using `package:web` + `dart:js_interop`.
class BrowserIdbDriver implements IdbDriver {
  static const String _dbName = 'fiveam_db';
  static const int _dbVersion = 1;
  static const String _recordsStore = 'records';
  static const String _metaStore = 'meta';
  static const String _textsStore = 'texts';
  static const String _collIndex = 'by_coll';
  static const String _channelName = 'fiveam_store_v1';

  final String _tabId =
      '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}_${Random().nextInt(0x7fffffff).toRadixString(36)}';

  web.IDBDatabase? _db;
  Future<web.IDBDatabase>? _opening;
  web.BroadcastChannel? _channel;
  final StreamController<ExternalStoreChange> _externalController =
      StreamController<ExternalStoreChange>.broadcast();
  bool _persistAttempted = false;

  @override
  Stream<ExternalStoreChange> get externalChanges => _externalController.stream;

  @override
  Future<void> open() async {
    await _ensureDb();
    _ensureChannel();
  }

  void _ensureChannel() {
    if (_channel != null) return;
    try {
      final ch = web.BroadcastChannel(_channelName);
      ch.onmessage = ((web.MessageEvent event) {
        final raw = event.data;
        if (raw == null || !raw.isA<JSObject>()) return;
        final obj = raw as JSObject;
        final sender = (obj['sender'] as JSString?)?.toDart;
        if (sender == null || sender == _tabId) return;
        final cleared = (obj['cleared'] as JSBoolean?)?.toDart ?? false;
        final texts = (obj['texts'] as JSBoolean?)?.toDart ?? false;
        final colls = <String>{};
        final rawColls = obj['collections'];
        if (rawColls != null && rawColls.isA<JSArray>()) {
          final arr = (rawColls as JSArray).toDart;
          for (final item in arr) {
            if (item != null && item.isA<JSString>()) {
              colls.add((item as JSString).toDart);
            }
          }
        }
        if (!_externalController.isClosed) {
          _externalController.add(
            ExternalStoreChange(
              collections: colls,
              texts: texts,
              cleared: cleared,
            ),
          );
        }
      }).toJS;
      _channel = ch;
    } catch (e) {
      ErrorLog.note('TAB CHANNEL', e);
    }
  }

  Future<web.IDBDatabase> _ensureDb() {
    final existing = _db;
    if (existing != null) return Future.value(existing);
    return _opening ??= _openDb().then((db) {
      _db = db;
      return db;
    }).whenComplete(() => _opening = null);
  }

  Future<web.IDBDatabase> _openDb() {
    final factory = web.window.indexedDB;
    final req = factory.open(_dbName, _dbVersion);
    final c = Completer<web.IDBDatabase>();

    req.onupgradeneeded = ((web.IDBVersionChangeEvent event) {
      final db = req.result as web.IDBDatabase;
      if (!db.objectStoreNames.contains(_recordsStore)) {
        final store = db.createObjectStore(
          _recordsStore,
          web.IDBObjectStoreParameters(
            keyPath: <JSString>['coll'.toJS, 'rid'.toJS].toJS,
          ),
        );
        store.createIndex(_collIndex, 'coll'.toJS);
      }
      if (!db.objectStoreNames.contains(_metaStore)) {
        db.createObjectStore(
          _metaStore,
          web.IDBObjectStoreParameters(keyPath: 'k'.toJS),
        );
      }
      if (!db.objectStoreNames.contains(_textsStore)) {
        db.createObjectStore(
          _textsStore,
          web.IDBObjectStoreParameters(keyPath: 'k'.toJS),
        );
      }
    }).toJS;

    req.onsuccess = ((web.Event _) {
      final db = req.result as web.IDBDatabase;
      db.onversionchange = ((web.IDBVersionChangeEvent _) {
        db.close();
        if (identical(_db, db)) _db = null;
      }).toJS;
      // The browser closed it (site data cleared): the next call opens it
      // again.
      db.onclose = ((web.Event _) {
        if (identical(_db, db)) _db = null;
      }).toJS;
      if (!c.isCompleted) c.complete(db);
    }).toJS;

    req.onerror = ((web.Event _) {
      if (!c.isCompleted) {
        c.completeError(
          IdbException(req.error?.name ?? 'IndexedDB open failed'),
        );
      }
    }).toJS;

    req.onblocked = ((web.Event _) {
      if (!c.isCompleted) {
        c.completeError(const IdbException('blocked'));
      }
    }).toJS;

    return c.future;
  }

  Future<T> _reqFuture<T extends JSAny?>(web.IDBRequest req) {
    final c = Completer<T>();
    req.onsuccess = ((web.Event _) {
      if (!c.isCompleted) c.complete(req.result as T);
    }).toJS;
    req.onerror = ((web.Event _) {
      if (!c.isCompleted) {
        c.completeError(IdbException(req.error?.name ?? 'IDB request error'));
      }
    }).toJS;
    return c.future;
  }

  Future<void> _txComplete(web.IDBTransaction tx) {
    final c = Completer<void>();
    tx.oncomplete = ((web.Event _) {
      if (!c.isCompleted) c.complete();
    }).toJS;
    tx.onerror = ((web.Event _) {
      if (!c.isCompleted) {
        c.completeError(IdbException(tx.error?.name ?? 'IDB tx error'));
      }
    }).toJS;
    tx.onabort = ((web.Event _) {
      if (!c.isCompleted) {
        c.completeError(IdbException(tx.error?.name ?? 'IDB tx aborted'));
      }
    }).toJS;
    return c.future;
  }

  @override
  Future<List<IdbRow>> readRows(String coll) async {
    final db = await _ensureDb();
    final tx = db.transaction(_recordsStore.toJS, 'readonly');
    final store = tx.objectStore(_recordsStore);
    final index = store.index(_collIndex);
    final req = index.getAll(coll.toJS);
    final result = await _reqFuture<JSArray?>(req);
    final rows = <IdbRow>[];
    if (result != null) {
      for (final item in result.toDart) {
        if (item == null) continue;
        final obj = item as JSObject;
        final rid = (obj['rid'] as JSString?)?.toDart;
        final pos = (obj['pos'] as JSNumber?)?.toDartInt;
        final data = (obj['data'] as JSString?)?.toDart;
        if (rid != null && pos != null && data != null) {
          rows.add(IdbRow(rid, pos, data));
        }
      }
    }
    return rows;
  }

  @override
  Future<void> writeRowBatch(
    String coll,
    List<IdbRow> upserts,
    List<String> deleteIds,
  ) async {
    if (upserts.isEmpty && deleteIds.isEmpty) return;
    final db = await _ensureDb();
    final tx = db.transaction(_recordsStore.toJS, 'readwrite');
    final store = tx.objectStore(_recordsStore);
    // Enqueue all puts and deletes synchronously in one tick for Safari safety.
    for (final row in upserts) {
      final obj = JSObject();
      obj['coll'] = coll.toJS;
      obj['rid'] = row.rid.toJS;
      obj['pos'] = row.pos.toJS;
      obj['data'] = row.data.toJS;
      store.put(obj);
    }
    for (final id in deleteIds) {
      store.delete(<JSString>[coll.toJS, id.toJS].toJS);
    }
    await _txComplete(tx);
  }

  @override
  Future<String?> readText(String key) async {
    final db = await _ensureDb();
    final tx = db.transaction(_textsStore.toJS, 'readonly');
    final store = tx.objectStore(_textsStore);
    final result = await _reqFuture<JSObject?>(store.get(key.toJS));
    if (result == null) return null;
    return (result['v'] as JSString?)?.toDart;
  }

  @override
  Future<void> writeText(String key, String? value) async {
    final db = await _ensureDb();
    final tx = db.transaction(_textsStore.toJS, 'readwrite');
    final store = tx.objectStore(_textsStore);
    if (value == null) {
      store.delete(key.toJS);
    } else {
      final obj = JSObject();
      obj['k'] = key.toJS;
      obj['v'] = value.toJS;
      store.put(obj);
    }
    await _txComplete(tx);
  }

  @override
  Future<List<String>> listTextKeys() async {
    final db = await _ensureDb();
    final tx = db.transaction(_textsStore.toJS, 'readonly');
    final store = tx.objectStore(_textsStore);
    final result = await _reqFuture<JSArray?>(store.getAllKeys());
    final out = <String>[];
    if (result != null) {
      for (final item in result.toDart) {
        if (item != null && item.isA<JSString>()) {
          out.add((item as JSString).toDart);
        }
      }
    }
    return out;
  }

  @override
  Future<void> removeTexts(List<String> keys) async {
    if (keys.isEmpty) return;
    final db = await _ensureDb();
    final tx = db.transaction(_textsStore.toJS, 'readwrite');
    final store = tx.objectStore(_textsStore);
    for (final k in keys) {
      store.delete(k.toJS);
    }
    await _txComplete(tx);
  }

  @override
  Future<String?> readMeta(String key) async {
    final db = await _ensureDb();
    final tx = db.transaction(_metaStore.toJS, 'readonly');
    final store = tx.objectStore(_metaStore);
    final result = await _reqFuture<JSObject?>(store.get(key.toJS));
    if (result == null) return null;
    return (result['v'] as JSString?)?.toDart;
  }

  @override
  Future<void> writeMeta(String key, String value) async {
    final db = await _ensureDb();
    final tx = db.transaction(_metaStore.toJS, 'readwrite');
    final store = tx.objectStore(_metaStore);
    final obj = JSObject();
    obj['k'] = key.toJS;
    obj['v'] = value.toJS;
    store.put(obj);
    await _txComplete(tx);
  }

  @override
  Future<void> migrateFromPrefsOnce(Future<void> Function() runMigration) async {
    web.LockManager? locks;
    try {
      locks = web.window.navigator.locks;
    } catch (e) {
      ErrorLog.note('TAB LOCKS', e);
    }
    if (locks == null) {
      await runMigration();
      return;
    }
    await locks.request(
      'fiveam_idb_migrate',
      ((web.Lock _) {
        return runMigration().then<JSAny?>((_) => null).toJS;
      }).toJS,
    ).toDart;
  }

  @override
  Future<void> clearAllData({Map<String, String> metaToKeep = const {}}) async {
    final db = await _ensureDb();
    final tx = db.transaction(
      <JSString>[_recordsStore.toJS, _textsStore.toJS, _metaStore.toJS].toJS,
      'readwrite',
    );
    tx.objectStore(_recordsStore).clear();
    tx.objectStore(_textsStore).clear();
    final metaStore = tx.objectStore(_metaStore);
    metaStore.clear();
    for (final e in metaToKeep.entries) {
      final obj = JSObject();
      obj['k'] = e.key.toJS;
      obj['v'] = e.value.toJS;
      metaStore.put(obj);
    }
    await _txComplete(tx);
  }

  @override
  void broadcastChange({
    Set<String> collections = const <String>{},
    bool texts = false,
    bool cleared = false,
  }) {
    _ensureChannel();
    final ch = _channel;
    if (ch == null) return;
    try {
      final msg = JSObject();
      msg['sender'] = _tabId.toJS;
      msg['texts'] = texts.toJS;
      msg['cleared'] = cleared.toJS;
      msg['collections'] = <JSString>[for (final c in collections) c.toJS].toJS;
      ch.postMessage(msg);
    } catch (e) {
      ErrorLog.note('TAB MESSAGE', e);
    }
  }

  @override
  Future<void> requestPersistOnce() async {
    if (_persistAttempted) return;
    _persistAttempted = true;
    try {
      final granted = (await web.window.navigator.storage.persist().toDart).toDart;
      RecordStore.webStoragePersisted.value = granted;
    } catch (_) {
      RecordStore.webStoragePersisted.value = false;
    }
  }

  @override
  void close() {
    try {
      _channel?.close();
    } catch (e) {
      ErrorLog.note('TAB CHANNEL CLOSE', e);
    }
    _channel = null;
    try {
      _db?.close();
    } catch (e) {
      ErrorLog.note('DB CLOSE', e);
    }
    _db = null;
    if (!_externalController.isClosed) {
      _externalController.close();
    }
  }
}

/// A browser database error by its name (QuotaExceededError, AbortError).
class IdbException implements Exception {
  const IdbException(this.code);
  final String code;

  @override
  String toString() => 'IndexedDB: $code';
}
