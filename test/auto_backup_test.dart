import 'dart:io';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/db/record_store_native.dart';
import 'package:daily_tracker_app/data/services/auto_backup_service.dart';
import 'package:daily_tracker_app/data/services/local_copies.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Longevity plan, session 6: weekly automatic backups and a damaged
/// database file that is set aside and replaced.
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
    await AutoBackupService().backupNow(now: now);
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

  test('file names keep the time and sort by it', () {
    final t = DateTime.utc(2026, 12, 8, 13, 5, 9);
    final name = 'fiveam-auto-${AutoBackupService.stampOf(t)}.json';
    expect(name, 'fiveam-auto-2026-12-08T13-05-09.json');
    expect(AutoBackupService.timeOfName(name), t);
    expect(AutoBackupService.timeOfName('other.json'), isNull);
    expect(AutoBackupService.timeOfName('fiveam-auto-bad.json'), isNull);
  });

  test('a backup once a week; the newest 4 stay', () async {
    await TasksStorageService().saveTasks([task('a')]);
    final start = DateTime.utc(2026, 1, 1, 10);
    expect(await AutoBackupService().maybeBackup(now: start), isTrue);
    // Six days later: not due yet.
    expect(
        await AutoBackupService()
            .maybeBackup(now: start.add(const Duration(days: 6))),
        isFalse);
    for (var w = 1; w <= 5; w++) {
      expect(
          await AutoBackupService()
              .maybeBackup(now: start.add(Duration(days: 7 * w))),
          isTrue,
          reason: 'week $w');
    }
    final list = await AutoBackupService().list();
    expect(list.length, AutoBackupService.keep);
    expect(list.first.madeAt, start.add(const Duration(days: 35)));
    // No temporary file is left behind.
    expect(tmp.listSync().where((e) => e.path.endsWith('.tmp')), isEmpty);
  });

  test('a clock set back still makes a backup', () async {
    await AutoBackupService().maybeBackup(now: DateTime.utc(2027, 1, 1));
    expect(await AutoBackupService().maybeBackup(now: DateTime.utc(2026, 6, 1)),
        isTrue);
  });

  test('restore brings the saved tasks back', () async {
    await TasksStorageService().saveTasks([task('kept')]);
    await AutoBackupService().backupNow(now: now);
    await TasksStorageService().saveTasks([task('later')]);
    expect(await AutoBackupService().restoreNewest(), isNotNull);
    expect(TasksStorageService().allTasks.map((t) => t.id), ['kept']);
  });

  test('no backups: restoreNewest gives null', () async {
    expect(await AutoBackupService().restoreNewest(), isNull);
  });

  group('damaged database file', () {
    test('a file that is not a database is set aside, not deleted', () {
      final path = '${tmp.path}${Platform.pathSeparator}fiveam.db';
      File(path).writeAsStringSync('this is not a database ' * 100);
      final db = openCheckedDatabase(path, check: true);
      expect(db.setAside, isNotNull);
      expect(File(db.setAside!).readAsStringSync(),
          startsWith('this is not a database'));
      // The new database works.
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
      // Overwrite part of a data page (not the header).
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
