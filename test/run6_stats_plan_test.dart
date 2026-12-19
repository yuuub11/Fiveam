import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/habit_score.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';
import 'package:daily_tracker_app/data/services/sync_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/presentation/screens/daily_tasks_screen.dart'
    show reorderedFullList;

const _all = [1, 2, 3, 4, 5, 6, 7];

HabitScore _score(
  String type,
  int n,
  List<String> done, {
  required DateTime from,
  required DateTime to,
  required DateTime today,
  DateTime? created,
  DateTime? archivedFrom,
}) => HabitScore.of(
  repeatType: type,
  frequency: n,
  activeDays: _all,
  doneKeys: done.toSet(),
  from: from,
  to: to,
  today: today,
  created: created ?? DateTime(2026, 1, 1),
  archivedFrom: archivedFrom,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('habit score per period: min(marks, N) of N', () {
    // Mon 16 .. Sun 22 Nov 2026.
    final mon = DateTime(2026, 11, 16), sun = DateTime(2026, 11, 22);
    final later = DateTime(2026, 12, 2);

    test('3 a week, ticked Wed..Fri: the week is 100 %', () {
      final s = _score(
        'Weekly',
        3,
        ['2026-11-18', '2026-11-19', '2026-11-20'],
        from: mon,
        to: sun,
        today: later,
      );
      expect((s.done, s.possible), (3, 3));
    });

    test('more marks than N are still 100 %, fewer count as they are', () {
      final more = _score(
        'Weekly',
        3,
        ['2026-11-16', '2026-11-17', '2026-11-18', '2026-11-19'],
        from: mon,
        to: sun,
        today: later,
      );
      expect((more.done, more.possible), (3, 3));
      final one = _score(
        'Weekly',
        3,
        ['2026-11-16'],
        from: mon,
        to: sun,
        today: later,
      );
      expect((one.done, one.possible), (1, 3));
    });

    test('4 a month, ticked 20..23 Nov: November is 100 %', () {
      final s = _score(
        'Monthly',
        4,
        ['2026-11-20', '2026-11-21', '2026-11-22', '2026-11-23'],
        from: DateTime(2026, 11, 1),
        to: DateTime(2026, 11, 30),
        today: later,
      );
      expect((s.done, s.possible), (4, 4));
    });

    test('a week not over misses only what can no longer be made', () {
      // Wednesday, nothing yet: 5 days left for 3 marks.
      final wed = _score(
        'Weekly',
        3,
        [],
        from: mon,
        to: sun,
        today: DateTime(2026, 11, 18),
      );
      expect((wed.done, wed.possible), (0, 0));
      // Saturday, nothing yet: 2 days left for 3 marks, 1 is lost.
      final sat = _score(
        'Weekly',
        3,
        [],
        from: mon,
        to: sun,
        today: DateTime(2026, 11, 21),
      );
      expect((sat.done, sat.possible), (0, 1));
    });

    test('a habit made on Saturday has 2 chances that week, not 3', () {
      final s = _score(
        'Weekly',
        3,
        [],
        from: mon,
        to: sun,
        today: later,
        created: DateTime(2026, 11, 21),
      );
      expect((s.done, s.possible), (0, 2));
    });

    test('daily: an open today is not a miss', () {
      final s = _score(
        'Daily',
        1,
        ['2026-11-16', '2026-11-17'],
        from: mon,
        to: sun,
        today: DateTime(2026, 11, 18),
      );
      expect((s.done, s.possible), (2, 2));
    });

    test('a week across two months counts in the month of its Thursday', () {
      // Mon 30 Nov .. Sun 6 Dec 2026: Thursday is 3 Dec.
      final done = ['2026-11-30', '2026-12-01'];
      final nov = _score(
        'Weekly',
        2,
        done,
        from: DateTime(2026, 11, 1),
        to: DateTime(2026, 11, 30),
        today: DateTime(2026, 12, 20),
        created: DateTime(2026, 11, 30),
      );
      final dec = _score(
        'Weekly',
        2,
        done,
        from: DateTime(2026, 12, 1),
        to: DateTime(2026, 12, 31),
        today: DateTime(2026, 12, 20),
        created: DateTime(2026, 11, 30),
      );
      expect(nov.possible, 0);
      expect((dec.done >= 2), isTrue);
    });

    test('archived: no misses from the archive day on', () {
      final s = _score(
        'Daily',
        1,
        ['2026-11-16'],
        from: mon,
        to: sun,
        today: later,
        archivedFrom: DateTime(2026, 11, 17),
      );
      expect((s.done, s.possible), (1, 1));
    });
  });

  group('archivedOn', () {
    test('kept through a rename; dropped when not archived', () {
      final h = StoredHabit(
        id: 'h1',
        title: 'Read',
        category: 'Study',
        colorHex: '#000000',
        iconCodePoint: 1,
        isArchived: true,
        archivedOn: '2026-10-05',
        updatedAt: DateTime(2026, 12, 1),
      );
      final renamed = StoredHabit.fromMap(
        h.copyWith(title: 'Read more').toMap(),
      );
      expect(
        renamed.archivedFrom(DateTime(2026, 12, 6)),
        DateTime(2026, 10, 5),
      );
      final back = StoredHabit.fromMap(
        h.copyWith(isArchived: false, clearArchivedOn: true).toMap(),
      );
      expect(back.archivedOn, isNull);
      expect(back.archivedFrom(DateTime(2026, 12, 6)), isNull);
    });

    test('old data without the field falls back to the last change', () {
      final h = StoredHabit(
        id: 'h2',
        title: 'Run',
        category: 'Health',
        colorHex: '#000000',
        iconCodePoint: 1,
        isArchived: true,
        updatedAt: DateTime(2026, 9, 3, 12),
      );
      expect(h.archivedFrom(DateTime(2026, 12, 6)), DateTime(2026, 9, 3));
    });
  });

  test('semester weeks never repeat week 1 twice in a row', () {
    expect(KpiScheduleService.semesterWeekNumber(DateTime(2026, 2, 2)), 2);
    expect(KpiScheduleService.semesterWeekNumber(DateTime(2026, 2, 9)), 1);
    expect(KpiScheduleService.semesterWeekNumber(DateTime(2026, 2, 16)), 2);
    for (
      var d = DateTime(2026, 1, 5);
      d.isBefore(DateTime(2026, 12, 28));
      d = LogicalDateHelper.addDays(d, 7)
    ) {
      final a = KpiScheduleService.semesterWeekNumber(d);
      final b = KpiScheduleService.semesterWeekNumber(
        LogicalDateHelper.addDays(d, 7),
      );
      // A repeat only where one semester's count meets the next one's (the
      // winter and summer breaks), never inside a semester.
      if (a == b) {
        expect(LogicalDateHelper.addDays(d, 7).month, anyOf(2, 8, 9),
            reason: '$d');
      }
    }
  });

  test('a drag in search results keeps hidden tasks in their places', () {
    // Search shows b and d; d is dragged above b.
    final order = reorderedFullList(
      full: ['a', 'b', 'c', 'd', 'e'],
      shown: ['b', 'd'],
      from: 1,
      to: 0,
    );
    expect(order, ['a', 'd', 'b', 'c', 'e']);
    // Dragged to the end of the shown list: right after its new neighbour.
    expect(
      reorderedFullList(
        full: ['a', 'b', 'c', 'd', 'e'],
        shown: ['b', 'd'],
        from: 0,
        to: 1,
      ),
      ['a', 'c', 'd', 'b', 'e'],
    );
  });

  group('plan item series', () {
    ScheduleSlotItem slot(String id, {String? series}) => ScheduleSlotItem(
      id: id,
      logicalDate: '2026-11-17',
      startTime: '10:00',
      endTime: '11:00',
      title: 'Gym',
      category: 'Sport',
      iconCodePoint: 1,
      colorHex: '#000000',
      seriesId: series,
    );

    test('an old series item gets its series from the id', () {
      final s = ScheduleSlotItem.fromMap(
        slot('slot_123_456').toMap()..remove('seriesId'),
      );
      expect(s.seriesId, '123');
    });

    test('an item taken out of an old series stays out', () {
      final out = slot(
        'slot_123_456',
        series: '123',
      ).copyWith(clearSeries: true);
      expect(ScheduleSlotItem.fromMap(out.toMap()).seriesId, isNull);
    });

    test('the same item from two devices keeps the smaller id', () async {
      SharedPreferences.setMockInitialValues({});
      SyncService().resetTombstonesForTest();
      LogicalDateHelper.clock = () => DateTime(2026, 11, 17, 12);
      addTearDown(() => LogicalDateHelper.clock = DateTime.now);
      final store = TasksStorageService();
      await store.init();
      await store.applyRemoteSlots([slot('s_b'), slot('s_a'), slot('s_c')]);
      final ids = store.allSlots
          .where((s) => s.title == 'Gym')
          .map((s) => s.id)
          .toList();
      expect(ids, ['s_a']);
    });
  });
}
