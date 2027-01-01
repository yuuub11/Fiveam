import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/habit_score.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/month_stats.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

(int, int) pair(HabitScore s) => (s.done, s.possible);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final habits = HabitsStorageService();
  final tasks = TasksStorageService();
  final month = DateTime(2026, 11);

  StoredHabit habit(String id, String type, int frequency,
          {DateTime? made, List<int> days = const [1, 2, 3, 4, 5, 6, 7]}) =>
      StoredHabit(
        id: id,
        title: id,
        category: '',
        colorHex: '#4F6BFF',
        iconCodePoint: 0,
        repeatType: type,
        frequency: frequency,
        activeDays: days,
        createdAt: made ?? DateTime(2026, 11, 1, 12),
      );

  Future<void> mark(String id, List<int> days) async {
    for (final d in days) {
      await habits.toggleHabitCompletion(id,
          timestamp: DateTime(2026, 11, d, 12));
    }
  }

  void at(DateTime t) => LogicalDateHelper.clock = () => t;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    at(DateTime(2026, 11, 10, 4, 59));
    await habits.clearAllHabitsData();
    await tasks.clearAll();
  });
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  test('every number of a month with a daily and a weekly habit', () async {
    await habits.addHabit(habit('daily', 'Daily', 7));
    await habits.addHabit(habit('weekly', 'Weekly', 3));
    await mark('daily', [1, 2, 3, 5]);
    await mark('weekly', [2, 3]);
    ScheduleSlotItem slot(String id, String day, bool done) => ScheduleSlotItem(
          id: id,
          logicalDate: day,
          startTime: '10:00',
          endTime: '11:00',
          title: id,
          category: '',
          iconCodePoint: 0,
          colorHex: '#4F6BFF',
          isDone: done,
        );
    await tasks.applyRemoteSlots([
      slot('a', '2026-11-02', true),
      slot('b', '2026-11-03', false),
      slot('later', '2026-11-20', false),
      slot('other month', '2026-10-31', true),
    ]);
    TaskItem task(String id, String day, bool done) => TaskItem(
          id: id,
          title: id,
          logicalDate: day,
          isCompleted: done,
          completedAtDate: done ? day : null,
          updatedAt: DateTime(2026, 11, 9),
        );
    await tasks.applyRemoteTasks([
      task('t1', '2026-11-09', true),
      task('t2', '2026-11-09', false),
      task('t3', '2026-10-31', true),
    ]);

    final s = MonthStats.compute(month);
    expect(pair(s.byHabit['daily']!.score), (4, 8));
    expect(pair(s.byHabit['weekly']!.score), (2, 3));
    expect((s.habitDone, s.habitPossible), (6, 11));
    expect(s.dayRate, {1: 1.0, 2: 1.0, 3: 1.0, 4: 0.0, 5: 1.0, 6: 0.0, 7: 0.0, 8: 0.0});
    expect((s.activeDays, s.bestRun), (4, 3));
    expect(s.weekdayDone, [2, 2, 0, 1, 0, 0, 1]);
    expect(s.weekdayPossible, [2, 2, 2, 2, 2, 2, 4]);
    expect((s.planTotal, s.planDone, s.tasksDone), (2, 1, 1));
    expect(s.isEmpty, isFalse);

    at(DateTime(2026, 11, 10, 5));
    final next = MonthStats.compute(month);
    expect(pair(next.byHabit['daily']!.score), (4, 9));
    expect(next.dayRate[9], 0.0);
    expect(next.dayRate.containsKey(10), isFalse);

    final one = MonthStats.compute(month, habitId: 'daily', withPlan: false);
    expect((one.habitDone, one.habitPossible, one.planTotal), (4, 9, 0));
    expect(MonthStats.compute(DateTime(2027, 3)).isEmpty, isTrue);
  });

  test('a weekly habit: free days of a met week are not missed', () async {
    at(DateTime(2026, 11, 30, 12));
    await habits.addHabit(habit('w', 'Weekly', 2, made: DateTime(2026, 11, 2, 12)));
    await mark('w', [2, 4, 9, 11, 16]);
    for (final id in [null, 'w']) {
      final s = MonthStats.compute(month, habitId: id, withPlan: false);
      expect(s.weekdayDone, [3, 0, 2, 0, 0, 0, 0]);
      expect(s.weekdayPossible, [4, 2, 4, 2, 2, 2, 2]);
      expect(s.activeDays, 5);
      expect(s.bestRun, 5);
    }
  });

  test('marks with missed weeks between them are not one run', () async {
    at(DateTime(2026, 11, 30, 12));
    await habits.addHabit(habit('w', 'Weekly', 3, made: DateTime(2026, 11, 2, 12)));
    await mark('w', [3, 11, 19]);
    expect(MonthStats.compute(month, withPlan: false).bestRun, 1);
  });

  test('a habit made at 04:59 belongs to the day before', () async {
    await habits
        .addHabit(habit('night', 'Daily', 7, made: DateTime(2026, 11, 5, 4, 59)));
    await habits
        .addHabit(habit('morning', 'Daily', 7, made: DateTime(2026, 11, 5, 5)));
    final s = MonthStats.compute(month);
    expect(s.byHabit['night']!.score.possible, 5);
    expect(s.byHabit['morning']!.score.possible, 4);
  });

  test('an archived habit counts up to its last day', () async {
    await habits.addHabit(habit('h', 'Daily', 7));
    await mark('h', [1, 2]);
    at(DateTime(2026, 11, 5, 12));
    await habits.archiveHabit('h', true);
    at(DateTime(2026, 11, 20, 12));
    expect(
        pair(MonthStats.compute(month).byHabit['h']!.score), (2, 4));
  });

  group('HabitScore', () {
    (int, int) score(
      String type,
      int n,
      Set<String> done, {
      DateTime? from,
      DateTime? to,
      DateTime? today,
      DateTime? made,
      DateTime? off,
      List<int> days = const [1, 2, 3, 4, 5, 6, 7],
    }) =>
        pair(HabitScore.of(
          repeatType: type,
          frequency: n,
          activeDays: days,
          doneKeys: done,
          from: from ?? DateTime(2026, 11),
          to: to ?? DateTime(2026, 11, 30),
          today: today ?? DateTime(2027, 2),
          created: made ?? DateTime(2026),
          archivedFrom: off,
        ));

    test('a week belongs to the month of its Thursday', () {
      const done = {'2026-11-30'};
      expect(score('Weekly', 1, done).$1, 0);
      expect(
          score('Weekly', 1, done,
                  from: DateTime(2026, 12), to: DateTime(2026, 12, 31))
              .$1,
          1);
    });

    test('a year ends: one monthly goal per month', () {
      expect(
          score('Monthly', 2, {'2026-12-31', '2027-01-01', '2027-01-02'},
              from: DateTime(2026, 12), to: DateTime(2027, 1, 31)),
          (3, 4));
    });

    test('marks over the goal do not count', () {
      expect(
          score('Weekly', 2, {
            '2026-11-02', '2026-11-03', '2026-11-04',
          }, to: DateTime(2026, 11, 8)),
          (2, 2));
    });

    test('chosen days, a goal below 1 and an archive in the middle', () {
      expect(score('Daily', 1, {'2026-11-02'}, days: [1]),
          (1, 5));
      expect(
          score('Daily', 1, {'2026-11-02'}, days: [1], off: DateTime(2026, 11, 16)),
          (1, 2));
      expect(score('Weekly', 0, const {}, to: DateTime(2026, 11, 8)),
          (0, 1));
    });
  });
}
