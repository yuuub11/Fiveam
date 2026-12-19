import 'dart:convert';

import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

ScheduleSlotItem _slot(String id, String day,
        {String start = '09:00', String title = 'Gym'}) =>
    ScheduleSlotItem(
      id: id,
      logicalDate: day,
      startTime: start,
      endTime: '10:00',
      title: title,
      category: '',
      iconCodePoint: 0xe58b,
      colorHex: '#4f6bff',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => RecordStore.useInMemorySqliteForTest(false));

  group('Weekly series in one save', () {
    test('adds every item, notifies once, saves them all', () async {
      SharedPreferences.setMockInitialValues({});
      RecordStore.useInMemorySqliteForTest(true);
      final store = TasksStorageService();
      await store.reloadFromStorage();
      var notified = 0;
      void count() => notified++;
      store.addListener(count);
      addTearDown(() => store.removeListener(count));

      await store.addScheduleSlots([
        _slot('s1', '2026-12-07', start: '18:00'),
        _slot('s2', '2026-12-14', start: '8:00'),
        _slot('s3', '2026-12-21'),
      ]);

      expect(notified, 1);
      final ids = store.allSlots.map((s) => s.id).toSet();
      expect(ids.containsAll(['s1', 's2', 's3']), isTrue);
      // Times are normalized as for one item.
      expect(store.allSlots.firstWhere((s) => s.id == 's2').startTime,
          '08:00');
      // Sorted by start time.
      final starts = [for (final s in store.allSlots) s.startTime];
      expect(starts, [...starts]..sort());
      // On disk too.
      final saved = jsonDecode(
          (await RecordStore.readJson(RecordStore.slots))!) as List;
      expect(saved.map((e) => e['id']).toSet().containsAll(['s1', 's2', 's3']),
          isTrue);
    });

    test('the same id twice in one series keeps one copy', () async {
      SharedPreferences.setMockInitialValues({});
      RecordStore.useInMemorySqliteForTest(true);
      final store = TasksStorageService();
      await store.reloadFromStorage();
      await store.addScheduleSlots([
        _slot('dup', '2026-12-07', title: 'A'),
        _slot('dup', '2026-12-07', title: 'B'),
      ]);
      final dups = store.allSlots.where((s) => s.id == 'dup').toList();
      expect(dups.length, 1);
      expect(dups.single.title, 'B');
    });

    test('an empty series changes nothing', () async {
      SharedPreferences.setMockInitialValues({});
      RecordStore.useInMemorySqliteForTest(true);
      final store = TasksStorageService();
      await store.reloadFromStorage();
      var notified = 0;
      void count() => notified++;
      store.addListener(count);
      addTearDown(() => store.removeListener(count));
      await store.addScheduleSlots(const []);
      expect(notified, 0);
    });
  });

  group('Texts in RecordStore (SQLite)', () {
    setUp(() => RecordStore.useInMemorySqliteForTest(true));

    test('moves an old SharedPreferences value in on the first read',
        () async {
      SharedPreferences.setMockInitialValues({'kpi_schedule_cache_v3_1': 'X'});
      expect(await RecordStore.readText('kpi_schedule_cache_v3_1'), 'X');
      final p = await SharedPreferences.getInstance();
      expect(p.containsKey('kpi_schedule_cache_v3_1'), isFalse);
      expect(await RecordStore.readText('kpi_schedule_cache_v3_1'), 'X');
    });

    test('write, overwrite and remove; an old prefs copy never returns',
        () async {
      SharedPreferences.setMockInitialValues({'k': 'old'});
      await RecordStore.writeText('k', 'new');
      final p = await SharedPreferences.getInstance();
      expect(p.containsKey('k'), isFalse);
      expect(await RecordStore.readText('k'), 'new');
      await RecordStore.writeText('k', null);
      expect(await RecordStore.readText('k'), isNull);
      expect(await RecordStore.readText('missing'), isNull);
    });

    test('removeTexts takes matching keys from both stores', () async {
      SharedPreferences.setMockInitialValues({'cache_b': 'B', 'other': 'O'});
      await RecordStore.writeText('cache_a', 'A');
      await RecordStore.writeText('keep', 'K');
      await RecordStore.removeTexts((k) => k.startsWith('cache_'));
      expect(await RecordStore.readText('cache_a'), isNull);
      expect(await RecordStore.readText('cache_b'), isNull);
      expect(await RecordStore.readText('keep'), 'K');
      final p = await SharedPreferences.getInstance();
      expect(p.getString('other'), 'O');
    });

    test('clearAll removes the texts too', () async {
      SharedPreferences.setMockInitialValues({});
      await RecordStore.writeText('sync_hashes_v1', '{"a":1}');
      await RecordStore.clearAll();
      expect(await RecordStore.readText('sync_hashes_v1'), isNull);
    });
  });

  group('Texts in RecordStore (SharedPreferences fallback)', () {
    test('read, write and remove in prefs', () async {
      SharedPreferences.setMockInitialValues({'cache_x': 'X'});
      expect(await RecordStore.usesSqlite, isFalse);
      expect(await RecordStore.readText('cache_x'), 'X');
      await RecordStore.writeText('cache_y', 'Y');
      final p = await SharedPreferences.getInstance();
      expect(p.getString('cache_y'), 'Y');
      await RecordStore.removeTexts((k) => k.startsWith('cache_'));
      expect(p.containsKey('cache_x'), isFalse);
      expect(p.containsKey('cache_y'), isFalse);
    });
  });
}
