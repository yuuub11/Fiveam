import 'dart:convert';

import 'package:daily_tracker_app/core/utils/canonical_json.dart';
import 'package:daily_tracker_app/core/utils/color_hex.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/core/utils/stable_hash.dart';
import 'package:daily_tracker_app/data/services/alarm_service.dart';
import 'package:daily_tracker_app/core/utils/time_format.dart';
import 'package:daily_tracker_app/data/services/backup_service.dart';
import 'package:daily_tracker_app/data/services/cloud_kv_service.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/data/services/ui_prefs_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => LogicalDateHelper.clock = () => DateTime(2026, 11, 11, 12));
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  group('core utils', () {
    test('time helpers', () {
      expect(normalizeHhmm('08:30:00'), '08:30');
      expect(hhmmFromMinutes(-5), '23:55');
      expect(TasksStorageService.addMinutesToTime('00:10', -30), '23:40');
      expect(TasksStorageService.addMinutesToTime('23:50', 30), '00:20');
    });

    test('colorFromHex takes hex digits only', () {
      expect(colorFromHex('-12345'), isNull);
      expect(colorFromHex('#4F6BFF'), isNotNull);
    });

    test('canonicalJson keeps values of non-text keys', () {
      expect(jsonEncode(canonicalJson({2: 'b', 1: 'a'})), '{"1":"a","2":"b"}');
    });

    test('formatKey: ASCII digits, zero padded', () {
      expect(LogicalDateHelper.formatKey(DateTime(2026, 3, 7)), '2026-03-07');
    });

    test('bestStreakOf ignores a broken year-1 date (no long loop)', () {
      final n = HabitsStorageService.bestStreakOf(
          {'0001-01-01', '2026-11-10', '2026-11-11'},
          const [1, 2, 3, 4, 5, 6, 7],
          DateTime(2026, 11, 11));
      expect(n, 2);
    });

    test('new plan items get alarm ids below the reserved ranges', () {
      // The wide plan range (audit 2026-12-04) ends before the deadline
      // ranges start.
      for (var i = 0; i < 10000; i++) {
        final id = slotAlarmId('slot_$i');
        expect(id,
            inInclusiveRange(slotAlarmIdBase, slotAlarmIdBase + slotAlarmIdSpan - 1));
        expect(id, lessThan(AlarmService.planDeadlineIdBase));
      }
      expect(stableHash32('abc'), stableHash32('abc'));
    });
  });

  group('cloud settings merge', () {
    test('a field removed on one side stays removed (no null)', () {
      final base = {'ui': {'a': 1, 'b': 2}};
      final local = {'ui': {'a': 1}}; // b reset here
      final remote = {'ui': {'a': 1, 'b': 2, 'c': 3}}; // c added there
      final m = CloudKvService.merge3ForTest(base, local, remote) as Map;
      final ui = m['ui'] as Map;
      expect(ui.containsKey('b'), isFalse);
      expect(ui['c'], 3);
      expect(ui.values.contains(null), isFalse);
    });
  });

  test('class links from two devices are both kept (per-link merge)', () {
    final base = {'kpi_links': {'a': 'https://zoom.us/j/1'}};
    final local = {
      'kpi_links': {'a': 'https://zoom.us/j/1', 'b': 'https://zoom.us/j/2'}
    };
    final remote = {
      'kpi_links': {'a': 'https://zoom.us/j/1', 'c': 'https://zoom.us/j/3'}
    };
    final m = CloudKvService.merge3ForTest(base, local, remote) as Map;
    expect((m['kpi_links'] as Map).keys.toSet(), {'a', 'b', 'c'});
  });

  group('backup', () {
    test('device-only keys are not backed up', () {
      for (final k in [
        'cloud_kv_base_settings_v1',
        'exact_alarm_permission_asked_v1',
        'google_calendar_token_good_v1',
        'exam_calendar_event_ids_v1',
        'habit_calendar_event_ids_v1',
        'cloud_settings_sync_v1',
        'remembered_google_accounts_list',
        'app_user_daily_tasks_v2_backup',
      ]) {
        expect(BackupService.isBackedUpKey(k), isFalse, reason: k);
      }
      expect(BackupService.isBackedUpKey('app_user_daily_tasks_v2'), isTrue);
    });

    test('habits are not wiped when the one-time flag is missing', () async {
      final habit = StoredHabit(
          id: 'h1',
          title: 'Read',
          category: 'Study',
          colorHex: '#4F6BFF',
          iconCodePoint: 0xe58b);
      SharedPreferences.setMockInitialValues({
        // Restored data, no clean_slate_habits_reset_v4 flag.
        'app_user_habits_v3': jsonEncode([habit.toMap()]),
      });
      await HabitsStorageService().reloadFromStorage();
      expect(HabitsStorageService().allHabits.map((h) => h.id), contains('h1'));
    });
  });

  group('personalization', () {
    test('a value of the wrong type does not break init()', () async {
      SharedPreferences.setMockInitialValues({
        'ui_quiet_on_v1': 'true', // a string where a bool is expected
        'ui_day_goal_pct_v1': '80',
      });
      await UiPrefsService().init();
      expect(UiPrefsService().quietOn, isFalse); // the default (off)
    });
  });
}
