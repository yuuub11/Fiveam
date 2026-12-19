import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/core/utils/year_bits.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Longevity plan, session 2: dates the app will meet in the next years
/// (2026 to 2031): leap day 2028-02-29, year ends at the 05:00 day start,
/// and the habit year bits of every year.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  final first = DateTime(2026, 1, 1);
  final last = DateTime(2031, 12, 31);
  final everyDay = [
    for (var d = first;
        !d.isAfter(last);
        d = LogicalDateHelper.addDays(d, 1))
      d,
  ];

  test('every day of 2026-2031: key, strict parse, next day, day start', () {
    expect(everyDay.length, 365 * 6 + 1); // 2028 is a leap year
    for (var i = 0; i < everyDay.length; i++) {
      final d = everyDay[i];
      final key = LogicalDateHelper.formatKey(d);
      expect(LogicalDateHelper.parseStrict(key), d, reason: key);
      if (i > 0) {
        expect(LogicalDateHelper.daysBetween(everyDay[i - 1], d), 1,
            reason: key);
      }
      // 04:59 still belongs to the day before, 05:00 starts this day.
      expect(
          LogicalDateHelper.getLogicalDate(
              DateTime(d.year, d.month, d.day, 4, 59)),
          LogicalDateHelper.addDays(d, -1),
          reason: '$key 04:59');
      expect(
          LogicalDateHelper.getLogicalDate(
              DateTime(d.year, d.month, d.day, 5)),
          d,
          reason: '$key 05:00');
    }
  });

  test('leap day 2028-02-29 exists; 29 February of other years does not', () {
    expect(LogicalDateHelper.parseStrict('2028-02-29'), DateTime(2028, 2, 29));
    for (final y in [2026, 2027, 2029, 2030, 2031]) {
      expect(LogicalDateHelper.parseStrict('$y-02-29'), isNull, reason: '$y');
    }
    expect(LogicalDateHelper.addDays(DateTime(2028, 2, 28), 1),
        DateTime(2028, 2, 29));
    expect(LogicalDateHelper.addDays(DateTime(2028, 2, 29), 1),
        DateTime(2028, 3, 1));
  });

  test('New Year night: before 05:00 it is still 31 December', () {
    for (final y in [2027, 2028, 2029, 2030, 2031]) {
      LogicalDateHelper.clock = () => DateTime(y, 1, 1, 4, 59);
      expect(LogicalDateHelper.currentLogicalDate(), DateTime(y - 1, 12, 31));
      LogicalDateHelper.clock = () => DateTime(y, 1, 1, 5);
      expect(LogicalDateHelper.currentLogicalDate(), DateTime(y, 1, 1));
    }
  });

  test('habit year bits: every day of every year 2026-2031', () {
    for (var y = 2026; y <= 2031; y++) {
      final keys = [
        for (final d in everyDay)
          if (d.year == y) LogicalDateHelper.formatKey(d),
      ];
      expect(keys.length, YearBits.isLeap(y) ? 366 : 365, reason: '$y');
      final bits = YearBits.fromDays(y, keys);
      expect(YearBits.days(y, bits), keys, reason: '$y');
      expect(YearBits.decode(YearBits.encode(bits)), bits, reason: '$y');
      expect(YearBits.indexOfKey('$y-12-31', y), keys.length - 1);
      // A key of another year is not mixed in.
      expect(YearBits.indexOfKey('${y + 1}-01-01', y), isNull);
    }
  });

  group('streaks across the leap day and the year end', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      RecordStore.useInMemorySqliteForTest(true);
    });
    tearDown(() => RecordStore.useInMemorySqliteForTest(false));

    Future<int> streakOf(DateTime from, DateTime to) async {
      final store = HabitsStorageService();
      await store.init();
      await store.clearAllHabitsData();
      await store.saveAllHabits([
        StoredHabit(
          id: 'daily',
          title: 'Daily',
          category: '',
          colorHex: '#4f6bff',
          iconCodePoint: 1,
          frequency: 7,
          createdAt: LogicalDateHelper.addDays(from, -30),
        ),
      ]);
      await store.saveAllLogs([
        for (var d = from;
            !d.isAfter(to);
            d = LogicalDateHelper.addDays(d, 1))
          HabitLogRecord(
            id: 'daily_${LogicalDateHelper.formatKey(d)}',
            habitId: 'daily',
            logicalDate: LogicalDateHelper.formatKey(d),
          ),
      ]);
      return store.calculateCurrentStreak('daily');
    }

    test('20 Feb to 5 Mar 2028 (29 February inside): 15 days', () async {
      LogicalDateHelper.clock = () => DateTime(2028, 3, 5, 12);
      expect(await streakOf(DateTime(2028, 2, 20), DateTime(2028, 3, 5)), 15);
    });

    test('20 Dec 2029 to 5 Jan 2030, checked at 04:30 on 6 Jan: 17 days',
        () async {
      // 04:30 on 6 January is still the logical day of 5 January.
      LogicalDateHelper.clock = () => DateTime(2030, 1, 6, 4, 30);
      expect(
          await streakOf(DateTime(2029, 12, 20), DateTime(2030, 1, 5)), 17);
    });
  });

  group('2032-2036 leap years & KPI semester parity', () {
    test('leap days 2032-02-29 and 2036-02-29 work in YearBits and LogicalDateHelper', () {
      for (final y in [2032, 2036]) {
        expect(YearBits.isLeap(y), isTrue, reason: '$y');
        expect(LogicalDateHelper.parseStrict('$y-02-29'), DateTime(y, 2, 29));
        expect(LogicalDateHelper.addDays(DateTime(y, 2, 28), 1),
            DateTime(y, 2, 29));
        expect(LogicalDateHelper.addDays(DateTime(y, 2, 29), 1),
            DateTime(y, 3, 1));
        expect(YearBits.indexOfKey('$y-12-31', y), 365);
      }
      for (final y in [2033, 2034, 2035]) {
        expect(YearBits.isLeap(y), isFalse, reason: '$y');
        expect(LogicalDateHelper.parseStrict('$y-02-29'), isNull, reason: '$y');
        expect(YearBits.indexOfKey('$y-12-31', y), 364);
      }
    });

    test('semesterWeekNumber never flips parity mid-week across 2026-2036', () {
      var d = DateTime(2026, 1, 5); // Monday
      final end = DateTime(2036, 12, 28);
      while (!d.isAfter(end)) {
        final mon = KpiScheduleService.semesterWeekNumber(d);
        for (var offset = 1; offset < 7; offset++) {
          final day = LogicalDateHelper.addDays(d, offset);
          expect(
            KpiScheduleService.semesterWeekNumber(day),
            mon,
            reason: 'mid-week flip at $day (Monday $d)',
          );
        }
        d = LogicalDateHelper.addDays(d, 7);
      }
    });
  });
}
