import '../widgets/df_ui.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/localization/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/logical_date_helper.dart';
import '../../data/services/settings_service.dart';
import '../../data/services/subject_tasks_service.dart';
import '../../data/services/ui_prefs_service.dart';
import '../../domain/models/planner_entities.dart';
import '../widgets/study_os_svg_icons.dart';
import 'schedule_screen.dart';
import 'tasks_screen.dart';

class KpiHubScreen extends StatefulWidget {
  final void Function([String? window]) onOpenSettings;
  final VoidCallback onOpenVoice;
  final int initialSubTab;

  const KpiHubScreen({
    super.key,
    required this.onOpenSettings,
    required this.onOpenVoice,
    this.initialSubTab = 0,
  });

  @override
  State<KpiHubScreen> createState() => _KpiHubScreenState();
}

class _KpiHubScreenState extends State<KpiHubScreen>
    with SingleTickerProviderStateMixin, DfShownOnly<KpiHubScreen>
    implements DfCreatesItems, DfShowsMainView {
  late int _activeSubTab;
  final GlobalKey<ScheduleScreenState> _scheduleKey =
      GlobalKey<ScheduleScreenState>();
  final GlobalKey<TasksScreenState> _tasksKey = GlobalKey<TasksScreenState>();
  late final AnimationController _switchController;
  late final Animation<double> _fadeAnimation;
  late final Animation<Offset> _slideAnimation;

  @override
  void initState() {
    super.initState();
    _activeSubTab = widget.initialSubTab;
    _switchController = AnimationController(
      vsync: this,
      duration: AppMotion.slide,
      value: 1.0,
    );
    final curved =
        _switchController.drive(CurveTween(curve: AppMotion.easeOut));
    _fadeAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(curved);
    _slideAnimation =
        Tween<Offset>(begin: const Offset(0, 0.012), end: Offset.zero)
            .animate(curved);
    SettingsService().addListener(_onSettingsChanged);
    SubjectTasksService().addListener(_onSettingsChanged);
    UiPrefsService().addListener(_onSettingsChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void showMainView() {
    _switchSubTab(0);
    _scheduleKey.currentState?.showToday();
  }

  void _switchSubTab(int tab) {
    if (_activeSubTab == tab) return;
    setState(() => _activeSubTab = tab);
    if (tab == 0) _scheduleKey.currentState?.showToday();
    _switchController.forward(from: 0.0);
  }

  @override
  void dispose() {
    _switchController.dispose();
    SettingsService().removeListener(_onSettingsChanged);
    SubjectTasksService().removeListener(_onSettingsChanged);
    UiPrefsService().removeListener(_onSettingsChanged);
    super.dispose();
  }

  void _onSettingsChanged() => whenShown(_rebuild);

  void _rebuild() => setState(() {});

  @override
  void openCreate() {
    final sched = _scheduleKey.currentState;
    if (!dfIsDesktop(context) && _activeSubTab == 0 && sched != null && sched.selectedWeek == 3) {
      sched.showAddExamDialog();
    } else {
      _tasksKey.currentState?.showAddTaskDialog();
    }
  }

  @override
  Widget build(BuildContext context) {
    trackShown();
    final groupCode = SettingsService().cachedSettings.groupCode;
    final desk = dfIsDesktop(context);
    final tasks = SubjectTasksService().allTasks;
    final sched = _scheduleKey.currentState;
    final week = sched?.selectedWeek ?? 1;
    Widget weekChip(int w) => DfDayChip(
          top: tr('тиж', 'week'),
          main: '$w',
          selected: week == w,
          dots: sched?.currentKpiWeek == w ? 1 : 0,
          semantic: tr('Тиждень $w', 'Week $w'),
          onTap: () => _scheduleKey.currentState?.switchWeek(w),
        );

    final weekChips = [
      weekChip(1),
      weekChip(2),
      DfDayChip(
        top: tr('сесія', 'exams'),
        selected: week == 3,
        onTap: () => _scheduleKey.currentState?.switchWeek(3),
      ),
    ];
    final classes = ScheduleScreen(
      key: _scheduleKey,
      onOpenSettings: widget.onOpenSettings,
      onOpenVoice: widget.onOpenVoice,
      onWeekChanged: () {
        if (mounted) setState(() {});
      },
    );
    final taskList = TasksScreen(
      key: _tasksKey,
      onOpenVoice: widget.onOpenVoice,
      onOpenSettings: widget.onOpenSettings,
    );

    final today = LogicalDateHelper.currentCalendarDate();
    final weekStart = LogicalDateHelper.mondayOf(today);
    final weekEnd = LogicalDateHelper.addDays(weekStart, 7);
    var activeCount = 0;
    var weekTotal = 0;
    var weekDone = 0;
    for (final t in tasks) {
      final isDone = t.status == SubjectTaskStatus.completed;
      if (!isDone) activeCount++;
      if (!t.dueDate.isBefore(weekStart) && t.dueDate.isBefore(weekEnd)) {
        weekTotal++;
        if (isDone) weekDone++;
      }
    }

    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                  desk ? 32 : 16, desk ? 22 : 4, desk ? 32 : 16, 14),
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: desk ? 1020 : 720),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      DfEnter(
                        child: DfHeader(
                          title: groupCode.isNotEmpty
                              ? groupCode
                              : AppStrings.navKpi,
                          actions: [
                            if (weekTotal > 0) ...[
                              DfRing(
                                value: weekDone / weekTotal,
                                size: 42,
                                label: '$weekDone/$weekTotal',
                              ),
                              const SizedBox(width: 6),
                            ],
                            if (groupCode.isNotEmpty) ...[
                              if (desk)
                                DfIconButton(
                                svg: StudyOsSvgIcons.refreshSvg,
                                tooltip:
                                    tr('Оновити розклад', 'Refresh schedule'),
                                onTap: () =>
                                    _scheduleKey.currentState?.reloadSchedule(),
                              ),
                              DfIconButton(
                                svg: StudyOsSvgIcons.filterSlidersSvg,
                                tooltip: tr('Мої предмети', 'My Subjects'),
                                onTap: () => _scheduleKey.currentState
                                    ?.showSubjectSelectorSheet(),
                              ),
                            ],
                            if (desk) ...[
                              DfIconButton(
                                svg: StudyOsSvgIcons.micSvg,
                                tooltip: tr('Швидке додавання', 'Quick add'),
                                onTap: widget.onOpenVoice,
                              ),
                              const SizedBox(width: 6),
                              DfButton(
                                label: tr('Додати', 'Add'),
                                svg: StudyOsSvgIcons.plusSvg,
                                small: true,
                                onTap: openCreate,
                              ),
                            ] else
                              DfIconButton(
                                svg: StudyOsSvgIcons.settingsGearSvg,
                                tooltip: tr('Налаштування', 'Settings'),
                                onTap: widget.onOpenSettings,
                              ),
                          ],
                        ),
                      ),
                      if (!desk) ...[
                        const SizedBox(height: 4),
                        DfEnter(
                          index: 1,
                          child: DfTabs<int>(
                            value: _activeSubTab,
                            onChanged: _switchSubTab,
                            items: [
                              DfSeg(0, tr('Пари', 'Classes')),
                              DfSeg(1, tr('Задачі', 'Tasks'),
                                  count: activeCount > 0 ? activeCount : null),
                            ],
                            chips: weekChips,
                            showChips: _activeSubTab == 0,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: desk
                  ? Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 32),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1020),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                child: _column(
                                  DfColumnHead(tr('Пари', 'Classes'),
                                      chips: weekChips),
                                  classes,
                                ),
                              ),
                              const SizedBox(width: 28),
                              Expanded(
                                child: _column(
                                  DfColumnHead(tr('Задачі', 'Tasks'),
                                      count:
                                          activeCount > 0 ? activeCount : null),
                                  taskList,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  : FadeTransition(
                      opacity: _fadeAnimation,
                      child: SlideTransition(
                        position: _slideAnimation,
                        child: IndexedStack(
                          index: _activeSubTab,
                          children: [classes, taskList],
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _column(Widget head, Widget body) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          head,
          const SizedBox(height: 14),
          Expanded(child: body),
        ],
      );
}
