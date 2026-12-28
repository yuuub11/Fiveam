import '../../data/services/ui_prefs_service.dart';
import '../widgets/df_ui.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';
import '../../core/theme/app_theme.dart';
import '../../core/localization/app_strings.dart';
import '../../core/utils/color_hex.dart';
import '../../core/utils/logical_date_helper.dart';
import '../../data/services/habits_storage_service.dart';
import '../../data/services/month_stats.dart';
import '../../data/services/settings_service.dart';
import '../../data/services/tasks_storage_service.dart';
import '../widgets/study_os_svg_icons.dart';
import '../../core/localization/date_names.dart';

final _ukShort = [for (final m in DateNames.ukMonthsShort) m.toLowerCase()];
const _enShort = DateNames.enMonthsShort;
final _ukWd = [for (final d in DateNames.ukWeekdays) d.toLowerCase()];
const _enWd = DateNames.enWeekdaysMin;

String _monthName(DateTime m) => DateNames.month(m.month);

/// "у жовтні": month names in the locative case.
const _ukMonthsLoc = [
  'січні', 'лютому', 'березні', 'квітні', 'травні', 'червні', //
  'липні', 'серпні', 'вересні', 'жовтні', 'листопаді', 'грудні',
];
String _monthShort(DateTime m) =>
    tr(_ukShort[m.month - 1], _enShort[m.month - 1]);

/// Analytics by calendar month: swipe or use the arrows to compare months.
class StatisticsScreen extends StatefulWidget {
  final VoidCallback? onOpenSettings;

  const StatisticsScreen({
    super.key,
    this.onOpenSettings,
  });

  @override
  State<StatisticsScreen> createState() => _StatisticsScreenState();
}

class _StatisticsScreenState extends State<StatisticsScreen>
    with DfReplayListener<StatisticsScreen> {
  String _filter = 'all';
  late DateTime _month = _thisMonth();
  int _dir = 1;

  static DateTime _thisMonth() {
    final t = LogicalDateHelper.currentLogicalDate();
    return DateTime(t.year, t.month);
  }

  @override
  void initState() {
    super.initState();
    HabitsStorageService().addListener(_onChanged);
    TasksStorageService().addListener(_onChanged);
    SettingsService().addListener(_onChanged);
    // Card order, hidden cards and the week start live in Personalization.
    UiPrefsService().addListener(_onChanged);
  }

  @override
  void dispose() {
    HabitsStorageService().removeListener(_onChanged);
    TasksStorageService().removeListener(_onChanged);
    SettingsService().removeListener(_onChanged);
    UiPrefsService().removeListener(_onChanged);
    super.dispose();
  }

  /// False while another tab is shown (TickerMode off in the shell).
  bool _visible = true;

  /// Month numbers for the current data, by month, habit and plan flag.
  /// Cleared on each data change and at a new logical day, so a rebuild
  /// with the same data (window resize, tab switch) does not count again.
  final Map<String, MonthStats> _statsCache = {};
  final Map<String, int> _streakCache = {};
  String _statsDay = '';

  MonthStats _monthStats(DateTime month,
      {String? habitId, bool withPlan = true}) {
    final day =
        LogicalDateHelper.formatKey(LogicalDateHelper.currentLogicalDate());
    if (day != _statsDay) {
      _statsCache.clear();
      _streakCache.clear();
      _statsDay = day;
    }
    final key = '${month.year}-${month.month}|${habitId ?? ''}|$withPlan';
    return _statsCache.putIfAbsent(key, () {
      if (habitId != null && withPlan) {
        final base = _monthStats(month, withPlan: true);
        final hOnly = _monthStats(month, habitId: habitId, withPlan: false);
        return MonthStats(
          month: hOnly.month,
          habitDone: hOnly.habitDone,
          habitPossible: hOnly.habitPossible,
          dayRate: hOnly.dayRate,
          activeDays: hOnly.activeDays,
          bestRun: hOnly.bestRun,
          planTotal: base.planTotal,
          planDone: base.planDone,
          tasksDone: base.tasksDone,
          weekdayDone: hOnly.weekdayDone,
          weekdayPossible: hOnly.weekdayPossible,
          byHabit: hOnly.byHabit,
        );
      }
      return MonthStats.compute(month, habitId: habitId, withPlan: withPlan);
    });
  }

  int _currentStreak(String habitId) {
    final day =
        LogicalDateHelper.formatKey(LogicalDateHelper.currentLogicalDate());
    if (day != _statsDay) {
      _statsCache.clear();
      _streakCache.clear();
      _statsDay = day;
    }
    return _streakCache.putIfAbsent(
      habitId,
      () => HabitsStorageService().calculateCurrentStreak(habitId),
    );
  }

  void _onChanged() {
    _statsCache.clear();
    _streakCache.clear();
    if (!mounted) return;
    // Hidden: no MonthStats work for every toggle. The build reads
    // TickerMode, so showing the tab again rebuilds it with fresh data.
    if (!_visible) return;
    setState(() {});
  }

  bool get _isCurrent => _month == _thisMonth();

  /// The tab was opened again: show the current month.
  @override
  void onReplay() {
    if (_isCurrent) return;
    setState(() {
      _dir = -1;
      _month = _thisMonth();
    });
  }

  void _shift(int step) {
    final next = DateTime(_month.year, _month.month + step);
    if (next.isAfter(_thisMonth())) return;
    setState(() {
      _dir = step.sign;
      _month = next;
    });
  }

  /// The shared parser (also reads "#aarrggbb"); a bad value gives the
  /// accent colour.
  Color _parseColor(String hex) => colorFromHex(hex) ?? AppTheme.primaryAccent;

  String? get _habitId => _filter == 'all' ? null : _filter;

  Color _resolvedAccent = AppTheme.primaryAccent;

  Color get _accent => _resolvedAccent;

  Color _computeAccent() {
    if (_habitId == null) return AppTheme.primaryAccent;
    final h = HabitsStorageService().activeHabits
        .where((h) => h.id == _habitId)
        .firstOrNull;
    return h == null ? AppTheme.primaryAccent : _parseColor(h.colorHex);
  }

  @override
  Widget build(BuildContext context) {
    _visible = TickerMode.valuesOf(context).enabled;
    _resolvedAccent = _computeAccent();
    final desk = dfIsDesktop(context);
    // Started habits only, as on the Habits tab (a future start is not 0/0).
    final habits = HabitsStorageService().startedHabits;
    if (_habitId != null && !habits.any((h) => h.id == _habitId)) {
      _filter = 'all';
    }
    final stats = _monthStats(_month, habitId: _habitId);
    final prev = _monthStats(
      DateTime(_month.year, _month.month - 1),
      habitId: _habitId,
    );

    const gap = SizedBox(height: 32);
    // Card order and hidden cards: Settings → Personalization → Analytics.
    Widget? card(String id) => switch (id) {
      'hero' => _hero(stats, prev),
      'metrics' => _metrics(stats),
      'plan' => _habitId == null ? _planCard(stats) : null,
      'weekdays' => RepaintBoundary(child: _weekdays(stats)),
      'heatmap' => RepaintBoundary(child: _heatmap(stats)),
      'months' => RepaintBoundary(child: _monthsCompare(stats, prev)),
      'habits' => habits.isNotEmpty
          ? RepaintBoundary(child: _habitThreads(habits))
          : null,
      _ => null,
    };
    final cards = [
      for (final id in UiPrefsService().visibleCards) card(id),
    ].whereType<Widget>().toList();
    List<Widget> spaced(Iterable<Widget> list) => [
      for (final (i, w) in list.indexed) ...[if (i > 0) gap, w],
    ];
    // Desktop: two columns; cards alternate between them in the user's order.
    final left = spaced([for (var i = 0; i < cards.length; i += 2) cards[i]]);
    final right = spaced([for (var i = 1; i < cards.length; i += 2) cards[i]]);

    final body = desk
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: left,
                ),
              ),
              const SizedBox(width: 40),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: right,
                ),
              ),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: spaced(cards),
          );

    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: DfPage(
        maxWidth: 1020,
        bottomSpace: 40,
        children: [
          DfHeader(
            title: tr('Аналітика', 'Analytics'),
            titleWidget: _monthTitle(),
            actions: [
              if (!desk && widget.onOpenSettings != null)
                DfIconButton(
                  svg: StudyOsSvgIcons.settingsGearSvg,
                  tooltip: tr('Налаштування', 'Settings'),
                  onTap: widget.onOpenSettings,
                ),
            ],
          ),
          if (habits.isNotEmpty) _filterTabs(habits),
          GestureDetector(
            behavior: HitTestBehavior.translucent,
            onHorizontalDragEnd: (d) {
              final v = d.primaryVelocity ?? 0;
              if (v.abs() > 250) _shift(v < 0 ? 1 : -1);
            },
            child: AnimatedSwitcher(
              duration: AppMotion.of(context, AppMotion.slide),
              switchInCurve: AppMotion.easeOut,
              switchOutCurve: Curves.easeIn,
              layoutBuilder: (cur, prevs) => Stack(
                alignment: Alignment.topCenter,
                children: [...prevs, ?cur],
              ),
              transitionBuilder: (child, anim) {
                final incoming =
                    child.key ==
                    ValueKey('${_month.toIso8601String()}|$_filter');
                return FadeTransition(
                  opacity: anim,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: Offset((incoming ? 0.06 : -0.06) * _dir, 0),
                      end: Offset.zero,
                    ).animate(anim),
                    child: child,
                  ),
                );
              },
              child: KeyedSubtree(
                key: ValueKey('${_month.toIso8601String()}|$_filter'),
                child: body,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------ top

  /// The month is the title; a tap opens the year grid.
  Widget _monthTitle() {
    final label = _month.year == _thisMonth().year
        ? _monthName(_month)
        : '${_monthName(_month)} ${_month.year}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          tr('Аналітика', 'Analytics'),
          style: TextStyle(fontSize: 13, color: AppTheme.text2),
        ),
        DfPressable(
          minTouch: 44,
          tooltip: tr('Обрати місяць', 'Choose a month'),
          onTap: _pickMonth,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: DfSwitcher(
                  child: Text(
                    label,
                    key: ValueKey(label),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 34,
                      height: 1.15,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -1.1,
                      color: AppTheme.text,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              StudyOsSvgIcons.icon(
                StudyOsSvgIcons.chevronDownSvg,
                size: 21,
                color: AppTheme.text2,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _pickMonth() async {
    final picked = await showAppDialog<DateTime>(
      context: context,
      builder: (_) => _MonthGrid(
        selected: _month,
        last: _thisMonth(),
        rateOf: (m) {
          final s = _monthStats(m, habitId: _habitId, withPlan: false);
          return s.habitPossible == 0 ? null : s.habitRate;
        },
      ),
    );
    if (picked == null || !mounted || picked == _month) return;
    setState(() {
      _dir = picked.isBefore(_month) ? -1 : 1;
      _month = picked;
    });
  }

  /// Underlined tabs that scroll sideways: all habits, then each one.
  Widget _filterTabs(List<StoredHabit> habits) {
    Widget tab(String id, String label) {
      final on = _filter == id;
      return Semantics(
        button: true,
        selected: on,
        child: DfPressable(
          onTap: () => setState(() => _filter = id),
          child: AnimatedContainer(
            duration: AppMotion.of(context, AppMotion.fast),
            height: 48,
            constraints: const BoxConstraints(minWidth: 48, maxWidth: 220),
            margin: const EdgeInsets.only(right: 14),
            padding: const EdgeInsets.symmetric(horizontal: 4),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  width: 2,
                  color: on ? AppTheme.primaryAccent : Colors.transparent,
                ),
              ),
            ),
            child: Center(
              widthFactor: 1,
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: on ? AppTheme.text : AppTheme.text2,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: AppTheme.line)),
      ),
      child: DfWheelScroll(
        builder: (_, wheel) => SingleChildScrollView(
          controller: wheel,
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              tab('all', tr('Усі', 'All')),
              for (final h in habits) tab(h.id, h.title),
            ],
          ),
        ),
      ),
    );
  }

  /// A section whose title says the result.
  Widget _headline(String text) => Text(
    text,
    style: TextStyle(
      fontSize: 22,
      height: 1.25,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.45,
      color: AppTheme.text,
    ),
  );

  Widget _threadName(String title) => Text(
    title,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w600,
      color: AppTheme.text,
    ),
  );

  Widget _title(String title, [String? trailing]) => Wrap(
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 8,
    children: [
      Text(
        title,
        style: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
          color: AppTheme.text,
        ),
      ),
      if (trailing != null)
        Text(
          trailing,
          style: TextStyle(
            fontSize: 13,
            color: AppTheme.text2,
            fontFeatures: AppTheme.tabular,
          ),
        ),
    ],
  );

  // ------------------------------------------------------------ cards

  Widget _hero(MonthStats s, MonthStats prev) {
    final id = '${_month.year}_${_month.month}_$_filter';
    // The number and the bar run up each time the tab opens.
    return DfReplayRebuild(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(
                    maxWidth: MediaQuery.sizeOf(context).width * 0.5),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: DfCountUp(
                    key: ValueKey('hero_$id'),
                    value: (s.habitRate * 100).round(),
                    suffix: '%',
                    style: dfNum(size: 72, height: 0.95, letterSpacing: -3.2),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 5),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr(
                          'Звичок виконано: ${s.habitDone} з ${s.habitPossible}',
                          'Habits done: ${s.habitDone} of ${s.habitPossible}',
                        ),
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.4,
                          fontWeight: FontWeight.w500,
                          color: AppTheme.text,
                          fontFeatures: AppTheme.tabular,
                        ),
                      ),
                      Text(
                        tr('дисципліна за місяць', 'discipline this month'),
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.4,
                          color: AppTheme.text2,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          DfBar(
            key: ValueKey('hero_bar_$id'),
            value: s.habitRate,
            color: _accent,
            fromZero: true,
          ),
        ],
      ),
    );
  }

  /// "77% done, 10 more than in November".
  String _compareText(MonthStats s, MonthStats prev) {
    final pct = (s.habitRate * 100).round();
    if (prev.habitPossible == 0) return tr('Виконано $pct%', '$pct% done');
    final d = ((s.habitRate - prev.habitRate) * 100).round();
    final m = prev.month.month;
    final loc = _ukMonthsLoc[m - 1], en = DateNames.enMonths[m - 1];
    if (d == 0) {
      return tr('Виконано $pct%, як у $loc', '$pct% done, same as in $en');
    }
    return tr(
      'Виконано $pct%, на ${d.abs()} в. п. ${d > 0 ? 'більше' : 'менше'}, ніж у $loc',
      '$pct% done, ${d.abs()} pp ${d > 0 ? 'more' : 'less'} than in $en',
    );
  }

  /// What the weekday chart shows, in one sentence.
  String _weekText(MonthStats s) {
    int sum(List<int> l, int a, int b) =>
        l.sublist(a, b).fold(0, (x, y) => x + y);
    final wkAll = sum(s.weekdayPossible, 0, 5);
    final weAll = sum(s.weekdayPossible, 5, 7);
    if (wkAll == 0 || weAll == 0) return tr('Дні тижня', 'Weekdays');
    final wk = (sum(s.weekdayDone, 0, 5) / wkAll * 100).round();
    final we = (sum(s.weekdayDone, 5, 7) / weAll * 100).round();
    if (wk - we > 9) {
      return tr(
        'У вихідні звички випадають: $we% проти $wk% у будні',
        'Habits drop on weekends: $we% against $wk% on weekdays',
      );
    }
    if (we - wk > 9) {
      return tr(
        'У вихідні краще: $we% проти $wk% у будні',
        'Weekends go better: $we% against $wk% on weekdays',
      );
    }
    return tr(
      'Будні й вихідні однаково рівні: $wk% і $we%',
      'Weekdays and weekends are even: $wk% and $we%',
    );
  }

  Widget _number(String value, String label) => Expanded(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(value, style: dfNum(size: 24, letterSpacing: -0.5)),
        const SizedBox(height: 2),
        Text(
          label,
          style: TextStyle(fontSize: 13, height: 1.3, color: AppTheme.text2),
        ),
      ],
    ),
  );

  Widget _metrics(MonthStats s) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _number(
        '${s.activeDays}',
        tr(
          ukPlural(s.activeDays, 'активний день', 'активні дні',
              'активних днів'),
          s.activeDays == 1 ? 'active day' : 'active days',
        ),
      ),
      const SizedBox(width: 14),
      _number('${s.bestRun}', tr('найдовша серія, днів', 'best run, days')),
      const SizedBox(width: 14),
      _number(
        '${s.habitDone}',
        tr(
          ukPlural(s.habitDone, 'зарахована відмітка', 'зараховані відмітки',
              'зарахованих відміток'),
          s.habitDone == 1 ? 'counted check-in' : 'counted check-ins',
        ),
      ),
    ],
  );

  Widget _planCard(MonthStats s) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _title(
        tr('План дня', 'Daily plan'),
        s.planTotal == 0 ? null : '${(s.planRate * 100).round()}%',
      ),
      const SizedBox(height: 14),
      DfBar(value: s.planRate),
      const SizedBox(height: 14),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _number(
            '${s.planTotal}',
            tr(ukPlural(s.planTotal, 'пункт', 'пункти', 'пунктів'), 'items'),
          ),
          const SizedBox(width: 14),
          _number('${s.planDone}', tr('виконано', 'done')),
          const SizedBox(width: 14),
          _number(
            '${s.tasksDone}',
            tr(ukPlural(s.tasksDone, 'задача', 'задачі', 'задач'), 'tasks'),
          ),
        ],
      ),
    ],
  );

  /// Each habit as a line over the month: a run of done days is one thick
  /// piece, weekends are shaded.
  Widget _habitThreads(List<StoredHabit> habits) {
    final shown = _habitId == null
        ? habits
        : habits.where((h) => h.id == _habitId).toList();
    final stats = _monthStats(_month);
    final days = DateTime(_month.year, _month.month + 1, 0).day;
    final svc = HabitsStorageService();
    String key(int d) =>
        LogicalDateHelper.formatKey(DateTime(_month.year, _month.month, d));
    Widget row(StoredHabit h) {
      final sum = stats.byHabit[h.id];
      final streak = _currentStreak(h.id);
      final done = svc.completedDateKeysView(h.id);
      final covered = svc.coveredDateKeysView(h.id);
      final rate = ((sum?.score.rate ?? 0) * 100).round();
      return Semantics(
        button: _habitId == null,
        onTap: _habitId == null ? () => setState(() => _filter = h.id) : null,
        label: tr(
          '${h.title}, $rate%, серія $streak дн',
          '${h.title}, $rate%, streak ${daysCount(streak)}',
        ),
        excludeSemantics: true,
        child: DfPressable(
          scale: 0.99,
          onTap: _habitId == null
              ? () => setState(() => _filter = h.id)
              : null,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(0, 6, 0, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Flex(
                  direction:
                      dfLargeText(context) ? Axis.vertical : Axis.horizontal,
                  crossAxisAlignment: dfLargeText(context)
                      ? CrossAxisAlignment.start
                      : CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    if (dfLargeText(context))
                      _threadName(h.title)
                    else
                      Expanded(child: _threadName(h.title)),
                    const SizedBox(width: 8),
                    Text(
                      tr('серія $streak дн', 'streak $streak d'),
                      style: TextStyle(
                        fontSize: 13,
                        color: AppTheme.text2,
                        fontFeatures: AppTheme.tabular,
                      ),
                    ),
                    SizedBox(
                      width: dfScaled(context, 52),
                      child: Text(
                        '$rate%',
                        textAlign: dfLargeText(context)
                            ? TextAlign.left
                            : TextAlign.right,
                        style: dfNum(size: 14),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 12,
                  child: CustomPaint(
                    painter: _ThreadPainter(
                      marks: [
                        for (var d = 1; d <= days; d++)
                          done.contains(key(d))
                              ? 2
                              : covered.contains(key(d))
                              ? 1
                              : 0,
                      ],
                      color: AppTheme.habitTone(_parseColor(h.colorHex)),
                      line: AppTheme.lineStrong,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _title(
          tr('Звички за місяць', 'Habits this month'),
          tr('вихідні підсвічено', 'weekends shaded'),
        ),
        const SizedBox(height: 14),
        CustomPaint(
          painter: _WeekendPainter(
            first: DateTime(_month.year, _month.month),
            days: days,
            color: AppTheme.surface2,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final h in shown) row(h),
              SizedBox(
                height: 18,
                child: LayoutBuilder(
                  builder: (_, box) => Stack(
                    clipBehavior: Clip.none,
                    children: [
                      for (final d in const [1, 7, 14, 21, 28])
                        Positioned(
                          left: (d - 0.5) / days * box.maxWidth - 15,
                          width: 30,
                          child: Text(
                            '$d',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12,
                              color: AppTheme.text2,
                              fontFeatures: AppTheme.tabular,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// Quiet bars: seen on the page, without calling for attention.
  Color get _barColor =>
      AppTheme.text.withValues(alpha: AppTheme.isDark ? 0.22 : 0.2);

  Color _heat(double r) {
    if (r <= 0) return AppTheme.surface2;
    return Color.alphaBlend(
      _accent.withValues(alpha: 0.2 + 0.64 * r),
      AppTheme.surface2,
    );
  }

  /// Calendar of the month; each day is coloured by the share of habits done.
  Widget _heatmap(MonthStats s) {
    final first = DateTime(_month.year, _month.month, 1);
    final lead = UiPrefsService().weekLead(first);
    final days = DateTime(_month.year, _month.month + 1, 0).day;
    final rows = ((lead + days) / 7).ceil();
    final today = LogicalDateHelper.currentLogicalDate();
    return SizedBox(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _title(tr('Теплова карта', 'Heat map')),
          const SizedBox(height: 12),
          Row(
            children: [
              for (var i = 0; i < 7; i++) ...[
                if (i > 0) const SizedBox(width: 5),
                Expanded(
                  child: Center(
                    child: Text(
                      tr(
                        _ukWd[UiPrefsService().weekOrder[i]],
                        _enWd[UiPrefsService().weekOrder[i]],
                      ),
                      style: TextStyle(fontSize: 13, color: AppTheme.text2),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          for (var r = 0; r < rows; r++) ...[
            if (r > 0) const SizedBox(height: 5),
            Row(
              children: [
                for (var c = 0; c < 7; c++) ...[
                  if (c > 0) const SizedBox(width: 5),
                  Expanded(
                    child: Builder(
                      builder: (_) {
                        final n = r * 7 + c - lead + 1;
                        if (n < 1 || n > days) {
                          return const AspectRatio(aspectRatio: 1.32);
                        }
                        final day = DateTime(_month.year, _month.month, n);
                        final future = day.isAfter(today);
                        final isToday = day == today;
                        // No habit planned that day (before any habit, or a
                        // rest day): no data, not a missed day.
                        final noData = !future && s.dayRate[n] == null;
                        final rate = s.dayRate[n] ?? 0;
                        final cellColor =
                            future || noData ? Colors.transparent : _heat(rate);
                        return Semantics(
                          label: future || noData
                              ? '$n'
                              : '$n · ${(rate * 100).round()}%',
                          child: AspectRatio(
                            aspectRatio: 1.32,
                            child: Container(
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: cellColor,
                                borderRadius: BorderRadius.circular(8),
                                border: future || noData
                                    ? Border.all(color: AppTheme.line)
                                    : isToday
                                    ? Border.all(
                                        color: AppTheme.text2,
                                        width: 1.5,
                                      )
                                    : null,
                              ),
                              child: Text(
                                '$n',
                                style: dfNum(
                                  size: 13,
                                  // From the real cell colour: a light accent
                                  // needs dark digits.
                                  color: future || noData
                                      ? AppTheme.text3
                                      : cellColor.computeLuminance() > 0.2
                                      ? const Color(0xFF15181C)
                                      : Colors.white,
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ],
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                tr('менше', 'less'),
                style: TextStyle(fontSize: 13, color: AppTheme.text2),
              ),
              const SizedBox(width: 6),
              for (final l in const [0.0, 0.25, 0.5, 0.75, 1.0])
                Container(
                  width: 12,
                  height: 12,
                  margin: const EdgeInsets.only(left: 3),
                  decoration: BoxDecoration(
                    color: _heat(l),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              const SizedBox(width: 6),
              Text(
                tr('більше', 'more'),
                style: TextStyle(fontSize: 13, color: AppTheme.text2),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Share of habits done on each weekday of the month.
  Widget _weekdays(MonthStats s) {
    final rates = [
      for (var i = 0; i < 7; i++)
        s.weekdayPossible[i] == 0
            ? 0.0
            : s.weekdayDone[i] / s.weekdayPossible[i],
    ];
    return SizedBox(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _headline(_weekText(s)),
          const SizedBox(height: 18),
          SizedBox(
            height: 100 + dfScaled(context, 34),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final i in UiPrefsService().weekOrder)
                  Expanded(
                    // Read out as one item: "Mon, 80%".
                    child: Semantics(
                      label: s.weekdayPossible[i] == 0
                          ? tr(_ukWd[i], _enWd[i])
                          : '${tr(_ukWd[i], _enWd[i])}, ${(rates[i] * 100).round()}%',
                      excludeSemantics: true,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            DfFitText(
                              s.weekdayPossible[i] == 0
                                  ? ''
                                  : '${(rates[i] * 100).round()}',
                              style: dfNum(
                                size: 13,
                                color: AppTheme.text,
                              ),
                            ),
                            const SizedBox(height: 4),
                            TweenAnimationBuilder<double>(
                              tween: Tween(begin: 0, end: rates[i]),
                              duration: AppMotion.of(context,
                                  Duration(milliseconds: 480 + i * 40)),
                              curve: AppMotion.easeOut,
                              builder: (_, v, _) => Container(
                                height: 4 + 76 * v,
                                constraints: const BoxConstraints(maxWidth: 56),
                                decoration: BoxDecoration(
                                  color: i > 4
                                      ? AppTheme.warning
                                      : _barColor,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            DfFitText(
                              tr(_ukWd[i], _enWd[i]),
                              style: TextStyle(
                                fontSize: 13,
                                color: AppTheme.text2,
                              ),
                            ),
                          ],
                        ),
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

  /// The selected month next to the five before it: which one was best.
  /// [current] and [previous] are already counted by build(); the other
  /// four are counted without plan items (only the habit rate is shown).
  Widget _monthsCompare(MonthStats current, MonthStats previous) {
    final months = [
      for (var i = 5; i >= 0; i--) DateTime(_month.year, _month.month - i),
    ];
    final stats = [
      for (var i = 0; i < months.length; i++)
        i == months.length - 1
            ? current
            : i == months.length - 2
            ? previous
            : _monthStats(months[i], habitId: _habitId, withPlan: false),
    ];
    final rates = [for (final s in stats) s.habitRate];
    return SizedBox(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _headline(_compareText(current, previous)),
          const SizedBox(height: 18),
          SizedBox(
            height: 100 + dfScaled(context, 34),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < months.length; i++)
                  Expanded(
                    child: DfPressable(
                      scale: 0.95,
                      // Also the screen-reader label of the bar.
                      tooltip: stats[i].habitPossible == 0
                          ? _monthName(months[i])
                          : '${_monthName(months[i])}: ${(rates[i] * 100).round()}%',
                      onTap: () => setState(() {
                        _dir = months[i].isBefore(_month) ? -1 : 1;
                        _month = months[i];
                      }),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            DfFitText(
                              stats[i].habitPossible == 0
                                  ? '–'
                                  : '${(rates[i] * 100).round()}',
                              style: dfNum(
                                size: 13,
                                color: AppTheme.text,
                              ),
                            ),
                            const SizedBox(height: 4),
                            TweenAnimationBuilder<double>(
                              tween: Tween(begin: 0, end: rates[i]),
                              duration: AppMotion.of(context,
                                  Duration(milliseconds: 480 + i * 50)),
                              curve: AppMotion.easeOut,
                              builder: (_, v, _) => Container(
                                height: 4 + 76 * v,
                                constraints: const BoxConstraints(maxWidth: 64),
                                decoration: BoxDecoration(
                                  color: i == months.length - 1
                                      ? _accent
                                      : _barColor,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            DfFitText(
                              _monthShort(months[i]),
                              style: TextStyle(
                                fontSize: 13,
                                color: i == months.length - 1
                                    ? AppTheme.text
                                    : AppTheme.text2,
                              ),
                            ),
                          ],
                        ),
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
}

/// Year grid: twelve months with the share of habits done in each.
class _MonthGrid extends StatefulWidget {
  final DateTime selected;
  final DateTime last;
  final double? Function(DateTime month) rateOf;
  const _MonthGrid({
    required this.selected,
    required this.last,
    required this.rateOf,
  });

  @override
  State<_MonthGrid> createState() => _MonthGridState();
}

class _MonthGridState extends State<_MonthGrid> {
  late int _year = widget.selected.year;

  Widget _cell(int m) {
    final month = DateTime(_year, m);
    final future = month.isAfter(widget.last);
    final on = month == widget.selected;
    final rate = future ? null : widget.rateOf(month);
    final fg = on
        ? AppTheme.accentFg
        : future
        ? AppTheme.text3
        : AppTheme.text;
    return Semantics(
      button: !future,
      selected: on,
      child: DfPressable(
        onTap: future ? null : () => Navigator.of(context).pop(month),
        hover: !on,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          height: dfScaled(context, 56),
          decoration: BoxDecoration(
            color: on ? AppTheme.accentFill : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                _monthShort(month),
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
              Text(
                rate == null ? '–' : '${(rate * 100).round()}%',
                style: dfNum(
                  size: 13,
                  weight: FontWeight.w400,
                  color: on ? AppTheme.accentFg : AppTheme.text2,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppTheme.elev,
      insetPadding: const EdgeInsets.all(20),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.rSheet),
        side: BorderSide(color: AppTheme.line),
      ),
      child: Container(
        width: 330,
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  DfIconButton(
                    svg: StudyOsSvgIcons.backSvg,
                    tooltip: tr('Попередній рік', 'Previous year'),
                    onTap: () => setState(() => _year--),
                  ),
                  Expanded(
                    child: Text(
                      '$_year',
                      textAlign: TextAlign.center,
                      style: dfNum(size: 17),
                    ),
                  ),
                  Opacity(
                    opacity: _year < widget.last.year ? 1 : 0.3,
                    child: DfIconButton(
                      svg: StudyOsSvgIcons.chevronRightSvg,
                      tooltip: tr('Наступний рік', 'Next year'),
                      onTap: _year < widget.last.year
                          ? () => setState(() => _year++)
                          : null,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              for (var r = 0; r < 3; r++)
                Row(
                  children: [
                    for (var c = 0; c < 4; c++)
                      Expanded(child: _cell(r * 4 + c + 1)),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Days of one habit: 2 = done, 1 = covered by a met plan, 0 = not done.
class _ThreadPainter extends CustomPainter {
  final List<int> marks;
  final Color color;
  final Color line;
  _ThreadPainter({
    required this.marks,
    required this.color,
    required this.line,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width / marks.length;
    canvas.drawRect(
      Rect.fromLTWH(0, size.height / 2 - 1, size.width, 2),
      Paint()..color = line,
    );
    for (var i = 0; i < marks.length;) {
      final m = marks[i];
      var j = i + 1;
      while (j < marks.length && marks[j] == m) {
        j++;
      }
      if (m > 0) {
        canvas.drawRRect(
          RRect.fromLTRBR(
            i * w,
            0,
            j * w,
            size.height,
            Radius.circular(size.height / 2),
          ),
          Paint()..color = m == 2 ? color : color.withValues(alpha: 0.4),
        );
      }
      i = j;
    }
  }

  @override
  bool shouldRepaint(_ThreadPainter o) =>
      o.color != color || o.line != line || !listEquals(o.marks, marks);
}

class _WeekendPainter extends CustomPainter {
  final DateTime first;
  final int days;
  final Color color;
  _WeekendPainter({
    required this.first,
    required this.days,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width / days, p = Paint()..color = color;
    for (var d = 0; d < days; d++) {
      if ((first.weekday - 1 + d) % 7 < 5) continue;
      canvas.drawRect(Rect.fromLTWH(d * w, 0, w + 0.5, size.height - 18), p);
    }
  }

  @override
  bool shouldRepaint(_WeekendPainter o) =>
      o.first != first || o.days != days || o.color != color;
}
