@Tags(['stress'])
library;

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The 05:00 day boundary and clock jumps (a time zone change moves the
/// local clock). CI also runs this file with other TZ values, so the local
/// zone of the process changes too.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    RecordStore.useInMemorySqliteForTest(false);
    LogicalDateHelper.clock = DateTime.now;
  });

  Future<HabitsStorageService> freshStore() async {
    SharedPreferences.setMockInitialValues({});
    RecordStore.useInMemorySqliteForTest(true);
    final s = HabitsStorageService();
    await s.init();
    await s.clearAllHabitsData();
    await s.saveAllHabits([
      StoredHabit(
        id: 'h_b',
        title: 'Boundary',
        category: '',
        colorHex: '#4f6bff',
        iconCodePoint: 1,
        frequency: 7,
        createdAt: DateTime(2026, 1, 1, 12),
      ),
    ]);
    return s;
  }

  test('every minute around 05:00 maps to the right logical day', () {
    // 03:00 .. 07:00 on each day of a year, in minute steps: 04:59 is the
    // day before, 05:00 is the new day. Includes both DST change days.
    for (var day = DateTime(2026, 1, 1);
        day.year == 2026;
        day = LogicalDateHelper.addDays(day, 1)) {
      for (var m = 3 * 60; m < 7 * 60; m += 1) {
        final t = DateTime(day.year, day.month, day.day, m ~/ 60, m % 60);
        final expected =
            m < 5 * 60 ? LogicalDateHelper.addDays(day, -1) : day;
        final got = LogicalDateHelper.getLogicalDate(t);
        expect(DateTime(got.year, got.month, got.day), expected,
            reason: 'at $t');
      }
    }
  });

  test('a tick at 04:59 goes to the day before, at 05:00 to the new day',
      () async {
    final s = await freshStore();
    LogicalDateHelper.clock = () => DateTime(2026, 12, 3, 5, 30);
    await s.toggleHabitCompletion('h_b',
        timestamp: DateTime(2026, 12, 3, 4, 59, 59));
    await s.toggleHabitCompletion('h_b',
        timestamp: DateTime(2026, 12, 3, 5, 0, 0));
    expect(s.getCompletedDateKeys('h_b'), {'2026-12-02', '2026-12-03'});
    expect(s.calculateCurrentStreak('h_b'), 2);
  });

  test('a 365-day streak survives the clock crossing 05:00 each day',
      () async {
    final s = await freshStore();
    var t = DateTime(2026, 1, 1, 12);
    for (var i = 0; i < 365; i++) {
      final at = t;
      LogicalDateHelper.clock = () => at;
      await s.toggleHabitCompletion('h_b', timestamp: at);
      // addDays gives 00:00, which is still the day before: keep noon.
      final next = LogicalDateHelper.addDays(t, 1);
      t = DateTime(next.year, next.month, next.day, 12);
    }
    expect(s.getCompletedDateKeys('h_b').length, 365);
    // 04:59 on Dec 31 is still Dec 30: the Dec 31 mark is not counted yet.
    LogicalDateHelper.clock = () => DateTime(2026, 12, 31, 4, 59);
    expect(s.calculateCurrentStreak('h_b'), 364);
    LogicalDateHelper.clock = () => DateTime(2026, 12, 31, 5, 0);
    expect(s.calculateCurrentStreak('h_b'), 365);
    // Next day after 05:00, not done yet: the streak still holds.
    LogicalDateHelper.clock = () => DateTime(2027, 1, 1, 5, 0);
    expect(s.calculateCurrentStreak('h_b'), 365);
  });

  test('a time zone change that moves the clock back over 05:00 loses no '
      'mark', () async {
    final s = await freshStore();
    // 05:30: day 3 starts, the user ticks it.
    LogicalDateHelper.clock = () => DateTime(2026, 12, 3, 5, 30);
    await s.toggleHabitCompletion('h_b');
    expect(s.getCompletedDateKeys('h_b'), contains('2026-12-03'));
    // Flying west: the clock now shows 03:30, which is still day 2.
    LogicalDateHelper.clock = () => DateTime(2026, 12, 3, 3, 30);
    expect(LogicalDateHelper.formatKey(LogicalDateHelper.currentLogicalDate()),
        '2026-12-02');
    expect(s.getCompletedDateKeys('h_b'), contains('2026-12-03'));
    // Back after 05:00: the mark and the streak are there.
    LogicalDateHelper.clock = () => DateTime(2026, 12, 3, 6, 0);
    expect(s.calculateCurrentStreak('h_b'), 1);
  });
}
