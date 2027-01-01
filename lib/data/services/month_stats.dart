import 'dart:math' as math;
import '../../core/utils/logical_date_helper.dart';
import 'habit_score.dart';
import 'habits_storage_service.dart';
import 'tasks_storage_service.dart';
import '../../core/utils/time_format.dart';

class MonthStats {
  final DateTime month;

  final int habitDone;
  final int habitPossible;

  final Map<int, double> dayRate;

  final int activeDays;
  final int bestRun;

  final int planTotal;
  final int planDone;

  final int tasksDone;

  final List<int> weekdayDone;
  final List<int> weekdayPossible;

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


  static MonthStats compute(DateTime anyDay,
      {String? habitId, bool withPlan = true}) {
    final month = DateTime(anyDay.year, anyDay.month);
    final days = DateTime(month.year, month.month + 1, 0).day;
    final today = LogicalDateHelper.currentLogicalDate();
    final habitsSvc = HabitsStorageService();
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

    var active = 0, run = 0, best = 0;
    final rate = <int, double>{};
    final wdDone = List<int>.filled(7, 0);
    final wdPossible = List<int>.filled(7, 0);
    DateTime utc(DateTime d) => DateTime.utc(d.year, d.month, d.day);
    final todayU = utc(today);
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
    final covered = {
      for (final h in habits)
        if (perPeriod(h)) h.id: habitsSvc.coveredDateKeysView(h.id),
    };
    bool periodOver(StoredHabit h, DateTime day) {
      final last = h.planType == 'Monthly'
          ? DateTime.utc(day.year, day.month + 1, 0)
          : DateTime.utc(day.year, day.month, day.day + 7 - day.weekday);
      return last.isBefore(todayU);
    }

    final hActive = <String, int>{for (final h in habits) h.id: 0};
    for (var d = 1; d <= days; d++) {
      final day = DateTime.utc(month.year, month.month, d);
      if (day.isAfter(todayU)) break;
      final key = LogicalDateHelper.formatKey(day);
      var dayDone = 0, dayPossible = 0, dayMissed = 0;
      for (final h in habits) {
        final created = createdDay[h.id]!;
        final isDone = doneKeys[h.id]!.contains(key);
        if (day.isBefore(created) && !isDone) continue;
        if (!activeMap[h.id]![day.weekday] && !isDone) continue;
        if (day == todayU && !isDone) continue;
        final off = offDay[h.id];
        if (off != null && !day.isBefore(off) && !isDone) continue;
        if (!isDone &&
            (gaps[h.id]?.any(
                    (g) => !day.isBefore(g.$1) && day.isBefore(g.$2)) ??
                false)) {
          continue;
        }
        if (perPeriod(h) && !isDone) {
          if (periodOver(h, day) && !covered[h.id]!.contains(key)) dayMissed++;
          continue;
        }
        dayPossible++;
        if (isDone) {
          dayDone++;
          hActive[h.id] = hActive[h.id]! + 1;
        }
      }
      wdDone[day.weekday - 1] += dayDone;
      wdPossible[day.weekday - 1] += dayPossible + dayMissed;
      if (dayPossible > 0) rate[d] = dayDone / dayPossible;
      if (dayDone > 0) {
        active++;
        run++;
        if (run > best) best = run;
      } else if (dayPossible + dayMissed > 0) {
        run = 0;
      }
    }

    final tasksSvc = TasksStorageService();
    var planTotal = 0;
    var planDone = 0;
    if (withPlan) {
      final todayKey = LogicalDateHelper.formatKey(today);
      for (final s in tasksSvc.slotsInMonth(month.year, month.month)) {
        if (s.logicalDate.compareTo(todayKey) >= 0 && !s.isDone) continue;
        planTotal++;
        if (s.isDone) planDone++;
      }
    }
    final tasksDone = withPlan
        ? tasksSvc.doneInMonth('${month.year}-${pad2(month.month)}')
        : 0;

    final byHabit = <String, HabitMonthSummary>{
      for (final h in habits)
        h.id: HabitMonthSummary(
          scores[h.id] ?? HabitScore.zero,
          hActive[h.id] ?? 0,
          habitsSvc.bestStreakInMonth(h.id, month),
        ),
    };

    return MonthStats(
      month: month,
      habitDone: total.done,
      habitPossible: total.possible,
      dayRate: rate,
      activeDays: active,
      bestRun: habitId != null
          ? byHabit[habitId]?.bestRun ?? 0
          : [
              best,
              for (final h in habits)
                if (perPeriod(h)) byHabit[h.id]!.bestRun,
            ].reduce(math.max),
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
