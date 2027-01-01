import 'dart:convert';
import 'dart:io';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/core/utils/server_clock.dart';
import 'package:daily_tracker_app/data/services/app_data_service.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/subject_tasks_service.dart';
import 'package:daily_tracker_app/data/services/sync_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';

import 'two_device_fixture.dart';

final _baseTime = DateTime(2026, 12, 28, 12);

TaskItem _task(String id, [String day = '2026-12-28', DateTime? updatedAt]) =>
    TaskItem(
      id: id,
      title: 'Task $id',
      logicalDate: day,
      updatedAt: updatedAt ?? _baseTime,
    );

ScheduleSlotItem _slot(String id) => ScheduleSlotItem(
      id: id,
      logicalDate: '2026-12-28',
      startTime: '12:00',
      endTime: '13:00',
      title: id,
      category: '',
      iconCodePoint: 0,
      colorHex: '#4F6BFF',
    );

StoredHabit _habit(String id) => StoredHabit(
      id: id,
      title: 'Habit $id',
      category: '',
      colorHex: '#4f6bff',
      iconCodePoint: 1,
      repeatType: 'Weekly',
      frequency: 3,
      createdAt: DateTime(2026, 12, 1, 12),
    );

Future<bool> Function() _restore(String backup) =>
    () => AppDataService().restoreFullBackupJson(backup);

Future<String> Function() _work(String id) => () async {
      final day =
          LogicalDateHelper.formatKey(LogicalDateHelper.currentLogicalDate());
      await TasksStorageService().addTask(_task(id, day));
      await HabitsStorageService().toggleHabitCompletion('h');
      return day;
    };

Future<(int, int, int)> Function() _rlsProbe(int port) => () async {
      final httpClient = HttpClient();
      try {
        final readReq = await httpClient.getUrl(
          Uri.parse(
            'http://127.0.0.1:$port/rest/v1/study_os_tasks?sync_user_id=eq.user-1',
          ),
        );
        readReq.headers.set('apikey', 'user-2');
        final readRes = await readReq.close();
        final readBody = jsonDecode(await utf8.decodeStream(readRes)) as List;

        final spoofReq = await httpClient.postUrl(
          Uri.parse('http://127.0.0.1:$port/rest/v1/study_os_tasks'),
        );
        spoofReq.headers.set('apikey', 'user-2');
        spoofReq.headers.contentType = ContentType.json;
        spoofReq.write(jsonEncode({
          'id': 'shared_id',
          'sync_user_id': 'user-1',
          'data': {'id': 'shared_id', 'title': 'Hacked'},
        }));
        final spoofRes = await spoofReq.close();
        await spoofRes.drain<void>();

        final delReq = await httpClient.deleteUrl(
          Uri.parse(
            'http://127.0.0.1:$port/rest/v1/study_os_tasks?id=eq.shared_id',
          ),
        );
        delReq.headers.set('apikey', 'user-2');
        final delRes = await delReq.close();
        await delRes.drain<void>();

        return (readRes.statusCode, readBody.length, spoofRes.statusCode);
      } finally {
        httpClient.close(force: true);
      }
    };

Future<void> _waitUntil(bool Function() ready) async {
  final limit = Stopwatch()..start();
  while (!ready() && limit.elapsed < const Duration(seconds: 3)) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

Future<void> _newerChanges() async {
  final t = TasksStorageService();
  await t.updateTask(
      t.allTasks.firstWhere((x) => x.id == '1').copyWith(title: 'Newer'));
  await t.toggleTask('3');
  await SubjectTasksService()
      .updateTaskStatus('s', SubjectTaskStatus.completed);
}

void main() {
  late FakeCloud cloud;
  late Device a, b;

  setUp(() async {
    cloud = await FakeCloud.start();
    [a, b] = await Future.wait([
      Device.start(cloud, _baseTime),
      Device.start(cloud, _baseTime),
    ]);
  });
  tearDown(() async {
    a.stop();
    b.stop();
    await cloud.stop();
  });

  Future<void> both() async {
    for (final d in [a, b, a]) {
      expect(await d.sync(), isTrue);
    }
    expect(await b.state(), await a.state());
  }

  Future<void> fill() => a.on(() async {
        final t = TasksStorageService();
        for (final id in ['1', '2', '3', '4']) {
          await t.addTask(_task(id));
        }
        await t.addScheduleSlot(_slot('p1'));
        await t.addScheduleSlot(_slot('p2'));
        final h = HabitsStorageService();
        await h.addHabit(_habit('h'));
        for (final d in [22, 24, 26]) {
          await h.toggleHabitCompletion('h',
              timestamp: DateTime(2026, 12, d, 12));
        }
        await SubjectTasksService().addTask(SubjectTask(
            id: 's',
            subjectName: 'Physics',
            title: 'Lab',
            dueDate: DateTime(2026, 12, 30),
            createdAt: DateTime(2026, 12, 20)));
      });

  test('all kinds reach the other device, and its changes come back',
      () async {
    await fill();
    await both();
    expect(await b.state(), hasLength(8));
    expect((await b.state()).firstWhere((s) => s.startsWith('habit')),
        endsWith(' 3/3'));

    await b.on(() async {
      final t = TasksStorageService();
      await t.toggleTask('1');
      await t.deleteTask('2');
      await t.deleteScheduleSlot('p2');
      await HabitsStorageService().toggleHabitCompletion('h');
      await SubjectTasksService()
          .updateTaskStatus('s', SubjectTaskStatus.completed);
    });
    await both();
    final s = await a.state();
    expect(s, contains('task 1 Task 1 2026-12-28 true'));
    expect(s.where((x) => x.startsWith('task 2') || x.startsWith('slot p2')),
        isEmpty);
    expect(s, contains('subject s Lab completed'));
    expect(s.firstWhere((x) => x.startsWith('habit')), endsWith(' 4/4'));
  });

  test('offline changes on both devices meet, the newest edit wins', () async {
    await fill();
    await both();
    await a.offline();
    await b.offline();
    await a.on(() async {
      ServerClock.resetForTest(const Duration(seconds: 10));
      final t = TasksStorageService();
      await t.addTask(_task('a'));
      await t.deleteTask('3');
      await t.updateScheduleSlot(t.slotById('p1')!.copyWith(title: 'From A'));
      await t.updateTask(t.allTasks
          .firstWhere((x) => x.id == '4')
          .copyWith(title: 'Old A', updatedAt: DateTime(2026, 12, 28, 12, 1)));
      await HabitsStorageService().toggleHabitCompletion('h',
          timestamp: DateTime(2026, 12, 27, 12));
      ServerClock.resetForTest();
    });
    await b.on(() async {
      ServerClock.resetForTest(const Duration(seconds: 20));
      final t = TasksStorageService();
      await t.addTask(_task('b'));
      await t.updateTask(t.allTasks
          .firstWhere((x) => x.id == '4')
          .copyWith(title: 'New B', updatedAt: DateTime(2026, 12, 28, 12, 2)));
      final h = HabitsStorageService();
      await h.toggleHabitCompletion('h');
      await h.toggleHabitCompletion('h', timestamp: DateTime(2026, 12, 22, 12));
      ServerClock.resetForTest();
    });
    await b.online();
    expect(await b.sync(), isTrue);
    await a.online();
    await both();
    final s = await a.state();
    expect(s, contains('task a Task a 2026-12-28 false'));
    expect(s, contains('task b Task b 2026-12-28 false'));
    expect(s, contains('task 4 New B 2026-12-28 false'));
    expect(s.where((x) => x.startsWith('task 3')), isEmpty);
    expect(s, contains('slot p1 From A 2026-12-28 12:00 false'));
    expect(s.firstWhere((x) => x.startsWith('habit')),
        contains('2026-12-24,2026-12-26,2026-12-27,2026-12-28'));
    expect(await b.state(), s);
  });

  test('a sync the server cut off loses nothing', () async {
    await a.offline();
    await fill();
    await a.online();
    for (var ok = 1; ok <= 6; ok++) {
      cloud.failAfter = ok;
      await a.sync();
    }
    cloud.failAfter = null;
    await both();
    expect(await b.state(), hasLength(8));
  });

  test('a restore keeps the newer cloud records and returns deleted ones',
      () async {
    await fill();
    await both();
    final backup =
        await a.on(() => AppDataService().exportFullBackupJson());
    await b.on(() async {
      await TasksStorageService().addTask(_task('later'));
      await TasksStorageService().deleteTask('2');
      await HabitsStorageService().toggleHabitCompletion('h');
    });
    await both();
    expect(cloud.ids('tasks'), {'1', '3', '4', 'later'});
    expect(await a.on(_restore(backup)), isTrue);
    await _waitUntil(
      () => cloud.ids('tasks').contains('2') && !cloud.ids('deleted').contains('2'),
    );
    await both();
    final s = await b.state();
    expect(s.where((x) => x.startsWith('task')), hasLength(5));
    expect(s.where((x) => x.startsWith('task 2')), hasLength(1));
    expect(s.firstWhere((x) => x.startsWith('habit')), contains('2026-12-28'));
  });

  test('an old backup does not undo newer changes on both devices', () async {
    await fill();
    final backup = await a.on(() => AppDataService().exportFullBackupJson());
    await both();
    await b.on(_newerChanges);
    await both();
    final newest = await b.state();
    expect(newest.join(), contains('Newer'));
    expect(await a.on(_restore(backup)), isTrue);
    await a.on(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await both();
    expect(await a.state(), newest);
  });

  test('a restore while tasks cannot be read does not push old tasks',
      () async {
    await fill();
    final backup = await a.on(() => AppDataService().exportFullBackupJson());
    await both();
    await b.on(_newerChanges);
    await both();
    cloud.failReadsOf = 'study_os_tasks';
    expect(await a.on(_restore(backup)), isTrue);
    await a.on(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    expect(await a.sync(), isFalse);
    expect(
      '${cloud.table('study_os_tasks').values.firstWhere((r) => r['id'] == '1')}',
      contains('Newer'),
    );
    cloud.failReadsOf = null;
    await both();
    expect((await a.state()).join(), contains('Newer'));
  });

  test('a restore on a clean device', () async {
    await fill();
    final backup =
        await a.on(() => AppDataService().exportFullBackupJson());
    await b.offline();
    expect(await b.on(_restore(backup)), isTrue);
    expect(await b.state(), await a.state());
  });

  test('04:50 is still yesterday, 05:10 is today, on both devices', () async {
    await a.on(() async => HabitsStorageService().addHabit(_habit('h')));
    await both();
    await a.clock(DateTime(2026, 12, 29, 4, 50));
    await b.clock(DateTime(2026, 12, 29, 5, 10));
    expect(await a.on(_work('night')), '2026-12-28');
    await a.sync();
    await b.sync();
    expect(
        await b.on(() async =>
            HabitsStorageService().isCompletedToday('h')),
        isFalse);
    expect(await b.on(_work('morning')), '2026-12-29');
    await a.clock(DateTime(2026, 12, 29, 5, 10));
    await both();
    final s = await a.state();
    expect(s, contains('task night Task night 2026-12-28 false'));
    expect(s, contains('task morning Task morning 2026-12-29 false'));
    expect(s.firstWhere((x) => x.startsWith('habit')),
        contains('2026-12-28,2026-12-29 2/2'));
    expect(
        await a.on(() async => SyncService().lastSyncFailed), isFalse);
  });

  test('two users are isolated by RLS and cannot read or overwrite each other',
      () async {
    final userB = await Device.start(cloud, _baseTime, userId: 'user-2');
    addTearDown(userB.stop);

    await a.on(() async {
      await TasksStorageService().addTask(TaskItem(
        id: 'shared_id',
        title: 'Secret A',
        logicalDate: '2026-12-28',
        updatedAt: _baseTime,
      ));
      await HabitsStorageService().addHabit(_habit('h'));
      await HabitsStorageService()
          .toggleHabitCompletion('h', timestamp: _baseTime);
    });
    expect(await a.sync(), isTrue);

    expect(await userB.sync(), isTrue);
    expect(await userB.state(), isEmpty);

    await userB.on(() async {
      await TasksStorageService().addTask(TaskItem(
        id: 'shared_id',
        title: 'User B task',
        logicalDate: '2026-12-28',
        updatedAt: DateTime(2026, 12, 28, 13),
      ));
    });
    expect(await userB.sync(), isTrue);
    expect(await a.sync(), isTrue);

    expect(
      await a.state(),
      contains('task shared_id Secret A 2026-12-28 false'),
    );
    expect(
      await userB.state(),
      equals(['task shared_id User B task 2026-12-28 false']),
    );

    expect(await userB.on(_rlsProbe(cloud.port)), (200, 0, 403));

    expect(cloud.ids('tasks', userId: 'user-1'), {'shared_id'});
    expect(await a.sync(), isTrue);
    expect(
      await a.state(),
      contains('task shared_id Secret A 2026-12-28 false'),
    );
  });
}
