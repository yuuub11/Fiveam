import '../../data/services/ui_prefs_service.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import '../../core/localization/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/logical_date_helper.dart';
import '../../data/services/habit_score.dart';
import '../../data/services/habits_storage_service.dart';
import '../widgets/df_ui.dart';
import '../widgets/study_os_svg_icons.dart';
import '../widgets/habit_look.dart';
import '../../core/localization/date_names.dart';
import '../../core/utils/time_format.dart';

const _ukMonths = DateNames.ukMonths;
const _enMonths = DateNames.enMonths;
const _ukShort = DateNames.ukMonthsShort;
const _enShort = DateNames.enMonthsShort;
const _ukWd = DateNames.ukWeekdays;
const _enWd = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];


/// A column of the habit grid: its month and one key per weekday row (null:
/// a day of another month, '': a future day).
class _GridColumn {
  const _GridColumn(this.month, this.keys);
  final int month;
  final List<String?> keys;
}
DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

/// "Щодня", "5 разів на тиждень" ...
String habitFrequencyText(StoredHabit h) {
  if (!h.repeatEnabled) return tr('Без розкладу', 'No schedule');
  switch (h.repeatType) {
    case 'Daily':
      return tr('Щодня', 'Every day');
    case 'Monthly':
      return tr('${h.frequency} р. на місяць', '${h.frequency} ${enPlural(h.frequency, 'time', 'times')} a month');
  }
  return tr('${h.frequency} р. на тиждень', '${h.frequency} ${enPlural(h.frequency, 'time', 'times')} a week');
}

/// GitHub-style dot map of one habit: rows are weekdays, columns are weeks.
/// A small gap and a label mark where each month starts. Scrolls back in time.
class HabitDotGrid extends StatelessWidget {
  final Set<String> doneKeys;

  /// Days a met weekly or monthly plan covers: drawn faint, not as done.
  final Set<String> coveredKeys;
  final Color color;
  final int weeks;
  const HabitDotGrid({
    super.key,
    required this.doneKeys,
    this.coveredKeys = const {},
    required this.color,
    this.weeks = 53,
  });

  static ({String sig, List<_GridColumn> columns})? _layout;

  /// One column per (week, month). A week that crosses a month border is
  /// split: old-month days stay in the left column, new-month days start
  /// the next block. Empty cells keep every weekday on its own row.
  static List<_GridColumn> _layoutFor(
      DateTime thisMonday, DateTime today, int weeks) {
    final sig = '${LogicalDateHelper.formatKey(thisMonday)}|${LogicalDateHelper.formatKey(today)}|$weeks';
    final cached = _layout;
    if (cached != null && cached.sig == sig) return cached.columns;
    final columns = <_GridColumn>[];
    for (var i = weeks - 1; i >= 0; i--) {
      final monday = LogicalDateHelper.addDays(thisMonday, -(7 * i));
      final days = [
        for (var d = 0; d < 7; d++) LogicalDateHelper.addDays(monday, d)
      ];
      final months = <int>[];
      for (final day in days) {
        if (!months.contains(day.month)) months.add(day.month);
      }
      for (final m in months) {
        columns.add(_GridColumn(m, [
          for (final day in days)
            day.month != m
                ? null
                : day.isAfter(today)
                    ? ''
                    : LogicalDateHelper.formatKey(day),
        ]));
      }
    }
    _layout = (sig: sig, columns: columns);
    return columns;
  }

  static const double _dot = 9;
  static const double _gap = 4;
  static const double _monthGap = 7;

  @override
  Widget build(BuildContext context) {
    final today = _day(LogicalDateHelper.currentLogicalDate());
    // First day of this week: Monday, or Sunday when Personalization says
    // the week starts on Sunday (rows then go Sun..Sat).
    final thisMonday = LogicalDateHelper.addDays(today,
        -(UiPrefsService().weekStartsSunday ? today.weekday % 7 : today.weekday - 1));
    final idle = AppTheme.surface3;
    // Personalization: each habit's own colour or the app accent.
    final color = UiPrefsService().gridColor == 'accent'
        ? AppTheme.primaryAccent
        : this.color;

    // The dates of the grid are the same for every habit card: made once
    // per day (and week start), not ~370 dates and keys per card per build.
    final segments = _layoutFor(thisMonday, today, weeks);

    // One block per month: the label is centred over the block's dots.
    final blocks = <Widget>[];
    var start = 0;
    while (start < segments.length) {
      var end = start;
      while (end + 1 < segments.length &&
          segments[end + 1].month == segments[start].month) {
        end++;
      }
      final month = segments[start].month;
      final cols = end - start + 1;
      final width = cols * _dot + (cols - 1) * _gap;
      // Flat cell list for this month block without intermediate per-column lists.
      final cells = <int>[];
      for (var c = start; c <= end; c++) {
        for (final key in segments[c].keys) {
          if (key == null) {
            cells.add(HabitDotBlockPainter.empty);
          } else if (key.isEmpty) {
            cells.add(HabitDotBlockPainter.future);
          } else if (doneKeys.contains(key)) {
            cells.add(HabitDotBlockPainter.done);
          } else if (coveredKeys.contains(key)) {
            cells.add(HabitDotBlockPainter.covered);
          } else {
            cells.add(HabitDotBlockPainter.idle);
          }
        }
      }
      blocks.add(Padding(
        padding: EdgeInsets.only(left: start == 0 ? 0 : _monthGap),
        child: Column(
          children: [
            SizedBox(
              width: width,
              height: 15,
              child: OverflowBox(
                minWidth: 0,
                maxWidth: 40,
                // The oldest block can be one column wide: there the label
                // starts at its left edge so the screen does not cut it.
                alignment: start == 0 && cols < 3
                    ? Alignment.centerLeft
                    : Alignment.center,
                child: Text(tr(_ukShort[month - 1], _enShort[month - 1]),
                    maxLines: 1,
                    style: TextStyle(fontSize: 10.5, color: AppTheme.text3)),
              ),
            ),
            // One painter per month block instead of a widget per dot: a
            // year is ~370 dots per habit card.
            RepaintBoundary(
              child: CustomPaint(
                size: Size(width, 7 * _dot + 6 * _gap),
                painter: HabitDotBlockPainter(
                  cells: cells,
                  dot: _dot,
                  gap: _gap,
                  doneColor: color,
                  idleColor: idle,
                  lineColor: AppTheme.line,
                ),
              ),
            ),
          ],
        ),
      ));
      start = end + 1;
    }
    final columns = blocks;
    return DfWheelScroll(
        builder: (_, wheel) => SingleChildScrollView(
              controller: wheel,
              scrollDirection: Axis.horizontal,
              reverse: true, // starts at the current week
              physics: const BouncingScrollPhysics(),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: columns,
              ),
            ));
  }
}

/// Paints the dots of one month block of [HabitDotGrid]: [cells] holds 7
/// states per column (rows are weekdays), columns left to right.
@visibleForTesting
class HabitDotBlockPainter extends CustomPainter {
  static const int empty = 0; // a day of another month: no dot
  static const int idle = 1;
  static const int done = 2;
  static const int future = 3; // an outlined dot
  static const int covered = 4; // a day a met plan covers: faint fill

  final List<int> cells;
  final double dot;
  final double gap;
  final Color doneColor;
  final Color idleColor;
  final Color lineColor;

  HabitDotBlockPainter({
    required this.cells,
    required this.dot,
    required this.gap,
    required this.doneColor,
    required this.idleColor,
    required this.lineColor,
  });

  // Not used in paint; kept because test/habit_dot_grid_test.dart checks it.
  int get columns => cells.length ~/ 7;

  /// The centre of the dot in [column] and [row].
  Offset centerOf(int column, int row) => Offset(
      column * (dot + gap) + dot / 2, row * (dot + gap) + dot / 2);

  @override
  void paint(Canvas canvas, Size size) {
    final fillDone = Paint()..color = doneColor;
    // As the semi-transparent covered days of the month calendar.
    final fillCovered = Paint()..color = doneColor.withValues(alpha: 0.35);
    final fillIdle = Paint()..color = idleColor;
    // As the old Border.all(width: 1): the stroke lies inside the dot.
    final outline = Paint()
      ..color = lineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final r = dot / 2;
    for (var i = 0; i < cells.length; i++) {
      final state = cells[i];
      if (state == empty) continue;
      final c = centerOf(i ~/ 7, i % 7);
      switch (state) {
        case done:
          canvas.drawCircle(c, r, fillDone);
        case future:
          canvas.drawCircle(c, r - 0.5, outline);
        case covered:
          canvas.drawCircle(c, r, fillCovered);
        default:
          canvas.drawCircle(c, r, fillIdle);
      }
    }
  }

  @override
  bool shouldRepaint(HabitDotBlockPainter old) =>
      old.doneColor != doneColor ||
      old.idleColor != idleColor ||
      old.lineColor != lineColor ||
      old.dot != dot ||
      old.gap != gap ||
      !listEquals(old.cells, cells);
}

/// Full screen for one habit: stats, month history (tap a day to mark it),
/// and insights: best weekdays, last six months, longest break.
class HabitDetailScreen extends StatefulWidget {
  final StoredHabit habit;
  final Future<void> Function(StoredHabit) onEdit;
  final Future<bool> Function(StoredHabit) onDelete;
  const HabitDetailScreen({
    super.key,
    required this.habit,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  State<HabitDetailScreen> createState() => _HabitDetailScreenState();
}

class _HabitDetailScreenState extends State<HabitDetailScreen> {
  final _store = HabitsStorageService();
  late StoredHabit _h = widget.habit;
  late DateTime _month = DateTime(LogicalDateHelper.currentLogicalDate().year,
      LogicalDateHelper.currentLogicalDate().month);
  int _dir = 1;

  @override
  void initState() {
    super.initState();
    _store.addListener(_reload);
    _recompute();
  }

  @override
  void dispose() {
    _store.removeListener(_reload);
    super.dispose();
  }

  /// Set once this screen is popped: the store listener and the delete
  /// button must not pop a second time (that closes the screen below).
  bool _closing = false;

  void _close() {
    if (_closing || !mounted) return;
    _closing = true;
    Navigator.maybePop(context);
  }

  String _lastDaysVersion = '';
  String _lastDay = '';

  void _reload() {
    final s = _store.activeHabits.where((x) => x.id == _h.id).firstOrNull;
    if (!mounted) return;
    if (s == null) {
      // Deleted or archived (also on another device): this screen would
      // show, and let the user mark, a habit that is gone.
      _close();
      return;
    }
    final dv = _store.daysVersionOf(_h.id);
    final activeChanged = !listEquals(s.activeDays, _h.activeDays);
    final sameRule = s.title == _h.title &&
        s.description == _h.description &&
        s.category == _h.category &&
        s.repeatType == _h.repeatType &&
        s.repeatEnabled == _h.repeatEnabled &&
        s.frequency == _h.frequency &&
        s.colorHex == _h.colorHex &&
        s.reminderEnabled == _h.reminderEnabled &&
        s.reminderTime == _h.reminderTime &&
        s.updatedAt == _h.updatedAt &&
        !activeChanged;
    // A new logical day (05:00) moves the streak and "today" too.
    final day =
        LogicalDateHelper.formatKey(LogicalDateHelper.currentLogicalDate());
    if (dv == _lastDaysVersion && sameRule && day == _lastDay) return;
    _lastDaysVersion = dv;
    setState(() {
      _h = s;
      _recompute();
    });
  }

  // Stats cards below walk many calendar days. They are computed here, when
  // the habit data changes, and not on every build.
  List<int> _weekdayCounts = List<int>.filled(7, 0);
  List<int> _monthCounts = const [];
  int _longestBreak = 0;
  int? _sinceLast;
  int _cachedScore = 0;
  int _cachedBestStreak = 0;
  int _cachedCurrentStreak = 0;

  static int _dayNum(DateTime d) =>
      DateTime.utc(d.year, d.month, d.day).millisecondsSinceEpoch ~/
      Duration.millisecondsPerDay;

  static int _weekdayOfDayNumber(int n) => (n + 3) % 7 + 1;

  static int? _dayNumberOfKey(String k) =>
      HabitsStorageService.dayNumberOfKey(k);

  void _recompute() {
    _lastDaysVersion = _store.daysVersionOf(_h.id);
    final keys = _store.completedDateKeysView(_h.id);
    final today = LogicalDateHelper.currentLogicalDate();
    _lastDay = LogicalDateHelper.formatKey(today);
    final todayDn = _dayNum(today);
    final doneDns = <int>{
      for (final k in keys) ?_dayNumberOfKey(k),
    };
    // Best weekdays over the last 12 weeks.
    final wd = List<int>.filled(7, 0);
    for (var i = 0; i < 84; i++) {
      final dn = todayDn - i;
      if (doneDns.contains(dn)) wd[_weekdayOfDayNumber(dn) - 1]++;
    }
    _weekdayCounts = wd;
    // Check-ins per month, last six months (single O(|keys|) pass).
    final monthCounts = List<int>.filled(6, 0);
    final monthIndex = <String, int>{};
    for (var i = 5; i >= 0; i--) {
      final m = DateTime(today.year, today.month - i);
      monthIndex['${m.year}-${pad2(m.month)}-'] = 5 - i;
    }
    for (final k in keys) {
      if (k.length >= 8) {
        final idx = monthIndex[k.substring(0, 8)];
        if (idx != null) monthCounts[idx]++;
      }
    }
    _monthCounts = monthCounts;
    _cachedScore = _score(keys);
    _cachedBestStreak = _store.calculateBestStreak(_h.id);
    _cachedCurrentStreak = _store.calculateCurrentStreak(_h.id);
    // Breaks.
    final days = doneDns.toList()..sort();
    // Only the days the habit is planned for count as a break: a weekday
    // habit is not "skipped" on Saturday and Sunday, and a met weekly or
    // monthly plan is not skipped on its free days.
    final stored = _store.allHabits.where((x) => x.id == _h.id).firstOrNull;
    final planned = stored?.plannedDays ?? const [1, 2, 3, 4, 5, 6, 7];
    final active = List<bool>.filled(8, false);
    for (final w in planned) {
      if (w >= 1 && w <= 7) active[w] = true;
    }
    final covered = _store.freeDateKeys(_h.id);
    final coveredDns = <int>{
      for (final k in covered) ?_dayNumberOfKey(k),
    };
    int plannedBetween(int a, int b) {
      var n = 0;
      for (var dn = a + 1; dn < b; dn++) {
        if (active[_weekdayOfDayNumber(dn)] && !coveredDns.contains(dn)) {
          n++;
        }
      }
      return n;
    }

    var longest = 0;
    for (var i = 1; i < days.length; i++) {
      final gap = plannedBetween(days[i - 1], days[i]);
      if (gap > longest) longest = gap;
    }
    _longestBreak = longest;
    _sinceLast = days.isEmpty ? null : todayDn - days.last;
  }

  void _shift(int step) {
    final now = LogicalDateHelper.currentLogicalDate();
    final next = DateTime(_month.year, _month.month + step);
    if (next.isAfter(DateTime(now.year, now.month))) return;
    setState(() {
      _dir = step.sign;
      _month = next;
    });
  }

  Future<void> _toggle(DateTime day) async {
    await _store.toggleHabitCompletion(_h.id,
        // The start of that logical day (noon is the previous logical day
        // when the day starts after 12:00).
        timestamp: LogicalDateHelper.getDayStartTime(day));
  }

  /// The same rule as HabitScore: daily over 30 days, weekly over 4 weeks,
  /// monthly over 2 months.
  int _score(Set<String> keys) {
    final today = LogicalDateHelper.currentLogicalDate();
    final stored = _store.allHabits.where((x) => x.id == _h.id).firstOrNull;
    final (from, to) = switch (_h.planType) {
      'Weekly' => (
          LogicalDateHelper.addDays(LogicalDateHelper.mondayOf(today), -21),
          LogicalDateHelper.addDays(LogicalDateHelper.mondayOf(today), 6),
        ),
      'Monthly' => (
          DateTime(today.year, today.month - 1),
          DateTime(today.year, today.month + 1, 0),
        ),
      _ => (LogicalDateHelper.addDays(today, -29), today),
    };
    final s = HabitScore.of(
      repeatType: _h.planType,
      frequency: _h.frequency,
      activeDays: stored?.plannedDays ?? const [1, 2, 3, 4, 5, 6, 7],
      doneKeys: keys,
      from: from,
      to: to,
      today: today,
      created: LogicalDateHelper.getLogicalDate(stored?.createdAt ?? from),
      archivedFrom: stored?.archivedFrom(today),
      pauses: stored?.pauseRanges ?? const [],
    );
    // Nothing expected yet (a habit made today): no score to show.
    if (s.possible == 0) return 0;
    return (s.rate * 100).round();
  }

  @override
  Widget build(BuildContext context) {
    final keys = _store.completedDateKeysView(_h.id);
    final mq = MediaQuery.of(context);
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: ListView(
              padding: EdgeInsets.fromLTRB(16, 4, 16, mq.padding.bottom + 32),
              children: [
                Row(
                  children: [
                    Transform.translate(
                      offset: const Offset(-8, 0),
                      child: DfIconButton(
                        svg: StudyOsSvgIcons.backSvg,
                        tooltip: tr('Назад', 'Back'),
                        onTap: () => Navigator.pop(context),
                      ),
                    ),
                    const Spacer(),
                    DfIconButton(
                      svg: StudyOsSvgIcons.trashSvg,
                      tooltip: tr('Видалити', 'Delete'),
                      onTap: () async {
                        final ok = await widget.onDelete(_h);
                        if (ok) _close();
                      },
                    ),
                    const SizedBox(width: 4),
                    DfIconButton(
                      svg: StudyOsSvgIcons.editPencilSvg,
                      tooltip: tr('Редагувати', 'Edit'),
                      onTap: () async {
                        await widget.onEdit(_h);
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                DfEnter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _h.title,
                        style: TextStyle(
                          fontSize: 30,
                          height: 1.1,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.8,
                          color: AppTheme.text,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(habitFrequencyText(_h),
                          style:
                              TextStyle(fontSize: 15, color: AppTheme.text2)),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                DfEnter(index: 1, child: _stats(keys)),
                const SizedBox(height: 22),
                DfEnter(index: 2, child: _history(keys)),
                const SizedBox(height: 22),
                DfEnter(index: 3, child: _weekdays(keys)),
                const SizedBox(height: 14),
                DfEnter(index: 4, child: _months(keys)),
                const SizedBox(height: 14),
                DfEnter(index: 5, child: _breaks(keys)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _stats(Set<String> keys) {
    Widget cell(String value, String label) => Expanded(
          child: Column(
            children: [
              Text(value, style: dfNum(size: 22)),
              const SizedBox(height: 3),
              Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, color: AppTheme.text2)),
            ],
          ),
        );
    return DfCard(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 16),
      child: Row(
        children: [
          cell('$_cachedScore%', tr('Результат', 'Score')),
          cell('${keys.length}', tr('Всього', 'Total')),
          cell('$_cachedBestStreak', tr('Рекорд', 'Best streak')),
          cell('$_cachedCurrentStreak', tr('Серія', 'Streak')),
        ],
      ),
    );
  }

  /// Month calendar. Done days are filled with the habit colour; days the
  /// weekly plan already covers are semi-transparent (a tap ticks them).
  Widget _history(Set<String> keys) {
    final today = LogicalDateHelper.currentLogicalDate();
    final todayDay = _day(today);
    final covered = _store.coveredDateKeysView(_h.id);
    final weekOrder = UiPrefsService().weekOrder;
    final first = DateTime(_month.year, _month.month, 1);
    final lead = UiPrefsService().weekLead(first);
    final gridStart = LogicalDateHelper.addDays(first, -lead);
    final daysIn = DateTime(_month.year, _month.month + 1, 0).day;
    final rows = ((lead + daysIn) / 7).ceil();
    final label = tr('${_ukMonths[_month.month - 1]} ${_month.year}',
        '${_enMonths[_month.month - 1]} ${_month.year}');
    final isCurrent = _month.year == today.year && _month.month == today.month;

    final grid = Column(
      key: ValueKey(_month),
      children: [
        Row(
          children: [
            for (var i = 0; i < 7; i++)
              Expanded(
                child: Center(
                  child: Text(
                      tr(_ukWd[weekOrder[i]], _enWd[weekOrder[i]]),
                      style: TextStyle(fontSize: 12.5, color: AppTheme.text3)),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        for (var r = 0; r < rows; r++)
          Row(
            children: [
              for (var c = 0; c < 7; c++)
                Expanded(
                  child: Builder(builder: (_) {
                    final day = LogicalDateHelper.addDays(gridStart, r * 7 + c);
                    final inMonth = day.month == _month.month;
                    final future = day.isAfter(today);
                    final key = LogicalDateHelper.formatKey(day);
                    final done = keys.contains(key);
                    final isCovered = !done && covered.contains(key);
                    final isToday = day == todayDay;
                    return AspectRatio(
                      aspectRatio: 1,
                      child: Padding(
                        padding: const EdgeInsets.all(3),
                        child: DfPressable(
                          scale: 0.9,
                          onTap: future || !inMonth ? null : () => _toggle(day),
                          child: AnimatedContainer(
                            duration: AppMotion.of(context, AppMotion.base),
                            curve: AppMotion.easeOut,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: !inMonth
                                  ? Colors.transparent
                                  : done
                                      ? _h.accentColor
                                      : isCovered
                                          ? _h.accentColor
                                              .withValues(alpha: 0.35)
                                          : Colors.transparent,
                              shape: BoxShape.circle,
                              border: isToday && !done
                                  ? Border.all(
                                      color: AppTheme.text2, width: 1.5)
                                  : null,
                            ),
                            child: Text(
                              '${day.day}',
                              style: dfNum(
                                size: 14,
                                weight: FontWeight.w500,
                                color: !inMonth
                                    ? AppTheme.text3.withValues(alpha: 0.4)
                                    : done
                                        // Readable on a light habit colour.
                                        ? (_h.accentColor.computeLuminance() > 0.5
                                            ? const Color(0xFF0B0D10)
                                            : Colors.white)
                                        : future
                                            ? AppTheme.text3
                                            : AppTheme.text,
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                ),
            ],
          ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(tr('Історія', 'History'),
                style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.text)),
            const Spacer(),
            DfIconButton(
              svg: StudyOsSvgIcons.backSvg,
              small: true,
              tooltip: tr('Попередній місяць', 'Previous month'),
              onTap: () => _shift(-1),
            ),
            DfSwitcher(
              child: Text(label,
                  key: ValueKey(label),
                  style: TextStyle(fontSize: 15, color: AppTheme.text2)),
            ),
            DfIconButton(
              svg: StudyOsSvgIcons.chevronRightSvg,
              small: true,
              tooltip: tr('Наступний місяць', 'Next month'),
              onTap: isCurrent ? null : () => _shift(1),
            ),
          ],
        ),
        const SizedBox(height: 10),
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragEnd: (d) {
            final v = d.primaryVelocity ?? 0;
            if (v.abs() > 250) _shift(v < 0 ? 1 : -1);
          },
          child: DfCard(
            padding: const EdgeInsets.fromLTRB(10, 16, 10, 12),
            child: AnimatedSwitcher(
              duration: AppMotion.of(context, AppMotion.slide),
              transitionBuilder: (child, anim) {
                final incoming = child.key == ValueKey(_month);
                return FadeTransition(
                  opacity: anim,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: Offset((incoming ? 0.08 : -0.08) * _dir, 0),
                      end: Offset.zero,
                    ).animate(anim),
                    child: child,
                  ),
                );
              },
              child: grid,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
          child: Text(
            tr('Натисніть на день, щоб позначити або зняти виконання',
                'Tap a day to mark or unmark it'),
            style: TextStyle(fontSize: 12, color: AppTheme.text3),
          ),
        ),
      ],
    );
  }

  Widget _cardTitle(String t, [String? trailing]) => Row(
        children: [
          Expanded(
            child: Text(t,
                style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: AppTheme.text)),
          ),
          if (trailing != null)
            Text(trailing,
                style: TextStyle(fontSize: 12.5, color: AppTheme.text3)),
        ],
      );

  /// Which weekdays work best over the last 12 weeks.
  Widget _weekdays(Set<String> keys) {
    final counts = _weekdayCounts;
    final maxV = counts.reduce((a, b) => a > b ? a : b);
    final bestIdx = maxV == 0 ? -1 : counts.indexOf(maxV);
    final minV = counts.reduce((a, b) => a < b ? a : b);
    final worstIdx = maxV == 0 || minV == maxV ? -1 : counts.indexOf(minV);
    const ukLong = [
      'понеділок', 'вівторок', 'середу', 'четвер', 'пʼятницю', 'суботу', //
      'неділю',
    ];
    const enLong = DateNames.enWeekdaysLong;
    return DfCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _cardTitle(
              tr('Найкращі дні', 'Best days'), tr('12 тижнів', '12 weeks')),
          const SizedBox(height: 12),
          for (final (n, i) in UiPrefsService().weekOrder.indexed) ...[
            if (n > 0) const SizedBox(height: 7),
            Row(
              children: [
                SizedBox(
                  width: 26,
                  child: Text(tr(_ukWd[i], _enWd[i]),
                      style: TextStyle(fontSize: 12.5, color: AppTheme.text2)),
                ),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: Stack(
                      children: [
                        Container(height: 8, color: AppTheme.surface2),
                        TweenAnimationBuilder<double>(
                          tween: Tween(
                              begin: 0, end: maxV == 0 ? 0 : counts[i] / 12),
                          duration: AppMotion.of(
                              context, Duration(milliseconds: 420 + i * 40)),
                          curve: AppMotion.easeOut,
                          builder: (_, v, _) => FractionallySizedBox(
                            widthFactor: v.clamp(0.0, 1.0),
                            child: Container(
                              height: 8,
                              color: i == bestIdx
                                  ? _h.accentColor
                                  : _h.accentColor.withValues(alpha: 0.4),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                SizedBox(
                  width: 34,
                  child: Text('${counts[i]}',
                      textAlign: TextAlign.right,
                      style: dfNum(size: 12.5, color: AppTheme.text2)),
                ),
              ],
            ),
          ],
          if (bestIdx >= 0) ...[
            const SizedBox(height: 12),
            Text(
              worstIdx >= 0
                  ? tr(
                      'Найчастіше виходить у ${ukLong[bestIdx]}, найрідше — у ${ukLong[worstIdx]}.',
                      'Most often on ${enLong[bestIdx]}, least often on ${enLong[worstIdx]}.')
                  : tr('Найчастіше виходить у ${ukLong[bestIdx]}.',
                      'Most often on ${enLong[bestIdx]}.'),
              style:
                  TextStyle(fontSize: 13, height: 1.4, color: AppTheme.text2),
            ),
          ],
        ],
      ),
    );
  }

  /// Check-ins per month for the last six months.
  Widget _months(Set<String> keys) {
    final today = LogicalDateHelper.currentLogicalDate();
    final months = [
      for (var i = 5; i >= 0; i--) DateTime(today.year, today.month - i)
    ];
    final counts = _monthCounts;
    final maxV = counts.reduce((a, b) => a > b ? a : b);
    return DfCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _cardTitle(tr('По місяцях', 'By month'), tr('6 місяців', '6 months')),
          const SizedBox(height: 12),
          SizedBox(
            height: 78 + dfScaled(context, 34),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < months.length; i++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          DfFitText('${counts[i]}',
                              style: dfNum(
                                  size: 11.5,
                                  weight: FontWeight.w400,
                                  color: AppTheme.text2)),
                          const SizedBox(height: 4),
                          TweenAnimationBuilder<double>(
                            tween: Tween(
                                begin: 0,
                                end: maxV == 0 ? 0 : counts[i] / maxV),
                            duration: AppMotion.of(
                                context, Duration(milliseconds: 480 + i * 50)),
                            curve: AppMotion.easeOut,
                            builder: (_, v, _) => Container(
                              height: 4 + 64 * v,
                              constraints: const BoxConstraints(maxWidth: 36),
                              decoration: BoxDecoration(
                                color: i == months.length - 1
                                    ? _h.accentColor
                                    : _h.accentColor.withValues(alpha: 0.4),
                                borderRadius: const BorderRadius.vertical(
                                  top: Radius.circular(7),
                                  bottom: Radius.circular(3),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          DfFitText(
                              tr(_ukShort[months[i].month - 1],
                                  _enShort[months[i].month - 1]),
                              style: TextStyle(
                                  fontSize: 11.5, color: AppTheme.text3)),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Longest and current break: how long the habit was skipped.
  Widget _breaks(Set<String> keys) {
    final longest = _longestBreak;
    final sinceLast = _sinceLast;
    Widget cell(String value, String label) => Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label,
                  style: TextStyle(fontSize: 12.5, color: AppTheme.text2)),
              const SizedBox(height: 3),
              Text(value, style: dfNum(size: 19)),
            ],
          ),
        );
    return DfCard(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          cell(
              sinceLast == null
                  ? '–'
                  : sinceLast == 0
                      ? tr('сьогодні', 'today')
                      : '$sinceLast ${tr('дн', 'd')}',
              tr('Остання позначка', 'Last check-in')),
          cell('$longest ${tr('дн', 'd')}',
              tr('Найдовша перерва', 'Longest break')),
        ],
      ),
    );
  }
}
