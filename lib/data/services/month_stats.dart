import '../../core/utils/logical_date_helper.dart';
import 'habit_score.dart';
import 'habits_storage_service.dart';
import 'tasks_storage_service.dart';
import '../../core/utils/time_format.dart';

/// Numbers for one calendar month (habits, daily plan, tasks).
class MonthStats {
  final DateTime month;

  /// Habit check-ins done / possible (habit existed and the day has come).
  final int habitDone;
  final int habitPossible;

  /// Day of month -> share of habits done that day (0..1). Only past days.
  final Map<int, double> dayRate;

  /// Days with at least one habit done, and the longest run of such days.
  final int activeDays;
  final int bestRun;

  /// Daily plan items in this month and how many are done.
  final int planTotal;
  final int planDone;

  /// Tasks finished in this month.
  final int tasksDone;

  /// Check-ins and possible check-ins per weekday (index 0 = Monday).
  final List<int> weekdayDone;
  final List<int> weekdayPossible;

  /// Per-habit summary for this month, keyed by habit id.
  final Map<String, HabitMonthSummary> byHabit;

  const MonthStats({
    required this.month,
    required this.habitDone,
    required this.habitPossible,
    required this.dayRate,
    required this.activeDays,
    required this.bestRun,
    required this.planTotal,
    required this.planDone,
    required this.tasksDone,
    required this.weekdayDone,
    required this.weekdayPossible,
    this.byHabit = const {},
  });

  double get habitRate => habitPossible == 0 ? 0 : habitDone / habitPossible;
  double get planRate => planTotal == 0 ? 0 : planDone / planTotal;
  bool get isEmpty => habitPossible == 0 && planTotal == 0 && tasksDone == 0;


  /// [habitId] limits the habit numbers to one habit (plan numbers stay).
  /// [withPlan] false skips the plan and task numbers (they stay 0) for
  /// callers that show only habit numbers.
  static MonthStats compute(DateTime anyDay,
      {String? habitId, bool withPlan = true}) {
    final month = DateTime(anyDay.year, anyDay.month);
    final days = DateTime(month.year, month.month + 1, 0).day;
    final today = LogicalDateHelper.currentLogicalDate();
    final habitsSvc = HabitsStorageService();
    // Archived habits too: archiving must not change past months. They
    // count up to the day they were archived (their last change).
    final habits = habitsSvc.allHabits
        .where((h) => habitId == null || h.id == habitId)
        .toList();
    final doneKeys = {
      for (final h in habits) h.id: habitsSvc.completedDateKeysView(h.id)
    };
    final archivedFrom = <String, DateTime>{
      for (final h in habits)
        h.id: ?h.archivedFrom(today),
    };
    bool perPeriod(StoredHabit h) =>
        h.planType == 'Weekly' || h.planType == 'Monthly';

    // The totals: each habit by its own rule (HabitScore). Weekly and
    // monthly habits count per period, min(marks, N) of N.
    var total = HabitScore.zero;
    final scores = <String, HabitScore>{};
    final toDay = DateTime(month.year, month.month, days);
    for (final h in habits) {
      final score = HabitScore.of(
        repeatType: h.planType,
        frequency: h.frequency,
        activeDays: h.plannedDays,
        doneKeys: doneKeys[h.id]!,
        from: month,
        to: toDay,
        today: today,
        created: LogicalDateHelper.getLogicalDate(h.createdAt),
        archivedFrom: archivedFrom[h.id],
        pauses: h.pauseRanges,
      );
      scores[h.id] = score;
      total += score;
    }

    // Day charts (rate per day and weekday, active days, best run): a
    // weekly or monthly habit adds only its done days; its other days are
    // not misses of that day.
    var active = 0, run = 0, best = 0;
    final rate = <int, double>{};
    final wdDone = List<int>.filled(7, 0);
    final wdPossible = List<int>.filled(7, 0);
    // The logical day the habit was made. UTC in this loop: local dates need a
    // time zone lookup for each day and habit.
    DateTime utc(DateTime d) => DateTime.utc(d.year, d.month, d.day);
    final createdDay = <String, DateTime>{
      for (final h in habits)
        h.id: utc(LogicalDateHelper.getLogicalDate(h.createdAt)),
    };
    final offDay = <String, DateTime>{
      for (final e in archivedFrom.entries) e.key: utc(e.value),
    };
    final gaps = <String, List<(DateTime, DateTime)>>{
      for (final h in habits)
        if (h.pauses.isNotEmpty)
          h.id: [for (final (a, b) in h.pauseRanges) (utc(a), utc(b))],
    };
    final activeMap = <String, List<bool>>{
      for (final h in habits)
        h.id: () {
          final a = List<bool>.filled(8, false);
          for (final w in h.plannedDays) {
            if (w >= 1 && w <= 7) a[w] = true;
          }
          return a;
        }(),
    };
    final hActive = <String, int>{for (final h in habits) h.id: 0};
    final hRun = <String, int>{for (final h in habits) h.id: 0};
    final hBest = <String, int>{for (final h in habits) h.id: 0};
    final todayU = utc(today);
    for (var d = 1; d <= days; d++) {
      final day = DateTime.utc(month.year, month.month, d);
      if (day.isAfter(todayU)) break;
      final key = LogicalDateHelper.formatKey(day);
      var dayDone = 0, dayPossible = 0;
      for (final h in habits) {
        final created = createdDay[h.id]!;
        final isDone = doneKeys[h.id]!.contains(key);
        // A habit counts from its creation day (or earlier if logged before).
        if (day.isBefore(created) && !isDone) continue;
        // Days the habit is not planned for neither count nor break a run.
        if (!activeMap[h.id]![day.weekday] && !isDone) continue;
        // Today is not over: an open habit is not a miss yet.
        if (day == todayU && !isDone) continue;
        // Archived: from that day on it is not expected any more.
        final off = offDay[h.id];
        if (off != null && !day.isBefore(off) && !isDone) continue;
        if (!isDone &&
            (gaps[h.id]?.any(
                    (g) => !day.isBefore(g.$1) && day.isBefore(g.$2)) ??
                false)) {
          continue;
        }
        if (perPeriod(h) && !isDone) {
          // Reset run on uncovered misses without penalizing daily rate denominator.
          if (!habitsSvc.coveredDateKeysView(h.id).contains(key)) {
            hRun[h.id] = 0;
          }
          continue;
        }
        dayPossible++;
        if (isDone) {
          dayDone++;
          hActive[h.id] = hActive[h.id]! + 1;
          final r = hRun[h.id]! + 1;
          hRun[h.id] = r;
          if (r > hBest[h.id]!) hBest[h.id] = r;
        } else {
          hRun[h.id] = 0;
        }
      }
      wdDone[day.weekday - 1] += dayDone;
      wdPossible[day.weekday - 1] += dayPossible;
      if (dayPossible > 0) rate[d] = dayDone / dayPossible;
      if (dayDone > 0) {
        active++;
        run++;
        if (run > best) best = run;
      } else if (dayPossible > 0) {
        run = 0;
      }
    }

    final prefix = '${month.year}-${pad2(month.month)}-';
    final tasksSvc = TasksStorageService();
    var planTotal = 0;
    var planDone = 0;
    if (withPlan) {
      // Up to today, like the habits: later items are not missed yet.
      final todayKey = LogicalDateHelper.formatKey(today);
      for (final s in tasksSvc.slotsInMonth(month.year, month.month)) {
        if (s.logicalDate.compareTo(todayKey) > 0 && !s.isDone) continue;
        planTotal++;
        if (s.isDone) planDone++;
      }
    }
    final tasksDone = withPlan
        ? tasksSvc.allTasks
            .where((t) =>
                t.isCompleted &&
                (t.completedAtDate ?? t.logicalDate).startsWith(prefix))
            .length
        : 0;

    final byHabit = <String, HabitMonthSummary>{
      for (final h in habits)
        h.id: HabitMonthSummary(
          scores[h.id] ?? HabitScore.zero,
          hActive[h.id] ?? 0,
          hBest[h.id] ?? 0,
        ),
    };

    return MonthStats(
      month: month,
      habitDone: total.done,
      habitPossible: total.possible,
      dayRate: rate,
      activeDays: active,
      bestRun: best,
      planTotal: planTotal,
      planDone: planDone,
      tasksDone: tasksDone,
      weekdayDone: wdDone,
      weekdayPossible: wdPossible,
      byHabit: byHabit,
    );
  }
}

class HabitMonthSummary {
  final HabitScore score;
  final int activeDays;
  final int bestRun;
  const HabitMonthSummary(this.score, this.activeDays, this.bestRun);
}
