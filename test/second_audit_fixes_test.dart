import 'dart:convert';
import 'dart:io';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/alarm_service.dart';
import 'package:daily_tracker_app/data/services/app_data_service.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    LogicalDateHelper.clock = () => DateTime(2026, 12, 11, 10, 0);
    SharedPreferences.setMockInitialValues({});
    RecordStore.useInMemorySqliteForTest(true);
  });

  tearDown(() {
    RecordStore.useInMemorySqliteForTest(false);
    LogicalDateHelper.clock = DateTime.now;
  });

  test('pruneExpiredAlarmPrefs cleans old one-shot alarms and KPI stamps only',
      () async {
    final now = DateTime(2026, 12, 11, 12, 0);
    final oldMs =
        now.subtract(const Duration(days: 3)).millisecondsSinceEpoch;
    final futureMs = now.add(const Duration(hours: 6)).millisecondsSinceEpoch;

    SharedPreferences.setMockInitialValues({
      // Expired one-shot alarm -> should be removed
      'alarm_title_101': 'Old slot',
      'alarm_body_101': 'Body',
      'alarm_is_habit_101': false,
      'alarm_at_101': oldMs,
      'alarm_kind_101': 'plan',
      // Habit alarm with old timestamp -> must be preserved
      'alarm_title_202': 'Daily habit',
      'alarm_is_habit_202': true,
      'alarm_at_202': oldMs,
      'alarm_hm_202': 540,
      // Future one-shot alarm -> must be preserved
      'alarm_title_303': 'Future slot',
      'alarm_is_habit_303': false,
      'alarm_at_303': futureMs,
      // Old KPI deadline stamp (>7d) -> removed
      'kpi_deadline_shown_404':
          now.subtract(const Duration(days: 10)).toIso8601String(),
      // Recent KPI deadline stamp -> preserved
      'kpi_deadline_shown_505':
          now.subtract(const Duration(days: 2)).toIso8601String(),
    });

    final removed = await AlarmService().pruneExpiredAlarmPrefs(now: now);
    expect(removed, 6);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('alarm_title_101'), isNull);
    expect(prefs.getInt('alarm_at_101'), isNull);
    expect(prefs.getString('kpi_deadline_shown_404'), isNull);

    expect(prefs.getString('alarm_title_202'), 'Daily habit');
    expect(prefs.getString('alarm_title_303'), 'Future slot');
    expect(prefs.getString('kpi_deadline_shown_505'), isNotNull);
  });

  test('exportFullBackupJson is compact 3.0 without redundant v2.0 sections',
      () async {
    final tasks = TasksStorageService();
    final habits = HabitsStorageService();
    await tasks.reloadFromStorage();
    await habits.reloadFromStorage();

    await tasks.addTask(TaskItem(
      id: 't1',
      title: 'Compact backup task',
      logicalDate: '2026-12-11',
      updatedAt: DateTime.utc(2026, 12, 11),
    ));
    await tasks.addScheduleSlot(ScheduleSlotItem(
      id: 's1',
      title: 'Compact backup slot',
      startTime: '09:00',
      endTime: '10:00',
      logicalDate: '2026-12-11',
      category: 'General',
      iconCodePoint: 0,
      colorHex: '#8EA2F7',
    ));
    await habits.upsertHabitWithDeduplication(StoredHabit(
      id: 'h1',
      title: 'Compact backup habit',
      category: 'Health',
      colorHex: '#4F6BFF',
      iconCodePoint: 0,
    ));
    await habits.toggleHabitCompletion('h1');

    final raw = await AppDataService().exportFullBackupJson();
    expect(raw.contains('\n  '), isFalse);
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    expect(decoded['version'], '3.1');
    expect(decoded.containsKey('habit_logs'), isFalse);
    expect(decoded.containsKey('schedule_slots'), isFalse);
    expect(decoded.containsKey('tasks'), isFalse);
    expect(decoded.containsKey('habits'), isFalse);
    expect((decoded['collections'] as Map).containsKey(RecordStore.tasks), isTrue);

    await AppDataService().resetAllDataToPristine();
    expect(tasks.allTasks, isEmpty);
    expect(tasks.allSlots, isEmpty);
    expect(habits.allHabits, isEmpty);

    expect(await AppDataService().restoreFullBackupJson(raw), isTrue);
    expect(tasks.allTasks.map((t) => t.id), ['t1']);
    expect(tasks.allSlots.map((s) => s.id), ['s1']);
    expect(habits.allHabits.map((h) => h.id), ['h1']);
    expect(habits.isCompletedToday('h1'), isTrue);
  });

  test('server/supabase/schema.sql includes strike_at 10-minute cooldown', () {
    final sql = File('server/supabase/schema.sql').readAsStringSync();
    expect(sql, contains('strike_at timestamptz'));
    expect(sql, contains("u.strike_at < now() - interval '10 minutes'"));
  });
}
