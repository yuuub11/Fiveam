import 'dart:async';
import 'dart:convert';

import 'package:daily_tracker_app/data/db/idb_driver.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/app_data_service.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemoryIdbDriver implements IdbDriver {
  final Map<String, Map<String, IdbRow>> records = {};
  final Map<String, String> texts = {};
  final Map<String, String> meta = {};
  final StreamController<ExternalStoreChange> _controller =
      StreamController<ExternalStoreChange>.broadcast();
  final List<ExternalStoreChange> broadcasts = [];
  bool persistRequested = false;
  Completer<void>? readGate;
  int batchWrites = 0;

  @override
  Stream<ExternalStoreChange> get externalChanges => _controller.stream;

  void simulateExternalWrite(
    String coll,
    List<IdbRow> upserts, {
    List<String> deletes = const [],
  }) {
    final map = records.putIfAbsent(coll, () => {});
    for (final r in upserts) {
      map[r.rid] = r;
    }
    for (final d in deletes) {
      map.remove(d);
    }
    _controller.add(ExternalStoreChange(collections: {coll}));
  }

  @override
  Future<void> open() async {}

  @override
  Future<List<IdbRow>> readRows(String coll) async {
    final rows = List<IdbRow>.of(records[coll]?.values ?? const []);
    await readGate?.future;
    return rows;
  }

  @override
  Future<void> writeBatches(Map<String, IdbBatch> batches) async {
    batchWrites++;
    for (final MapEntry(key: coll, value: batch) in batches.entries) {
      final map = records.putIfAbsent(coll, () => {});
      for (final r in batch.upserts) {
        map[r.rid] = r;
      }
      batch.deleteIds.forEach(map.remove);
    }
  }

  @override
  Future<String?> readText(String key) async => texts[key];

  @override
  Future<void> writeText(String key, String? value) async {
    if (value == null) {
      texts.remove(key);
    } else {
      texts[key] = value;
    }
  }

  @override
  Future<List<String>> listTextKeys() async => texts.keys.toList();

  @override
  Future<void> removeTexts(List<String> keys) async {
    for (final k in keys) {
      texts.remove(k);
    }
  }

  @override
  Future<String?> readMeta(String key) async => meta[key];

  @override
  Future<void> writeMeta(String key, String value) async {
    meta[key] = value;
  }

  @override
  Future<void> migrateFromPrefsOnce(Future<void> Function() runMigration) =>
      runMigration();

  @override
  Future<void> clearAllData({Map<String, String> metaToKeep = const {}}) async {
    records.clear();
    texts.clear();
    meta
      ..clear()
      ..addAll(metaToKeep);
  }

  @override
  void broadcastChange({
    Set<String> collections = const <String>{},
    bool texts = false,
    bool cleared = false,
  }) {
    broadcasts.add(
      ExternalStoreChange(
        collections: collections,
        texts: texts,
        cleared: cleared,
      ),
    );
  }

  @override
  Future<void> requestPersistOnce() async {
    persistRequested = true;
  }

  @override
  void close() {
    if (!_controller.isClosed) _controller.close();
  }
}

void main() {
  late _MemoryIdbDriver driver;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    driver = _MemoryIdbDriver();
    RecordStore.useIdbForTest(driver);
  });

  tearDown(() {
    RecordStore.useIdbForTest(null);
  });

  test('eager migration moves collections and text keys from prefs to IDB',
      () async {
    SharedPreferences.setMockInitialValues({
      RecordStore.tasks: jsonEncode([
        {'id': 't1', 'title': 'Legacy task'},
      ]),
      'sync_pull_cursor_v1': '2026-12-11T00:00:00Z',
      'record_store_text_keys_v1': ['sync_pull_cursor_v1'],
    });

    final rows = await RecordStore.readRowStrings(RecordStore.tasks);
    expect(rows, isNotNull);
    expect(rows!.length, 1);
    expect(jsonDecode(rows.first)['id'], 't1');
    expect(await RecordStore.readText('sync_pull_cursor_v1'),
        '2026-12-11T00:00:00Z');

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(RecordStore.tasks), isNull);
    expect(prefs.getString('sync_pull_cursor_v1'), isNull);
    expect(driver.meta['migrated_from_prefs'], '1');
  });

  test('IDB supports writeRows, prepend, clearAll, and lazy persist()',
      () async {
    await RecordStore.writeRows(
      RecordStore.tasks,
      upserts: [
        {'id': 'a', 'title': 'First'},
      ],
      all: () => const [],
    );
    await RecordStore.writeRows(
      RecordStore.tasks,
      upserts: [
        {'id': 'b', 'title': 'Prepended'},
      ],
      all: () => const [],
      prepend: true,
    );
    expect(driver.persistRequested, isTrue);
    expect(driver.broadcasts.length, 2);

    final rows = await RecordStore.readRowStrings(RecordStore.tasks);
    expect(rows!.map((e) => jsonDecode(e)['id']).toList(), ['b', 'a']);

    await RecordStore.clearAll();
    expect(await RecordStore.readRowStrings(RecordStore.tasks), isNull);
    expect(driver.broadcasts.last.cleared, isTrue);
  });

  test('a read during a save does not bring the old state back', () async {
    await RecordStore.writeList(RecordStore.tasks, [
      {'id': 'a', 'title': 'old'},
    ]);
    driver.readGate = Completer<void>();
    final read = RecordStore.readRowStrings(RecordStore.tasks);
    await pumpEventQueue();
    final write = RecordStore.writeRows(RecordStore.tasks,
        upserts: [{'id': 'a', 'title': 'new'}], all: () => [{'id': 'a', 'title': 'new'}]);
    await pumpEventQueue();
    driver.readGate!.complete();
    driver.readGate = null;
    await Future.wait([read, write]);
    await RecordStore.writeRows(RecordStore.tasks,
        upserts: [{'id': 'a', 'title': 'old'}], all: () => [{'id': 'a', 'title': 'old'}]);
    expect(await RecordStore.readJson(RecordStore.tasks), contains('old'));
  });

  test('multi-tab broadcast invalidates mirror and bumps externalChanges',
      () async {
    await RecordStore.writeList(RecordStore.tasks, [
      {'id': 't1', 'title': 'Initial'},
    ]);

    final before = RecordStore.externalChanges.value;
    driver.simulateExternalWrite(
      RecordStore.tasks,
      [const IdbRow('t2', 1, '{"id":"t2","title":"From Tab B"}')],
    );
    await pumpEventQueue();

    expect(RecordStore.externalChanges.value, greaterThan(before));
    final rows = await RecordStore.readRowStrings(RecordStore.tasks);
    expect(rows!.map((e) => jsonDecode(e)['id']).toList(), ['t1', 't2']);
  });

  test('a restore writes all lists in one transaction', () async {
    await RecordStore.writeList(RecordStore.tasks, const []);
    final before = driver.batchWrites;
    await RecordStore.restoreCollections({
      RecordStore.tasks: '[{"id":"t"}]',
      RecordStore.habits: '[{"id":"h"}]',
    });
    expect(driver.batchWrites, before + 1);
    expect(driver.records[RecordStore.habits]!.keys, ['h']);
  });

  test('one unreadable habit row does not hide the other habits', () async {
    final habits = HabitsStorageService();
    await RecordStore.writeList(RecordStore.habits, [
      for (final id in ['a', 'b'])
        StoredHabit(
          id: id,
          title: id,
          category: '',
          colorHex: '#4f6bff',
          iconCodePoint: 1,
          repeatType: 'Daily',
          frequency: 7,
          createdAt: DateTime(2026, 12, 1),
        ).toMap(),
    ]);
    driver.simulateExternalWrite(
        RecordStore.habits, const [IdbRow('c', 9, '{"id":"c",')]);
    await pumpEventQueue();
    await habits.reloadFromStorage();
    expect(habits.allHabits.map((h) => h.id), ['a', 'b']);
    expect(driver.texts['${RecordStore.habits}_backup'], contains('"c"'));
  });

  test('3.0 backup restore writes collections directly to IDB without prefs',
      () async {
    final bigTasks = [
      for (var i = 0; i < 100; i++)
        {
          'id': 'big_$i',
          'title': 'Task $i',
          'logical_date': '2026-12-11',
          'updated_at': '2026-12-11T10:00:00.000Z',
        },
    ];
    final backup = jsonEncode({
      'version': 3,
      'prefs': {
        RecordStore.tasks: {
          't': 's',
          'v': jsonEncode(bigTasks),
        },
      },
    });

    final ok = await AppDataService().restoreFullBackupJson(backup);
    expect(ok, isTrue);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(RecordStore.tasks), isNull);
    final rows = await RecordStore.readRowStrings(RecordStore.tasks);
    expect(rows!.length, 100);
  });
}
