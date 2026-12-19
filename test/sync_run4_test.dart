import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/core/utils/year_bits.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/sync_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    SyncService().resetTombstonesForTest();
    SyncService().dayOpsForTest.clear();
    LogicalDateHelper.clock = () => DateTime(2026, 11, 17, 12);
    await HabitsStorageService().init(replace: true);
    await TasksStorageService().init();
  });
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  test('retry waits 1, 2, 4… minutes, never more than 30', () {
    expect(SyncService.retryDelay(0), const Duration(minutes: 1));
    expect(SyncService.retryDelay(1), const Duration(minutes: 2));
    expect(SyncService.retryDelay(3), const Duration(minutes: 8));
    expect(SyncService.retryDelay(5), const Duration(minutes: 30));
    expect(SyncService.retryDelay(50), const Duration(minutes: 30));
  });

  test('a burst of live rows is applied once, the newest copy wins', () async {
    final s = SyncService();
    Map<String, dynamic> row(String id, String title) => {
      'id': id,
      'sync_user_id': '',
      'data': {
        'id': id,
        'title': title,
        'logical_date': '2026-11-17',
        'updated_at': '2026-11-17T10:00:00.000Z',
      },
    };
    s.onRemoteRowForTest('task', row('b1', 'old'));
    s.onRemoteRowForTest('task', row('b1', 'new'));
    s.onRemoteRowForTest('task', row('b2', 'other'));
    // An empty record (a delete event) is ignored.
    s.onRemoteRowForTest('task', {});
    await s.flushRemoteRowsForTest();

    final tasks = TasksStorageService().allTasks;
    expect(tasks.where((t) => t.id == 'b1').single.title, 'new');
    expect(tasks.any((t) => t.id == 'b2'), isTrue);
  });

  test('a live year row sets the days of that year here', () async {
    final bits = YearBits.fromDays(2026, ['2026-11-15', '2026-11-16']);
    SyncService().onRemoteRowForTest('year', {
      'id': 'h_y_2026',
      'sync_user_id': '',
      'data': {'habit_id': 'h_y', 'year': 2026, 'bits': YearBits.encode(bits)},
    });
    await SyncService().flushRemoteRowsForTest();
    expect(HabitsStorageService().getCompletedDateKeys('h_y'), {
      '2026-11-15',
      '2026-11-16',
    });
  });

  test(
    'a day marked here and not sent stays when a year row arrives',
    () async {
      final h = HabitsStorageService();
      String bitsOf(List<String> days) =>
          YearBits.encode(YearBits.fromDays(2026, days));
      await h.applyRemoteYears([
        ('h_k', 2026, bitsOf(['2026-11-17'])),
      ]);
      // Marked here again and not sent yet; the cloud row does not have it.
      SyncService().dayOpsForTest['h_k|2026-11-17'] = true;
      await h.applyRemoteYears([
        ('h_k', 2026, bitsOf(['2026-11-10'])),
      ], keep: SyncService().dayOpsForTest.keys.toSet());
      expect(h.getCompletedDateKeys('h_k'), {'2026-11-10', '2026-11-17'});
      // Without the pending mark the cloud copy wins.
      await h.applyRemoteYears([
        ('h_k', 2026, bitsOf(['2026-11-10'])),
      ]);
      expect(h.getCompletedDateKeys('h_k'), {'2026-11-10'});
    },
  );

  test(
    'archive months give back only tasks not done and not deleted',
    () async {
      await SyncService().deleteTask('a_gone');
      final tasks = SyncService().archiveTasksForTest([
        {
          'kind': 'task',
          'month': '2026-10',
          'items': [
            {'id': 'a_open', 'title': 'Open', 'logical_date': '2026-10-02'},
            {
              'id': 'a_done',
              'title': 'Done',
              'logical_date': '2026-10-03',
              'is_completed': true,
            },
            {'id': 'a_gone', 'title': 'Gone', 'logical_date': '2026-10-04'},
            'not a map',
          ],
        },
        {'kind': 'other', 'items': []},
      ]);
      expect(tasks.map((t) => t.id), ['a_open']);
      // Marked as synced: it is not sent back to the task table.
      expect(
        SyncService().needsPushForTest('task:a_open', tasks.single.toMap()),
        isFalse,
      );
    },
  );

  test('archive months give back every plan item not deleted', () async {
    await SyncService().deleteSlot('s_gone');
    final slots = SyncService().archiveSlotsForTest([
      {
        'kind': 'slot',
        'month': '2026-10',
        'items': [
          {
            'id': 's_done',
            'logicalDate': '2026-10-02',
            'startTime': '09:00',
            'endTime': '10:00',
            'title': 'Пара',
            'isDone': true,
          },
          {
            'id': 's_open',
            'logicalDate': '2026-10-03',
            'startTime': '11:00',
            'endTime': '12:00',
            'title': 'Gym',
          },
          {
            'id': 's_gone',
            'logicalDate': '2026-10-04',
            'startTime': '11:00',
            'endTime': '12:00',
            'title': 'Gone',
          },
          {'id': 's_bad'}, // no day: skipped, the rest still comes
        ],
      },
      // A task month is not read as plan items.
      {'kind': 'task', 'month': '2026-10', 'items': [{'id': 't1'}]},
    ]);
    // Done plan items stay: the plan keeps its past.
    expect(slots.map((s) => s.id), ['s_done', 's_open']);
    expect(
      SyncService().needsPushForTest('slot:s_open', slots[1].toMap()),
      isFalse,
    );
    // Applied like a pulled plan item: the old day shows it.
    await TasksStorageService().applyRemoteSlots(slots);
    expect(
      TasksStorageService().allSlots.where((s) => s.logicalDate == '2026-10-03')
          .map((s) => s.title),
      ['Gym'],
    );
  });

  test('toggle, edit and delete of one task keep the other tasks', () async {
    final s = TasksStorageService();
    for (final id in ['r1', 'r2', 'r3']) {
      await s.applyRemoteTask(
        TaskItem(
          id: id,
          title: id,
          logicalDate: '2026-11-17',
          updatedAt: DateTime(2026, 11, 17, 10),
        ),
      );
    }
    await s.toggleTask('r2');
    await s.deleteTask('r1');
    await s.reloadFromStorage();
    final ids = s.allTasks.map((t) => t.id).toList();
    expect(ids, containsAll(['r2', 'r3']));
    expect(ids, isNot(contains('r1')));
    expect(s.allTasks.firstWhere((t) => t.id == 'r2').isCompleted, isTrue);
  });

  test('a sync hashes only records that are new or changed', () {
    final s = SyncService();
    final a = TaskItem(
      id: 'd1',
      title: 'A',
      logicalDate: '2026-11-17',
      updatedAt: DateTime(2026, 11, 17, 9),
    );
    final b = TaskItem(
      id: 'd2',
      title: 'B',
      logicalDate: '2026-11-17',
      updatedAt: DateTime(2026, 11, 17, 9),
    );
    var maps = 0;
    Map<String, dynamic> Function() count(TaskItem t) => () {
      maps++;
      return t.toMap();
    };
    expect(
      s.changedOnlyForTest('task', [('d1', a, count(a)), ('d2', b, count(b))]),
      ['d1', 'd2'],
    );
    s.noteSyncedForTest('task:d1', a.toMap());
    s.noteSyncedForTest('task:d2', b.toMap());
    maps = 0;
    final b2 = b.copyWith(title: 'B2');
    expect(
      s.changedOnlyForTest('task', [
        ('d1', a, count(a)),
        ('d2', b2, count(b2)),
      ]),
      ['d2'],
    );
    // The unchanged record was not even turned into a map.
    expect(maps, 1);
  });
  test('old echo entries are dropped for every key', () {
    final s = SyncService();
    s.sweepEchoesForTest(DateTime.now().add(const Duration(hours: 1)));
    for (var i = 0; i < 50; i++) {
      s.rememberPushForTest('task:e$i', {'id': 'e$i'});
    }
    expect(s.echoEntriesForTest, greaterThanOrEqualTo(50));
    s.sweepEchoesForTest(DateTime.now().add(const Duration(minutes: 2)));
    expect(s.echoEntriesForTest, 0);
  });
}
