import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/core/utils/stable_hash.dart';
import 'package:daily_tracker_app/data/services/alarm_service.dart';
import 'package:daily_tracker_app/data/services/deep_work_service.dart';
import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('strict dates', () {
    test('a day that does not exist is refused', () {
      expect(LogicalDateHelper.parseStrict('2026-02-30'), isNull);
      expect(LogicalDateHelper.parseStrict('2026-13-01'), isNull);
      expect(LogicalDateHelper.parseStrict('2026-02-28'), DateTime(2026, 2, 28));
      expect(LogicalDateHelper.parseStrict('2028-02-29'), DateTime(2028, 2, 29));
      expect(LogicalDateHelper.parseStrict('nonsense'), isNull);
      expect(LogicalDateHelper.parseStrict(null), isNull);
    });

    test('a time part is kept', () {
      expect(LogicalDateHelper.parseStrict('2026-03-01T10:15:00'),
          DateTime(2026, 3, 1, 10, 15));
    });
  });

  test('times still sort inside the logical day', () {
    LogicalDateHelper.dayStartHour = 5;
    LogicalDateHelper.dayStartMinute = 0;
    final times = ['23:00', '01:00', '08:30', '05:00', '04:59', '12:00'];
    times.sort(LogicalDateHelper.compareTimes);
    expect(times, ['05:00', '08:30', '12:00', '23:00', '01:00', '04:59']);
    expect(LogicalDateHelper.clockMinutes('7:05'), 425);
    expect(LogicalDateHelper.clockMinutes('x'), 0);
  });

  test('the habit reminder keeps its set time after a moved one', () {
    // The last reminder came at 04:30 (a daylight-saving jump moved
    // 03:30); the next one is 03:30 again.
    final base = DateTime(2026, 3, 29, 4, 30);
    final next = nextHabitReminder(base, DateTime(2026, 3, 29, 5), 3 * 60 + 30);
    expect(next, DateTime(2026, 3, 30, 3, 30));
    // Days missed (the phone was off): the next one is in the future.
    final later =
        nextHabitReminder(base, DateTime(2026, 4, 2, 12), 3 * 60 + 30);
    expect(later, DateTime(2026, 4, 3, 3, 30));
  });

  test('the FNV multiply is the plain product mod 2^32', () {
    final r = Random(7);
    for (var i = 0; i < 2000; i++) {
      final h = r.nextInt(1 << 32);
      expect(fnvMul(h), (h * 0x01000193) & 0xFFFFFFFF);
    }
    // A known FNV-1a value: "a" -> 0xe40c292c.
    expect(stableHash32('a'), 0xe40c292c);
  });

  test('one settings field of a wrong type keeps the others', () async {
    SharedPreferences.setMockInitialValues({
      SettingsService.settingsKey: jsonEncode({
        'day_start_hour': 4,
        'language': 5, // wrong type
        'alarm_lead_minutes': 'ten', // wrong type
        'group_code': 'МА-61',
        'group_id': 'g1',
        'group_explicitly_selected': true,
      }),
    });
    final s = await SettingsService().getSettings();
    expect(s.dayStartHour, 4);
    expect(s.language, 'uk');
    expect(s.alarmLeadMinutes, 0);
    expect(s.groupCode, 'МА-61');
    LogicalDateHelper.dayStartHour = 5;
  });

  test('a broken XP ledger does not count the total twice', () async {
    SharedPreferences.setMockInitialValues({
      DeepWorkService.xpLedgerKey: '{broken',
      DeepWorkService.xpKey: 500,
    });
    final p = await SharedPreferences.getInstance();
    expect(DeepWorkService.readLedger(p).total, 0);
    // Before any ledger: the old total is this device's XP.
    SharedPreferences.setMockInitialValues({DeepWorkService.xpKey: 500});
    final p2 = await SharedPreferences.getInstance();
    expect(DeepWorkService.readLedger(p2).total, 500);
  });

  test('a bad pair skips only that pair, not the schedule', () {
    final lessons = KpiScheduleService().parseKpiJson({
      'scheduleFirstWeek': [
        {
          'day': 'Пн',
          'pairs': [
            {'name': 'Матаналіз', 'time': '08:30:00', 'type': 'Лек'},
            {'name': 12345, 'time': '10:25:00'}, // wrong type
          ],
        },
        {'day': 7, 'pairs': 'none'}, // wrong types
      ],
      'scheduleSecondWeek': 'oops',
    });
    expect(lessons.map((l) => l.name), contains('Матаналіз'));
  });
}
