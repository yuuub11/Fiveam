import 'package:daily_tracker_app/core/utils/run_limited.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/sync_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';

HabitLogRecord _log(String habit, String day) =>
    HabitLogRecord(
      id: 'l_${habit}_$day',
      habitId: habit,
      logicalDate: day,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LogicalDateHelper.clock = () => DateTime(2026, 11, 24, 12);
  });
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  group('Cloud habit days in one batch', () {
    test('unchanged days are skipped; one screen update per batch', () async {
      final store = HabitsStorageService();
      await store.init();
      await store.saveAllHabits([
        StoredHabit(
            id: 'hb',
            title: 'Читати',
            category: '',
            colorHex: '#4f6bff',
            iconCodePoint: 0xe838,
            createdAt: DateTime(2026, 11, 1)),
      ]);
      var updates = 0;
      void count() => updates++;
      store.addListener(count);
      try {
        final days = [
          _log('hb', '2026-11-22'),
          _log('hb', '2026-11-23'),
          _log('hb', '2026-11-24'),
        ];
        expect(await store.applyRemoteLogs(days), 3);
        expect(updates, 1);
        expect(store.activeHabits.firstWhere((h) => h.id == 'hb').streakDays,
            3);

        // The same days again (the next pull): nothing to do.
        expect(await store.applyRemoteLogs(days), 0);
        expect(updates, 1);
      } finally {
        store.removeListener(count);
      }
    });

    test('remote deletes of days and habits in one go', () async {
      final store = HabitsStorageService();
      await store.init();
      await store.applyRemoteLogs([_log('hb', '2026-11-23')]);
      await store.applyRemoteDeletes(logIds: ['hb_2026-11-23']);
      expect(store.getCompletedDateKeys('hb'), isNot(contains('2026-11-23')));
    });
  });

  group('Cloud tasks in one batch', () {
    test('a newer copy wins, an older one is skipped', () async {
      final store = TasksStorageService();
      await store.init();
      TaskItem t(String id, DateTime at, String title) => TaskItem(
          id: id, title: title, logicalDate: '2026-11-24', updatedAt: at);
      expect(
          await store.applyRemoteTasks([
            t('r1', DateTime(2026, 11, 20), 'A'),
            t('r2', DateTime(2026, 11, 20), 'B'),
          ]),
          2);
      expect(
          await store.applyRemoteTasks([
            t('r1', DateTime(2026, 11, 19), 'old'),
            t('r2', DateTime(2026, 11, 21), 'new'),
          ]),
          1);
      expect(store.allTasks.firstWhere((x) => x.id == 'r1').title, 'A');
      expect(store.allTasks.firstWhere((x) => x.id == 'r2').title, 'new');
      await store.applyRemoteDeletes(['r1', 'r2']);
      expect(store.allTasks.where((x) => x.id.startsWith('r')), isEmpty);
    });
  });

  group('Full sync sends only what changed', () {
    test('a record the server has is not sent again', () {
      final sync = SyncService();
      final data = {'b': 2, 'a': 1};
      expect(sync.needsPushForTest('task:x', data), isTrue);
      sync.noteSyncedForTest('task:x', data);
      expect(sync.needsPushForTest('task:x', {'a': 1, 'b': 2}), isFalse);
      expect(sync.needsPushForTest('task:x', {'a': 1, 'b': 3}), isTrue);
    });

    test('the pull cursor never runs ahead of the request time', () {
      final asked = DateTime.utc(2026, 11, 24, 10);
      // A row written by an older app version: local time read as UTC.
      expect(SyncService.cursorFor(DateTime.utc(2026, 11, 24, 12), asked),
          '2026-11-24T09:59:30.000Z');
      expect(SyncService.cursorFor(DateTime.utc(2026, 11, 24, 9), asked),
          '2026-11-24T08:59:30.000Z');
      expect(SyncService.cursorFor(null, asked), isNull);
    });

    test('the fingerprint does not depend on key order', () {
      expect(SyncService.hashOfForTest({'a': 1, 'b': [1, 2]}),
          SyncService.hashOfForTest({'b': [1, 2], 'a': 1}));
      expect(SyncService.hashOfForTest({'a': 1}),
          isNot(SyncService.hashOfForTest({'a': 2})));
    });
  });

  test('runLimited runs every item, never more than the limit at once',
      () async {
    var running = 0, peak = 0;
    final done = <int>[];
    await runLimited<int>(
        List.generate(10, (i) => i), 3, (i) async {
      running++;
      if (running > peak) peak = running;
      await Future<void>.delayed(const Duration(milliseconds: 5));
      done.add(i);
      running--;
    });
    expect(done.toSet(), Set.of(List.generate(10, (i) => i)));
    expect(peak, lessThanOrEqualTo(3));
    expect(peak, greaterThan(1));
  });
}
