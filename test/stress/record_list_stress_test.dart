@Tags(['stress'])
library;

import 'dart:convert';

import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'stress_limits.dart';

/// A whole-list save (RecordStore.writeList) of 5 000 records where one
/// record is removed from the middle, or one is added at the top. Only the
/// changed rows may be written; the rows after the change keep their place.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    RecordStore.useInMemorySqliteForTest(true);
  });
  tearDown(() => RecordStore.useInMemorySqliteForTest(false));

  List<Map<String, dynamic>> rows(int n) => [
        for (var i = 0; i < n; i++)
          {'id': 'r_$i', 'title': 'Record $i', 'done': i.isEven},
      ];

  Future<List<String>> storedIds(String key) async {
    final list = jsonDecode((await RecordStore.readJson(key))!) as List;
    return [for (final e in list) (e as Map)['id'] as String];
  }

  test('one record removed from the middle of 5 000 (writeList)', () async {
    const key = RecordStore.subjectTasks;
    final all = rows(5000);
    await RecordStore.writeList(key, all);

    final without = [...all]..removeAt(2500);
    final sw = Stopwatch()..start();
    await RecordStore.writeList(key, without);
    sw.stop();

    reportTime('remove 1 of 5 000 (writeList)', sw);
    final ids = await storedIds(key);
    expect(ids, [for (final r in without) r['id']]);
    expect(sw.elapsedMilliseconds, lessThan(StressLimits.writeListOneOf5kMs));
  });

  test('one record added at the top of 5 000 (writeList)', () async {
    const key = RecordStore.deepWorkSessions;
    final all = rows(5000);
    await RecordStore.writeList(key, all);

    final withTop = [
      {'id': 'new', 'title': 'New', 'done': false},
      ...all,
    ];
    final sw = Stopwatch()..start();
    await RecordStore.writeList(key, withTop);
    sw.stop();

    reportTime('add 1 at top of 5 000 (writeList)', sw);
    final ids = await storedIds(key);
    expect(ids, [for (final r in withTop) r['id']]);
    expect(sw.elapsedMilliseconds, lessThan(StressLimits.writeListOneOf5kMs));
  });
}
