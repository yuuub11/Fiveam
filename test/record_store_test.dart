import 'dart:convert';
import 'dart:math' as math;

import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => RecordStore.useInMemorySqliteForTest(false));

  group('SQLite store', () {
    setUp(() => RecordStore.useInMemorySqliteForTest(true));

    test('moves the old SharedPreferences list in once', () async {
      SharedPreferences.setMockInitialValues({
        RecordStore.tasks: jsonEncode([
          {'id': 'a', 'title': 'A'},
          {'id': 'b', 'title': 'B'},
        ]),
      });
      expect(await RecordStore.usesSqlite, isTrue);
      final json = await RecordStore.readJson(RecordStore.tasks);
      expect((jsonDecode(json!) as List).map((e) => e['id']), ['a', 'b']);
      // The old copy is gone; a second read does not move anything again.
      final p = await SharedPreferences.getInstance();
      expect(p.getString(RecordStore.tasks), isNull);
      await p.setString(RecordStore.tasks, jsonEncode([{'id': 'x'}]));
      final again = await RecordStore.readJson(RecordStore.tasks);
      expect((jsonDecode(again!) as List).length, 2);
    });

    test('keeps order, updates, deletes and repeated ids', () async {
      SharedPreferences.setMockInitialValues({});
      await RecordStore.writeList(RecordStore.habits, [
        {'id': 'h1', 'v': 1},
        {'id': 'h2', 'v': 2},
        {'id': 'h2', 'v': 3}, // a repeated id is kept, not merged away
      ]);
      await RecordStore.writeList(RecordStore.habits, [
        {'id': 'h2', 'v': 20},
        {'id': 'h2', 'v': 3},
        {'id': 'h3', 'v': 4},
      ]);
      final list = jsonDecode((await RecordStore.readJson(RecordStore.habits))!)
          as List;
      expect(list.map((e) => e['v']), [20, 3, 4]);
    });

    test('random inserts, moves, removals keep the stored order', () async {
      SharedPreferences.setMockInitialValues({});
      final rnd = math.Random(7);
      var model = [
        for (var i = 0; i < 40; i++) {'id': 'a$i', 'v': 0},
      ];
      var nextId = 40;
      await RecordStore.writeList(RecordStore.tasks, model);
      for (var step = 0; step < 400; step++) {
        final m = [...model];
        switch (rnd.nextInt(4)) {
          case 0:
            m.insert(rnd.nextInt(m.length + 1), {
              'id': 'a${nextId++}',
              'v': step,
            });
          case 1:
            if (m.isNotEmpty) m.removeAt(rnd.nextInt(m.length));
          case 2:
            if (m.isNotEmpty) {
              final moved = m.removeAt(rnd.nextInt(m.length));
              m.insert(rnd.nextInt(m.length + 1), moved);
            }
          default:
            if (m.isNotEmpty) {
              final i = rnd.nextInt(m.length);
              m[i] = {...m[i], 'v': step};
            }
        }
        await RecordStore.writeList(RecordStore.tasks, m);
        model = m;
        final stored = jsonDecode(
          await RecordStore.readJson(RecordStore.tasks) ?? '[]',
        );
        expect(stored, model, reason: 'step $step');
      }
    });

    test('export, restore through prefs, and clear', () async {
      SharedPreferences.setMockInitialValues({});
      await RecordStore.writeList(RecordStore.slots, [
        {'id': 's1'}
      ]);
      final exported = await RecordStore.exportAll();
      expect(exported.keys, [RecordStore.slots]);

      // A restore writes the file's collections into prefs.
      final p = await SharedPreferences.getInstance();
      await p.setString(RecordStore.slots, jsonEncode([{'id': 's9'}]));
      await RecordStore.absorbFromPrefs();
      expect(p.getString(RecordStore.slots), isNull);
      expect(await RecordStore.readJson(RecordStore.slots), contains('s9'));

      await RecordStore.clearAll();
      expect(await RecordStore.readJson(RecordStore.slots), isNull);
    });
  });

  test('without SQLite (tests, web) the old store is used as before',
      () async {
    SharedPreferences.setMockInitialValues({});
    expect(await RecordStore.usesSqlite, isFalse);
    await RecordStore.writeList(RecordStore.tasks, [
      {'id': 'a'}
    ]);
    final p = await SharedPreferences.getInstance();
    expect(p.getString(RecordStore.tasks), '[{"id":"a"}]');
  });
}
