import 'dart:convert';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/core/utils/year_bits.dart';
import 'package:daily_tracker_app/data/services/app_data_service.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/sync_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const day = '2026-12-24';
  final store = TasksStorageService();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    LogicalDateHelper.clock = () => DateTime(2026, 12, 24, 12);
    await store.clearAll();
  });
  tearDown(() {
    LogicalDateHelper.clock = DateTime.now;
    SyncService().useClientForTest(null, '');
  });

  ScheduleSlotItem slot({String id = 's1', String? linked}) => ScheduleSlotItem(
        id: id,
        logicalDate: day,
        startTime: '18:00',
        endTime: '19:00',
        title: 'Тренування',
        category: '',
        iconCodePoint: 0xe58b,
        colorHex: '#4f6bff',
        linkedTaskId: linked,
      );
  TaskItem task(String id, {DateTime? deadline, DateTime? at}) => TaskItem(
        id: id,
        title: 'Тренування',
        description: 'Взяти рушник',
        logicalDate: day,
        deadline: deadline,
        scheduledTime: at,
        updatedAt: DateTime(2026, 12, 24, 11),
      );

  group('a task with the title of a plan item', () {
    test('stays, shown and stored, after a reload', () async {
      await store.addScheduleSlot(slot());
      await store.addTask(task('t1'));
      await store.addTask(task('t2', deadline: DateTime(2027, 1, 15)));
      await store.reloadFromStorage();
      expect(store.allTasks.map((t) => t.id).toSet(), {'t1', 't2'});
      expect(store.allTasks.firstWhere((t) => t.id == 't1').description,
          'Взяти рушник');
      final shadowed = store.shadowedBySlotTest();
      expect(store.allTasks.where(shadowed), isEmpty);
    });

    test('a linked task still gives way to its plan item', () async {
      await store.addTask(task('t1'));
      await store.addScheduleSlot(slot(linked: 't1'));
      await store.reloadFromStorage();
      expect(store.allTasks, isEmpty);
      expect(store.allSlots, hasLength(1));
    });

    test('an old timed task at another hour becomes its own plan item',
        () async {
      await store.addScheduleSlot(slot());
      await store.saveTasks([task('t1', at: DateTime(2026, 12, 24, 9))]);
      await store.reloadFromStorage();
      expect(store.allTasks, isEmpty);
      expect(store.allSlots.map((s) => s.startTime), ['09:00', '18:00']);
    });
  });

  test('a restore reads the whole cloud again', () async {
    final cloud = task('later').toMap();
    var fullReads = 0;
    final s = SyncService();
    http.Response json(Object? b) => http.Response(jsonEncode(b), 200,
        headers: {'content-type': 'application/json; charset=utf-8'});
    s.useClientForTest(
      SupabaseClient(
        'https://example.test',
        'anon',
        httpClient: MockClient((r) async {
          http.Response a;
          if (r.url.path.endsWith('/rpc/study_os_sync_digest')) {
            a = json({'tasks': '2026-12-24T09:00:00Z'});
          } else if (r.method == 'GET' &&
              r.url.path.endsWith('/study_os_tasks')) {
            // With a cursor the server has nothing newer.
            final full = !r.url.query.contains('updated_at=');
            if (full) fullReads++;
            a = json(full
                ? [
                    {
                      'id': 'later',
                      'data': cloud,
                      'updated_at': '2026-12-24T09:00:00Z',
                    }
                  ]
                : []);
          } else {
            a = json([]);
          }
          return http.Response.bytes(a.bodyBytes, a.statusCode,
              headers: a.headers, request: r);
        }),
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      ),
      'user-1',
    );
    await store.saveTasks([task('old')]);
    final backup = await AppDataService().exportFullBackupJson();
    s.cursorsForTest['task'] = '2026-12-24T09:00:00.000Z';
    s.cursorsForTest['tomb'] = '2026-12-24T09:00:00.000Z';

    expect(await AppDataService().restoreFullBackupJson(backup), isTrue);
    for (var i = 0; i < 250 && store.allTasks.length < 2; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(store.allTasks.map((t) => t.id).toSet(), {'old', 'later'});
    expect(fullReads, greaterThan(0));
    // Old delete markers are not read again.
    expect(s.cursorsForTest['tomb'], isNotNull);
  });

  test('restored habit days stay when the cloud did not merge them', () async {
    final habits = HabitsStorageService();
    await habits.init();
    await habits.clearAllHabitsData();
    await habits.addHabit(StoredHabit(
      id: 'h1',
      title: 'Вода',
      category: '',
      colorHex: '#4f6bff',
      iconCodePoint: 0xe58b,
      createdAt: DateTime(2026, 12, 1, 12),
    ));
    await habits.saveAllLogs([
      HabitLogRecord(
        id: HabitLogRecord.idFor('h1', '2026-12-20'),
        habitId: 'h1',
        logicalDate: '2026-12-20',
      ),
    ]);
    expect(habits.doneYears, isNotEmpty);
    final s = SyncService();
    s.cursorsForTest.clear();
    final empty = YearBits.encode(YearBits.fromDays(2026, const []));
    s.useClientForTest(
      SupabaseClient(
        'https://example.test',
        'anon',
        httpClient: MockClient((r) async {
          final years = r.method == 'GET' &&
              r.url.path.endsWith('/study_os_habit_years');
          return http.Response(
            jsonEncode(years
                ? [
                    {
                      'id': 'h1_y2026',
                      'data': {'habit_id': 'h1', 'year': 2026, 'bits': empty},
                      'updated_at': '2026-12-24T09:00:00Z',
                    }
                  ]
                : {'message': 'busy'}),
            years ? 200 : 503,
            headers: {'content-type': 'application/json'},
            request: r,
          );
        }),
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      ),
      'user-1',
    );
    await s.pullHabitYears();
    expect(s.cursorsForTest['year'], isNotNull);
    expect(habits.doneYears, isNotEmpty);
  });
}
