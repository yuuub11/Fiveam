import 'dart:io';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/db/record_store_native.dart';
import 'package:daily_tracker_app/data/services/local_copies.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  final now = DateTime(2026, 12, 8, 12);

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('fiveam_backup_test_');
    LocalCopies.dirForTest = tmp;
    SharedPreferences.setMockInitialValues({});
    RecordStore.useInMemorySqliteForTest(true);
    LogicalDateHelper.clock = () => now;
    await TasksStorageService().reloadFromStorage();
  });
  tearDown(() async {
    LocalCopies.dirForTest = null;
    RecordStore.useInMemorySqliteForTest(false);
    LogicalDateHelper.clock = DateTime.now;
    await tmp.delete(recursive: true);
  });

  TaskItem task(String id) =>
      TaskItem(id: id, title: 'Task $id', logicalDate: '2026-12-08', updatedAt: now);

  test('a full reset deletes backups and set-aside databases', () async {
    await TasksStorageService().addTask(task('a'));
    File('${tmp.path}${Platform.pathSeparator}fiveam-auto-2026-12-08T10-00-00.json')
        .writeAsStringSync('{}');
    for (final n in [
      'fiveam.db.broken-2026',
      'fiveam.db.broken-2026-wal',
      'fiveam.db.pre-v1.bak',
      'fiveam.db',
      'other.json',
    ]) {
      await File('${tmp.path}/$n').writeAsString('x');
    }
    expect(await LocalCopies.deleteAll(), isTrue);
    final left = [
      await for (final e in tmp.list()) e.uri.pathSegments.last,
    ]..sort();
    expect(left, ['fiveam.db', 'other.json']);
  });

  group('damaged database file', () {
    test('a file that is not a database is set aside, not deleted', () {
      final path = '${tmp.path}${Platform.pathSeparator}fiveam.db';
      File(path).writeAsStringSync('this is not a database ' * 100);
      final db = openCheckedDatabase(path, check: true);
      expect(db.setAside, isNotNull);
      expect(File(db.setAside!).readAsStringSync(),
          startsWith('this is not a database'));
      db.execute('create table t (x)');
      db.execute('insert into t values (1)');
      expect(db.select('select count(*) as n from t').first['n'], 1);
      db.close();
    });

    test('a good file opens as it is', () {
      final path = '${tmp.path}${Platform.pathSeparator}good.db';
      final first = openCheckedDatabase(path, check: true);
      first.execute('create table t (x)');
      first.execute('insert into t values (7)');
      first.close();
      final again = openCheckedDatabase(path, check: true);
      expect(again.setAside, isNull);
      expect(again.select('select x from t').first['x'], 7);
      again.close();
    });

    test('a damaged page inside the file is found by the check', () {
      final path = '${tmp.path}${Platform.pathSeparator}pages.db';
      final db = openCheckedDatabase(path);
      db.execute('pragma journal_mode = delete');
      db.execute('create table t (x text)');
      for (var i = 0; i < 400; i++) {
        db.execute('insert into t values (?)', ['row $i ' * 20]);
      }
      db.close();
      final bytes = File(path).readAsBytesSync();
      expect(bytes.length, greaterThan(4096 * 4));
      bytes.fillRange(4096 * 3 + 100, 4096 * 3 + 2100, 0x7f);
      File(path).writeAsBytesSync(bytes);
      final checked = openCheckedDatabase(path, check: true);
      expect(checked.setAside, isNotNull);
      checked.close();
    });
  });
}
