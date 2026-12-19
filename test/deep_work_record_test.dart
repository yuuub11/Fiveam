import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/deep_work_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// DeepWorkService.recordSession on both stores: SQLite adds one row on
/// top; the one-text store (web) writes the whole list. Both keep the
/// newest session first and lose nothing.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  DeepWorkSession s(int i) => DeepWorkSession(
        id: 's$i',
        taskGoal: 'Goal $i',
        durationMinutes: 25,
        completedMinutes: 25,
        startedAt: DateTime(2026, 12, 1, 8 + i),
        endedAt: DateTime(2026, 12, 1, 9 + i),
        isCompleted: true,
      );

  for (final sqlite in [true, false]) {
    group(sqlite ? 'SQLite' : 'one-text store', () {
      setUp(() {
        SharedPreferences.setMockInitialValues({});
        RecordStore.useInMemorySqliteForTest(sqlite);
      });
      tearDown(() => RecordStore.useInMemorySqliteForTest(false));

      test('newest first, every session kept', () async {
        await RecordStore.writeList(DeepWorkService.sessionsKey,
            [for (final i in [2, 1, 0]) s(i).toMap()]);
        await DeepWorkService().recordSession(s(3));
        await DeepWorkService().recordSession(s(4));
        final ids = [
          for (final x in await DeepWorkService().getCompletedSessions()) x.id,
        ];
        expect(ids, ['s4', 's3', 's2', 's1', 's0']);
      });

      test('a session finished again after a kill counts once', () async {
        final end = DateTime(2026, 12, 1, 10);
        final id = DeepWorkService.sessionIdFor(end);
        expect(
            DeepWorkService.sessionIdFor(DateTime.fromMillisecondsSinceEpoch(
                end.millisecondsSinceEpoch)),
            id);
        final again = DeepWorkSession.fromMap({...s(1).toMap(), 'id': id});
        for (var i = 0; i < 2; i++) {
          await DeepWorkService().recordSession(again);
          expect(await DeepWorkService().addXp(250, sessionId: id), 250);
        }
        expect(await DeepWorkService().getCompletedSessions(), hasLength(1));
        expect(await DeepWorkService().addXp(100, sessionId: 'next'), 350);
      });

      test('two saves at once: both kept', () async {
        await Future.wait([
          DeepWorkService().recordSession(s(0)),
          DeepWorkService().recordSession(s(1)),
        ]);
        final ids = [
          for (final x in await DeepWorkService().getCompletedSessions()) x.id,
        ];
        expect(ids, ['s1', 's0']);
      });
    });
  }

  test('prependRowIfSqlite writes nothing on the one-text store', () async {
    SharedPreferences.setMockInitialValues({});
    RecordStore.useInMemorySqliteForTest(false);
    await RecordStore.writeList('k_test', [
      {'id': 'a'},
    ]);
    expect(await RecordStore.prependRowIfSqlite('k_test', {'id': 'b'}), isFalse);
    expect(await RecordStore.readJson('k_test'), '[{"id":"a"}]');
  });
}
