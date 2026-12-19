import 'dart:convert';

import 'package:daily_tracker_app/core/utils/canonical_json.dart';
import 'package:daily_tracker_app/core/utils/stable_hash.dart' show fnvMul;
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/subject_tasks_service.dart';
import 'package:daily_tracker_app/data/services/sync_codec.dart';
import 'package:daily_tracker_app/data/services/sync_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

TaskItem _task(String id) =>
    TaskItem(
      id: id,
      title: id,
      logicalDate: '2026-11-17',
      updatedAt: DateTime(2026, 11, 17, 12),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SyncService().resetTombstonesForTest();
  });

  test('hash of the canonical text equals the old hash of the record', () {
    final data = {
      'b': [1, 2, {'z': 1, 'a': null}],
      'a': 'текст',
    };
    // The old formula, written out: stored hashes must still match.
    var h = 0x811c9dc5;
    for (final c in jsonEncode(canonicalJson(data)).codeUnits) {
      h = fnvMul((h ^ c) & 0xffffffff);
    }
    expect(SyncCodec.hashOf(data), h);
    expect(SyncCodec.hashOfText(SyncCodec.canonicalText(data)), h);
  });

  test('pushMany waits for the records that have a delete marker', () async {
    final sync = SyncService();
    await sync.deleteTask('t_marked');
    expect(sync.isDeletedForTest('task', 't_marked'), isTrue);
    await sync.pushTasks([_task('t_marked'), _task('t_other')]);
    // The push removed the marker before pushTasks returned.
    expect(sync.isDeletedForTest('task', 't_marked'), isFalse);
  });

  test('a late copy of our own old delete marker keeps a re-made record',
      () async {
    final sync = SyncService();
    await sync.deleteTask('t_late');
    await sync.pushTask(_task('t_late')); // made again here
    // The 60 s echo window is over: only the re-creation time protects it.
    sync.sweepEchoesForTest(DateTime.now().add(const Duration(minutes: 2)));
    final old = DateTime.now().subtract(const Duration(minutes: 5));
    sync.handleRemoteTombstoneForTest({
      'sync_user_id': '',
      'kind': 'task',
      'id': 't_late',
      'deleted_at': old.toUtc().toIso8601String(),
    });
    expect(sync.isDeletedForTest('task', 't_late'), isFalse);
  });

  test('a delete from another device after the re-creation still applies',
      () async {
    final sync = SyncService();
    await sync.deleteTask('t_new');
    await sync.pushTask(_task('t_new'));
    sync.sweepEchoesForTest(DateTime.now().add(const Duration(minutes: 2)));
    final later = DateTime.now().add(const Duration(minutes: 5));
    sync.handleRemoteTombstoneForTest({
      'sync_user_id': '',
      'kind': 'task',
      'id': 't_new',
      'deleted_at': later.toUtc().toIso8601String(),
    });
    expect(sync.isDeletedForTest('task', 't_new'), isTrue);
  });

  test('KPI add, update and delete write single rows on SQLite', () async {
    RecordStore.useInMemorySqliteForTest(true);
    addTearDown(() => RecordStore.useInMemorySqliteForTest(false));
    SyncService().resetTombstonesForTest();
    final svc = SubjectTasksService();
    await svc.saveTasks([]);
    SubjectTask k(String id) => SubjectTask(
          id: id,
          subjectName: 'Math',
          title: 'T $id',
          dueDate: DateTime(2026, 11, 20),
          createdAt: DateTime(2026, 11, 1),
        );
    Future<List<String>> stored() async {
      final raw = await RecordStore.readJson(RecordStore.subjectTasks);
      return [for (final m in jsonDecode(raw!) as List) '${m['id']}:${m['title']}'];
    }

    await svc.addTask(k('k1'));
    await svc.addTask(k('k2'));
    expect(await stored(), ['k2:T k2', 'k1:T k1']); // new on top
    await svc.updateTask(k('k1').copyWith(title: 'Renamed'));
    expect(await stored(), ['k2:T k2', 'k1:Renamed']);
    await svc.deleteTask('k2');
    expect(await stored(), ['k1:Renamed']);
  });
}
