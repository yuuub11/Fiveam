import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:daily_tracker_app/data/services/app_data_service.dart';
import 'package:daily_tracker_app/core/localization/date_names.dart';
import 'package:daily_tracker_app/core/utils/color_hex.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/core/utils/time_format.dart';
import 'package:daily_tracker_app/data/services/backup_service.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  group('Wipe flag', () {
    test('full reset sets the flag main() checks', () async {
      SharedPreferences.setMockInitialValues({});
      await AppDataService().resetAllDataToPristine();
      final p = await SharedPreferences.getInstance();
      expect(p.getBool(SettingsService.cleanSlateKey), isTrue);
    });

    test('wipe flags are not in backups', () {
      expect(BackupService.isBackedUpKey(SettingsService.cleanSlateKey), isFalse);
      expect(BackupService.isBackedUpKey('clean_slate_habits_reset_v4'), isFalse);
      expect(BackupService.isBackedUpKey(SettingsService.settingsKey), isTrue);
      // Device state right now is not restored on another device.
      expect(BackupService.isBackedUpKey('alarm_at_900123'), isFalse);
      expect(BackupService.isBackedUpKey('kpi_deadline_shown_800001'), isFalse);
      expect(BackupService.isBackedUpKey('deep_work_active_end_epoch_ms'),
          isFalse);
    });
  });

  group('Dates', () {
    test('daysBetween counts whole days over daylight-saving changes', () {
      expect(LogicalDateHelper.daysBetween(
          DateTime(2026, 3, 28), DateTime(2026, 3, 30)), 2);
      expect(LogicalDateHelper.daysBetween(
          DateTime(2026, 10, 24, 23), DateTime(2026, 10, 26, 1)), 2);
      expect(LogicalDateHelper.daysBetween(
          DateTime(2026, 3, 30), DateTime(2026, 3, 28)), -2);
    });

    test('mondayOf', () {
      expect(LogicalDateHelper.mondayOf(DateTime(2026, 11, 29, 18)),
          DateTime(2026, 11, 23));
      expect(LogicalDateHelper.mondayOf(DateTime(2026, 11, 23)),
          DateTime(2026, 11, 23));
    });

    test('KPI day keys and names come from one table', () {
      expect(DateNames.kpiDayKey(DateTime.monday), 'Пн');
      expect(DateNames.kpiDayKey(DateTime.sunday), 'Нд');
      expect(DateNames.ukMonthsGen[0], 'січня');
    });
  });

  group('Best streak', () {
    final today = DateTime(2026, 11, 27); // Friday

    test('days outside the habit days do not break the run', () {
      // Mon / Wed / Fri habit, done on all of them for two weeks.
      final keys = {
        '2026-11-16', '2026-11-18', '2026-11-20', //
        '2026-11-23', '2026-11-25', '2026-11-27',
      };
      expect(HabitsStorageService.streaksOf(keys, [1, 3, 5], today).best, 6);
    });

    test('a missed habit day breaks the run; an undone today does not', () {
      final keys = {'2026-11-23', '2026-11-26'}; // Wednesday missed
      expect(HabitsStorageService.streaksOf(keys, [1, 2, 3, 4, 5, 6, 7],
          DateTime(2026, 11, 26)).best, 1);
      final run = {'2026-11-24', '2026-11-25', '2026-11-26'};
      expect(HabitsStorageService.streaksOf(run, [1, 2, 3, 4, 5, 6, 7],
          today).best, 3);
    });

    test('the daylight-saving day does not split a run', () {
      final keys = {'2026-03-28', '2026-03-29', '2026-03-30'};
      expect(HabitsStorageService.streaksOf(keys, [1, 2, 3, 4, 5, 6, 7],
          DateTime(2026, 3, 30)).best, 3);
    });
  });

  group('KPI week number', () {
    final kpi = KpiScheduleService();
    tearDown(() => kpi.debugSetApiWeek(null, DateTime(2026)));

    test('semester formula is right on the Monday after DST', () {
      // Spring semester starts on Monday 9 Feb 2026; 6 Apr is 8 weeks on.
      expect(KpiScheduleService.semesterWeekNumber(DateTime(2026, 4, 6)), 1);
      expect(KpiScheduleService.semesterWeekNumber(DateTime(2026, 4, 13)), 2);
    });

    test('with an API week every date follows it', () {
      kpi.debugSetApiWeek(2, DateTime(2026, 11, 23));
      expect(kpi.getCurrentWeekNumber(DateTime(2026, 11, 25)), 2);
      expect(kpi.getCurrentWeekNumber(DateTime(2026, 11, 30)), 1);
      expect(kpi.getCurrentWeekNumber(DateTime(2026, 11, 16)), 1);
      expect(kpi.getCurrentWeekNumber(DateTime(2026, 12, 7)), 2);
    });
  });

  group('Time and colour text', () {
    test('time helpers', () {
      expect(hhmm(7, 5), '07:05');
      expect(hhmmFromMinutes(545), '09:05');
      expect(parseHhmm('9:30'), 570);
      expect(parseHhmm('abc'), isNull);
      expect(normalizeHhmm('8'), '08:00');
      expect(normalizeHhmm(' 8:5 '), '08:05');
      expect(normalizeHhmm('', empty: ''), '');
      expect(ScheduleSlotItem.normalizeTime(null), '00:00');
    });

    test('colour helpers', () {
      const c = Color(0xFF4F6BFF);
      expect(colorToHex(c), '#4f6bff');
      expect(colorFromHex('#4F6BFF'), c);
      expect(colorFromHex('ff4f6bff'), c);
      expect(colorFromHex('zz'), isNull);
    });
  });

  group('Task hidden by a plan item', () {
    test('only a plan item on the same day hides a task', () async {
      SharedPreferences.setMockInitialValues({});
      final store = TasksStorageService();
      await store.init();
      await store.addScheduleSlot(
        ScheduleSlotItem(
          id: 'slot_gym_old',
          logicalDate: '2026-01-05',
          startTime: '18:00',
          endTime: '19:00',
          title: 'Gym',
          category: '',
          iconCodePoint: 0xe58b,
          colorHex: '#4f6bff',
        ),
      );
      TaskItem task(String day) => TaskItem(
            id: 'task_gym_$day',
            title: 'gym',
            logicalDate: day,
            updatedAt: DateTime(2026),
          );
      expect(store.isShadowedBySlot(task('2026-11-24')), isFalse);
      // The same title is not enough: the task is the user's own.
      expect(store.isShadowedBySlot(task('2026-01-05')), isFalse);
    });
  });

  group('Habits on a new day', () {
    test('"done today" moves to the new day without a restart', () async {
      LogicalDateHelper.clock = () => DateTime(2026, 11, 24, 12);
      SharedPreferences.setMockInitialValues({});
      final store = HabitsStorageService();
      await store.init();
      await store.saveAllHabits([
        StoredHabit(
          id: 'h_day',
          title: 'Вода',
          category: '',
          colorHex: '#4f6bff',
          iconCodePoint: 0xe838,
        ),
      ]);
      await store.toggleHabitCompletionForWeekdayIndex('h_day', 1); // Tue
      expect(
          store.activeHabits.firstWhere((h) => h.id == 'h_day').isCompletedToday,
          isTrue);

      expect(await store.refreshForNewDay(), isFalse);
      LogicalDateHelper.clock = () => DateTime(2026, 11, 25, 6);
      expect(await store.refreshForNewDay(), isTrue);
      final h = store.activeHabits.firstWhere((h) => h.id == 'h_day');
      expect(h.isCompletedToday, isFalse);
      expect(h.streakDays, 1);
    });
  });
}
