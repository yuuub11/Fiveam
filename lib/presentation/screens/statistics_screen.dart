import '../../data/services/ui_prefs_service.dart';
import '../widgets/df_ui.dart';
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

final _ukShort = [
  for (final m in DateNames.ukMonthsShort) m[0].toUpperCase() + m.substring(1),
];
const _enShort = DateNames.enMonthsShort;
const _ukWd = DateNames.ukWeekdays;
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
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _filter = 'all');
      });
    }
    final stats = _monthStats(_month, habitId: _habitId);
    final prev = _monthStats(
      DateTime(_month.year, _month.month - 1),
      habitId: _habitId,
    );

    const gap = SizedBox(height: 14);
    // Card order and hidden cards: Settings → Personalization → Analytics.
    Widget? card(String id) => switch (id) {
      'hero' => _hero(stats, prev),
      'metrics' => _metrics(stats),
      'plan' => _habitId == null ? _planCard(stats) : null,
      'weekdays' => RepaintBoundary(child: _weekdays(stats)),
      'heatmap' => RepaintBoundary(child: _heatmap(stats)),
      'months' => RepaintBoundary(child: _monthsCompare(stats, prev)),
      'habits' => _habitId == null && habits.isNotEmpty ? _habitsList() : null,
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
              const SizedBox(width: 14),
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
            titleTrailing: desk ? _monthSwitcher(inHeader: true) : null,
            actions: [
              if (!desk && widget.onOpenSettings != null)
                DfIconButton(
                  svg: StudyOsSvgIcons.settingsGearSvg,
                  tooltip: tr('Налаштування', 'Settings'),
                  onTap: widget.onOpenSettings,
                ),
            ],
          ),
          if (!desk) _monthSwitcher(),
          if (habits.isNotEmpty) _filterChips(habits),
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

  /// [inHeader]: compact, right after the title (desktop). Phones keep a
  /// full row: next to the title it does not fit with 48 dp buttons.
  Widget _monthSwitcher({bool inHeader = false}) {
    final now = _thisMonth();
    final label = _month.year == now.year
        ? _monthName(_month)
        : '${_monthName(_month)} ${_month.year}';
    final text = DfSwitcher(
      child: Text(
        label,
        key: ValueKey(label),
        style: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.3,
          color: AppTheme.text,
        ),
      ),
    );
    return Row(
      mainAxisSize: inHeader ? MainAxisSize.min : MainAxisSize.max,
      children: [
        DfIconButton(
          small: inHeader,
          svg: StudyOsSvgIcons.backSvg,
          tooltip: tr('Попередній місяць', 'Previous month'),
          onTap: () => _shift(-1),
        ),
        inHeader ? text : Expanded(child: Center(child: text)),
        AnimatedOpacity(
          duration: AppMotion.of(context, AppMotion.fast),
          opacity: _isCurrent ? 0.3 : 1,
          child: DfIconButton(
            small: inHeader,
            svg: StudyOsSvgIcons.chevronRightSvg,
            tooltip: tr('Наступний місяць', 'Next month'),
            onTap: _isCurrent ? null : () => _shift(1),
          ),
        ),
      ],
    );
  }

  Widget _filterChips(List<StoredHabit> habits) {
    final desk = dfIsDesktop(context);
    final pad = desk ? 0.0 : 16.0;
    final Widget chips = DfWheelScroll(
      builder: (_, wheel) => SingleChildScrollView(
        controller: wheel,
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: pad),
        child: Row(
          children: [
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: DfChip(
                label: tr('Усі', 'All'),
                selected: _filter == 'all',
                onTap: () => setState(() => _filter = 'all'),
              ),
            ),
            for (final h in habits)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: DfChip(
                  label: h.title,
                  selected: _filter == h.id,
                  dot: _parseColor(h.colorHex),
                  onTap: () => setState(() => _filter = h.id),
                ),
              ),
          ],
        ),
      ),
    );
    // Desktop: inside the content column (the full window width would run
    // under the side bar and past the column, hiding the last chips).
    if (desk) return SizedBox(height: 34, child: chips);
    // Phone: edge to edge, past the page padding.
    return SizedBox(
      height: 34,
      child: OverflowBox(
        maxWidth: double.infinity,
        alignment: Alignment.centerLeft,
        child: SizedBox(
          width: MediaQuery.sizeOf(context).width,
          child: Transform.translate(offset: Offset(-pad, 0), child: chips),
        ),
      ),
    );
  }

  Widget _title(String title, [String? trailing]) => Row(
    children: [
      Expanded(
        child: Text(
          title,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w500,
            color: AppTheme.text,
          ),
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
    final pct = (s.habitRate * 100).round();
    final prevPct = (prev.habitRate * 100).round();
    final diff = pct - prevPct;
    final hasPrev = prev.habitPossible > 0;
    return DfCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              DfCountUp(
                key: ValueKey('hero_${_month.year}_${_month.month}_$_filter'),
                value: pct,
                suffix: '%',
                style: dfNum(size: 52, height: 1, letterSpacing: -2),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  tr('Дисципліна за місяць', 'Discipline this month'),
                  style: TextStyle(fontSize: 13, color: AppTheme.text2),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          DfBar(value: s.habitRate, color: _accent),
          const SizedBox(height: 10),
          Text(
            !hasPrev
                ? tr(
                    'Звичок виконано: ${s.habitDone} з ${s.habitPossible}',
                    'Habits done: ${s.habitDone} of ${s.habitPossible}',
                  )
                : diff == 0
                ? tr(
                    'Так само, як у ${_ukMonthsLoc[prev.month.month - 1]}',
                    'Same as ${_monthName(prev.month)}',
                  )
                : tr(
                    '${diff > 0 ? '+' : ''}$diff% до ${DateNames.ukMonthsGen[prev.month.month - 1]}',
                    '${diff > 0 ? '+' : ''}$diff% vs ${_monthName(prev.month)}',
                  ),
            style: TextStyle(
              fontSize: 13,
              color: !hasPrev || diff == 0
                  ? AppTheme.text2
                  : diff > 0
                  ? AppTheme.success
                  : AppTheme.danger,
              fontFeatures: AppTheme.tabular,
            ),
          ),
        ],
      ),
    );
  }

  Widget _metrics(MonthStats s) {
    Widget cell(String label, String value) => Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.25,
                color: AppTheme.text2,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: dfNum(size: 19),
            ),
          ],
        ),
      ),
    );
    Widget divider() => Container(width: 1, height: 38, color: AppTheme.line);
    return DfCard(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 16),
      child: Row(
        children: [
          cell(tr('Активних днів', 'Active days'), '${s.activeDays}'),
          divider(),
          cell(
            tr('Найдовша серія', 'Best run'),
            '${s.bestRun} ${tr('дн', 'd')}',
          ),
          divider(),
          cell(tr('Виконань', 'Check-ins'), '${s.habitDone}'),
        ],
      ),
    );
  }

  Widget _planCard(MonthStats s) {
    final pct = (s.planRate * 100).round();
    return DfCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _title(
            tr('План на день', 'Daily plan'),
            s.planTotal == 0 ? null : '$pct%',
          ),
          const SizedBox(height: 12),
          DfBar(value: s.planRate),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _tile(
                  tr('Пунктів у плані', 'Plan items'),
                  '${s.planTotal}',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(child: _tile(tr('Виконано', 'Done'), '${s.planDone}')),
              const SizedBox(width: 10),
              Expanded(child: _tile(tr('Завдань', 'Tasks'), '${s.tasksDone}')),
            ],
          ),
        ],
      ),
    );
  }

  Widget _tile(String label, String value) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: AppTheme.surface2,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12, height: 1.25, color: AppTheme.text2),
        ),
        const SizedBox(height: 3),
        Text(value, style: dfNum(size: 18)),
      ],
    ),
  );

  Color _heat(double r) {
    if (r <= 0) return AppTheme.surface2;
    return Color.alphaBlend(
      _accent.withValues(alpha: 0.22 + 0.78 * r),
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
    return DfCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _title(tr('Теплова карта', 'Heat map'), _monthName(_month)),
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
                      style: TextStyle(fontSize: 11, color: AppTheme.text3),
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
                          return const AspectRatio(aspectRatio: 1.25);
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
                            aspectRatio: 1.25,
                            child: Container(
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: cellColor,
                                borderRadius: BorderRadius.circular(6),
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
                                  size: 10.5,
                                  weight: FontWeight.w500,
                                  // From the real cell colour: a light accent
                                  // needs dark digits.
                                  color: future || noData || rate <= 0.55
                                      ? AppTheme.text3
                                      : (cellColor.computeLuminance() > 0.5
                                            ? const Color(0xFF15181C)
                                            : Colors.white),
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
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Text(
                tr('менше', 'less'),
                style: TextStyle(fontSize: 11.5, color: AppTheme.text3),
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
                style: TextStyle(fontSize: 11.5, color: AppTheme.text3),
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
    final best = rates.reduce((a, b) => a > b ? a : b);
    return DfCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _title(tr('Дні тижня', 'Weekdays'), tr('% виконання', '% done')),
          const SizedBox(height: 12),
          SizedBox(
            height: 124,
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
                            Text(
                              s.weekdayPossible[i] == 0
                                  ? ''
                                  : '${(rates[i] * 100).round()}',
                              style: dfNum(
                                size: 11,
                                weight: FontWeight.w400,
                                color: AppTheme.text2,
                              ),
                            ),
                            const SizedBox(height: 4),
                            TweenAnimationBuilder<double>(
                              tween: Tween(begin: 0, end: rates[i]),
                              duration: Duration(milliseconds: 480 + i * 40),
                              curve: AppMotion.easeOut,
                              builder: (_, v, _) => Container(
                                height: 4 + 76 * v,
                                constraints: const BoxConstraints(maxWidth: 34),
                                decoration: BoxDecoration(
                                  color: rates[i] == best && best > 0
                                      ? _accent
                                      : AppTheme.surface3,
                                  borderRadius: const BorderRadius.vertical(
                                    top: Radius.circular(7),
                                    bottom: Radius.circular(3),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              tr(_ukWd[i], _enWd[i]),
                              style: TextStyle(
                                fontSize: 11.5,
                                color: AppTheme.text3,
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
    final best = rates.reduce((a, b) => a > b ? a : b);
    return DfCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _title(
            tr('Порівняння місяців', 'Months compared'),
            tr('дисципліна', 'discipline'),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 124,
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
                            Text(
                              stats[i].habitPossible == 0
                                  ? '–'
                                  : '${(rates[i] * 100).round()}',
                              style: dfNum(
                                size: 11,
                                weight: FontWeight.w400,
                                color: AppTheme.text2,
                              ),
                            ),
                            const SizedBox(height: 4),
                            TweenAnimationBuilder<double>(
                              tween: Tween(begin: 0, end: rates[i]),
                              duration: Duration(milliseconds: 480 + i * 50),
                              curve: AppMotion.easeOut,
                              builder: (_, v, _) => Container(
                                height: 4 + 76 * v,
                                constraints: const BoxConstraints(maxWidth: 38),
                                decoration: BoxDecoration(
                                  color: i == months.length - 1
                                      ? _accent
                                      : rates[i] == best && best > 0
                                      ? _accent.withValues(alpha: 0.45)
                                      : AppTheme.surface3,
                                  borderRadius: const BorderRadius.vertical(
                                    top: Radius.circular(7),
                                    bottom: Radius.circular(3),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              _monthShort(months[i]),
                              style: TextStyle(
                                fontSize: 11.5,
                                color: i == months.length - 1
                                    ? AppTheme.text
                                    : AppTheme.text3,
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

  Widget _habitsList() {
    final habits = HabitsStorageService().startedHabits;
    final monthStats = _monthStats(_month);
    return DfCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _title(tr('Звички за місяць', 'Habits this month')),
          for (final h in habits) ...[
            const SizedBox(height: 12),
            Builder(
              builder: (_) {
                final color = _parseColor(h.colorHex);
                final summary = monthStats.byHabit[h.id];
                final done = summary?.score.done ?? 0;
                final possible = summary?.score.possible ?? 0;
                final rate = summary?.score.rate ?? 0.0;
                final bestRun = summary?.bestRun ?? 0;
                final activeDays = summary?.activeDays ?? 0;
                final streak = _currentStreak(h.id);
                return DfPressable(
                  scale: 0.99,
                  onTap: () => setState(() => _filter = h.id),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 9,
                            height: 9,
                            margin: const EdgeInsets.only(right: 10),
                            decoration: BoxDecoration(
                              color: color,
                              shape: BoxShape.circle,
                            ),
                          ),
                          Expanded(
                            child: Text(
                              h.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                color: AppTheme.text,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '$done/$possible',
                            style: dfNum(
                              size: 12,
                              weight: FontWeight.w400,
                              color: AppTheme.text3,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            '${(rate * 100).round()}%',
                            style: dfNum(size: 13),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      DfBar(value: rate, color: color),
                      const SizedBox(height: 6),
                      // What the old "Overall" tab showed, now for this month.
                      Text(
                        tr(
                          'Серія $streak дн · рекорд за місяць $bestRun дн · активних днів $activeDays',
                          'Streak $streak d · best this month $bestRun d · active days $activeDays',
                        ),
                        style: TextStyle(fontSize: 12, color: AppTheme.text3),
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}
