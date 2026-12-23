import '../../core/utils/logical_date_helper.dart';

/// Done and possible counts of one habit over a range of logical days.
/// - Daily: each planned day is done or missed; today is not a miss yet.
/// - N times a week / month: min(marks, N) of N per period. A current period
///   counts a miss only when the plan can no longer be met.
/// - A period gives no more chances than the days the habit lived in.
/// - A week belongs to the range with its Thursday (ISO).
class HabitScore {
  final int done;
  final int possible;
  const HabitScore(this.done, this.possible);

  static const zero = HabitScore(0, 0);

  HabitScore operator +(HabitScore o) =>
      HabitScore(done + o.done, possible + o.possible);

  double get rate => possible == 0 ? 0 : done / possible;

  /// [from]..[to]: logical days, both included. [created]: the logical day
  /// the habit was made. [archivedFrom]: the first day it is not expected
  /// any more (null: not archived). [doneKeys]: 'yyyy-MM-dd' of done days.
  /// [pauses]: earlier stays in the archive (end not included).
  static HabitScore of({
    required String repeatType,
    required int frequency,
    required List<int> activeDays,
    required Set<String> doneKeys,
    required DateTime from,
    required DateTime to,
    required DateTime today,
    required DateTime created,
    DateTime? archivedFrom,
    List<(DateTime, DateTime)> pauses = const [],
  }) {
    final f = _dayNum(from), t = _dayNum(to), now = _dayNum(today);
    final made = _dayNum(created);
    final off = archivedFrom == null ? null : _dayNum(archivedFrom);
    final active = List<bool>.filled(8, false);
    for (final w in activeDays) {
      if (w >= 1 && w <= 7) active[w] = true;
    }
    bool isDone(int dn) => doneKeys.contains(_keyOfDayNumber(dn));
    final gaps = [for (final (a, b) in pauses) (_dayNum(a), _dayNum(b))];
    bool lives(int dn) =>
        dn >= made &&
        (off == null || dn < off) &&
        active[_weekdayOfDayNumber(dn)] &&
        !gaps.any((g) => dn >= g.$1 && dn < g.$2);

    if (repeatType != 'Weekly' && repeatType != 'Monthly') {
      var done = 0, possible = 0;
      final end = t < now ? t : now;
      for (var dn = f; dn <= end; dn++) {
        final yes = isDone(dn);
        // A mark always counts (also one before the habit was made).
        if (!yes && (!lives(dn) || dn == now)) continue;
        possible++;
        if (yes) done++;
      }
      return HabitScore(done, possible);
    }

    final n = frequency < 1 ? 1 : frequency;
    final periods = <(int, int)>[];
    if (repeatType == 'Weekly') {
      // Mondays whose Thursday is in the range.
      final fWd = _weekdayOfDayNumber(f);
      var monday = f - (fWd - 1);
      if (monday + 3 < f) {
        monday += 7;
      }
      for (; monday + 3 <= t; monday += 7) {
        periods.add((monday, monday + 6));
      }
    } else {
      // Months whose first day is in the range.
      final tDate = DateTime.utc(to.year, to.month, to.day);
      for (var m = from.day == 1
              ? DateTime.utc(from.year, from.month)
              : DateTime.utc(from.year, from.month + 1);
          !m.isAfter(tDate);
          m = DateTime.utc(m.year, m.month + 1)) {
        final startDn = _dayNum(m);
        final endDn = _dayNum(DateTime.utc(m.year, m.month + 1, 0));
        periods.add((startDn, endDn));
      }
    }

    var done = 0, possible = 0;
    for (final (start, end) in periods) {
      if (start > now) continue; // not begun yet
      var marks = 0, chances = 0, left = 0;
      for (var dn = start; dn <= end; dn++) {
        final yes = dn <= now && isDone(dn);
        if (yes) marks++;
        if (lives(dn)) {
          chances++;
          // Days still to come (today too while it is not marked).
          if (dn >= now && !yes) left++;
        }
      }
      final got = marks < n ? marks : n;
      var goal = chances < n ? chances : n;
      if (got > goal) goal = got;
      if (goal == 0) continue;
      // Not over: only what can no longer be made up is missed.
      final missed = end < now
          ? goal - got
          : (goal - got - left).clamp(0, goal);
      done += got;
      possible += got + missed;
    }
    return HabitScore(done, possible);
  }

  static int _dayNum(DateTime d) =>
      DateTime.utc(d.year, d.month, d.day).millisecondsSinceEpoch ~/
      Duration.millisecondsPerDay;

  static int _weekdayOfDayNumber(int n) => (n + 3) % 7 + 1;

  static String _keyOfDayNumber(int n) => LogicalDateHelper.formatKey(
        DateTime.fromMillisecondsSinceEpoch(
          n * Duration.millisecondsPerDay,
          isUtc: true,
        ),
      );
}
