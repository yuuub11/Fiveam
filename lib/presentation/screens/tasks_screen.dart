import '../../core/utils/logical_date_helper.dart';
import '../../data/services/ui_prefs_service.dart';
import '../widgets/form_draft.dart';
import '../widgets/df_ui.dart';
import '../widgets/cupertino_wheel_time_picker.dart';
import '../widgets/date_picker_sheet.dart';
import 'package:material_ui/material_ui.dart';
import '../widgets/app_toast.dart';
import '../../core/theme/app_theme.dart';
import '../../core/localization/app_strings.dart';
import '../../domain/models/planner_entities.dart';
import '../../data/services/subject_tasks_service.dart';
import '../../data/services/kpi_schedule_service.dart';
import '../../data/services/settings_service.dart';
import '../widgets/study_os_svg_icons.dart';
import '../widgets/app_confirm_dialog.dart';
import '../../core/utils/time_format.dart';
import '../../core/utils/error_log.dart';
import '../../core/utils/text_fold.dart';

class TasksScreen extends StatefulWidget {
  final VoidCallback onOpenVoice;
  final VoidCallback? onOpenSettings;

  const TasksScreen({
    super.key,
    required this.onOpenVoice,
    this.onOpenSettings,
  });

  @override
  State<TasksScreen> createState() => TasksScreenState();
}

class TasksScreenState extends State<TasksScreen>
    with SingleTickerProviderStateMixin, DfShownOnly<TasksScreen> {
  final SubjectTasksService _tasksService = SubjectTasksService();
  final KpiScheduleService _scheduleService = KpiScheduleService();

  List<SubjectTask> _tasks = [];
  List<String> _kpiSubjects = [];
  static const String otherSubjectMarker = '__OTHER__';

  // Two tabs only as requested: 0 = 'Активні', 1 = 'Виконані'
  int _activeTab = 0;

  String _selectedSubjectFilter = 'all';
  bool _isLoading = true;

  /// The first read failed: an empty list would look like "no tasks".
  bool _loadError = false;
  late final AnimationController _switchController;
  late final Animation<double> _fadeAnimation;
  late final Animation<Offset> _slideAnimation;

  @override
  void initState() {
    super.initState();
    UiPrefsService().addListener(_onUiPrefs);
    _switchController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 210),
      value: 1.0,
    );
    final curved =
        _switchController.drive(CurveTween(curve: Curves.easeOutCubic));
    _fadeAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(curved);
    _slideAnimation =
        Tween<Offset>(begin: const Offset(0, 0.015), end: Offset.zero)
            .animate(curved);
    _tasksService.addListener(_onTasksChanged);
    _scheduleService.addListener(_onServicesChanged);
    SettingsService().addListener(_onSettingsChanged);
    _lastSettingsSig = _settingsSig();
    _loadData();
  }

  /// Only the group and the hidden subjects change this list; a theme or
  /// language change must not reload it.
  String _lastSettingsSig = '';

  String _settingsSig() {
    final s = SettingsService().cachedSettings;
    return '${s.groupId}|${s.hiddenSubjects.join('\u0001')}';
  }

  void _onSettingsChanged() {
    if (!mounted) return;
    final sig = _settingsSig();
    if (sig == _lastSettingsSig) {
      setState(() {}); // texts in the new language
      return;
    }
    _lastSettingsSig = sig;
    _loadData();
  }

  void _switchActiveTab(int tab) {
    if (_activeTab == tab) return;
    setState(() => _activeTab = tab);
    _switchController.forward(from: 0.0);
  }

  void _switchSubjectFilter(String filter) {
    if (_selectedSubjectFilter == filter) return;
    setState(() => _selectedSubjectFilter = filter);
    _switchController.forward(from: 0.0);
  }

  void _onUiPrefs() {
    if (mounted) setState(() {});
  }

  /// Tasks swiped to done: hidden at once, before the reload finishes.
  final Set<String> _swipedIds = {};

  bool get _swipeKpi => UiPrefsService().swipes(CompleteSection.kpiTasks);

  Future<void> _kpiSwiped(SubjectTask t) async {
    setState(() => _swipedIds.add(t.id));
    try {
      await _toggleTaskCompletion(t);
    } finally {
      // Shown again when the save failed.
      if (mounted) setState(() => _swipedIds.remove(t.id));
    }
  }

  @override
  void dispose() {
    UiPrefsService().removeListener(_onUiPrefs);
    _switchController.dispose();
    _tasksService.removeListener(_onTasksChanged);
    _scheduleService.removeListener(_onServicesChanged);
    SettingsService().removeListener(_onSettingsChanged);
    super.dispose();
  }

  void _onServicesChanged() {
    if (!mounted) return;
    _loadData();
  }

  /// A task changed: the subject list comes from the schedule, so it is
  /// not built again (that can mean a schedule request).
  void _onTasksChanged() {
    if (!mounted) return;
    whenShown(() => _loadData(subjects: false));
  }

  int _loadSeq = 0;
  bool _loadedOnce = false;

  /// A subject reload was asked and has not reached the screen yet: a
  /// newer task-only load must not drop it.
  bool _subjectsPending = false;

  Future<void> _loadData({bool subjects = true}) async {
    if (subjects) _subjectsPending = true;
    final loadSubjects = _subjectsPending || !_loadedOnce;
    // Spinner only on the first load; later reloads (toggle, sync) keep
    // the list on screen so rows animate instead of flashing.
    if (!_loadedOnce) setState(() => _isLoading = true);
    // Several listeners can start overlapping loads: keep the newest.
    final seq = ++_loadSeq;
    final groupId = SettingsService().cachedSettings.groupId;
    // Independent reads: at the same time.
    // The service keeps the tasks in memory once it has loaded them.
    final List<Object> results;
    try {
      results = await Future.wait([
        _tasksService.isInitialized
            ? Future.value(List<SubjectTask>.of(_tasksService.allTasks))
            : _tasksService.getAllTasks(),
        loadSubjects
            ? _scheduleService.getDistinctSubjects(groupId: groupId)
            : Future.value(_kpiSubjects),
      ]);
    } catch (e) {
      // A failed read must not leave the spinner on for ever.
      ErrorLog.note('KPI TASKS LOAD', e);
      if (mounted && seq == _loadSeq) {
        setState(() {
          _isLoading = false;
          _loadError = !_loadedOnce;
        });
      }
      return;
    }
    final tasks = results[0] as List<SubjectTask>;
    final subjectList = results[1] as List<String>;
    if (mounted && seq == _loadSeq) {
      _loadedOnce = true;
      setState(() {
        _loadError = false;
        _tasks = tasks;
        _kpiSubjects = subjectList;
        if (loadSubjects) _subjectsPending = false;
        // The filter chips also list subjects that only tasks have (custom
        // ones): such a filter is valid too.
        if (_selectedSubjectFilter != 'all' &&
            !_kpiSubjects.contains(_selectedSubjectFilter) &&
            !_tasks.any(
                (t) => t.subjectName.trim() == _selectedSubjectFilter)) {
          _selectedSubjectFilter = 'all';
        }
        _isLoading = false;
      });
    }
  }

  Future<void> _toggleTaskCompletion(SubjectTask task) async {
    final isDone = task.status == SubjectTaskStatus.completed;
    final nextStatus =
        isDone ? SubjectTaskStatus.notStarted : SubjectTaskStatus.completed;

    try {
      await _tasksService.updateTaskStatus(task.id, nextStatus);
    } catch (e) {
      ErrorLog.note('SUBJECT TASK TOGGLE', e);
      if (mounted) {
        AppToast.showError(
            context,
            tr('Не вдалося оновити задачу',
                'Could not update the task'));
      }
    }
  }

  /// Overdue: a set time counts to the minute; the default 23:59 means
  /// "by the end of that day", and a day ends at 05:00 (logical day), so
  /// such a task is overdue only from the next logical day.
  static bool isOverdue(SubjectTask t, DateTime now) {
    final d = t.dueDate;
    if (d.hour == 23 && d.minute == 59) {
      return LogicalDateHelper.daysFromToday(d) < 0;
    }
    return d.isBefore(now);
  }

  Object? _displayKey;
  List<SubjectTask> _cachedDisplay = const [];
  Object? _subjectsKey;
  List<String> _cachedSubjects = const [];

  List<SubjectTask> _computeDisplayTasks(DateTime now) {
    final key = (
      _tasks,
      _activeTab,
      _selectedSubjectFilter,
      now.year,
      now.month,
      now.day,
      now.hour,
      now.minute,
    );
    if (key == _displayKey) return _cachedDisplay;

    final list = _tasks.where((t) {
      final matchesTab = _activeTab == 0
          ? t.status != SubjectTaskStatus.completed
          : t.status == SubjectTaskStatus.completed;
      if (!matchesTab) return false;
      if (_selectedSubjectFilter != 'all' &&
          t.subjectName.trim() != _selectedSubjectFilter) {
        return false;
      }
      return true;
    }).toList();

    // Sort: overdue first in active tab, then by due date
    if (_activeTab == 0) {
      // Once per task, not twice per comparison (n log n calls).
      final overdue = Set<SubjectTask>.identity()
        ..addAll(list.where((t) => isOverdue(t, now)));
      list.sort((a, b) {
        final aOverdue = overdue.contains(a);
        final bOverdue = overdue.contains(b);
        if (aOverdue && !bOverdue) return -1;
        if (!aOverdue && bOverdue) return 1;
        return a.dueDate.compareTo(b.dueDate);
      });
    } else {
      list.sort((a, b) => b.dueDate.compareTo(a.dueDate));
    }

    _displayKey = key;
    _cachedDisplay = list;
    return list;
  }

  List<String> _computeAvailableSubjects() {
    final key = (_kpiSubjects, _tasks);
    if (key == _subjectsKey) return _cachedSubjects;
    final list = {
      ..._kpiSubjects,
      ..._tasks.map((t) => t.subjectName.trim()).where((s) => s.isNotEmpty),
    }.toList()
      ..sort(compareUk);
    _subjectsKey = key;
    _cachedSubjects = list;
    return list;
  }

  static String _fmtDate(DateTime d) =>
      '${pad2(d.day)}.${pad2(d.month)}.${d.year}';

  void showAddTaskDialog() {
    final subjectsList = List<String>.from(_kpiSubjects);
    final titleController = TextEditingController();
    final descController = TextEditingController();
    final customSubjectController = TextEditingController();
    final createShakeKey = GlobalKey<DfShakeState>();
    final draft =
        FormDraft('kpi', {'title': titleController, 'desc': descController});
    // A second tap while the first save runs must not add the task twice.
    var saving = false;
    String selectedSubject =
        subjectsList.isNotEmpty ? subjectsList.first : otherSubjectMarker;
    // Logical days (05:00): "tomorrow" right after midnight is still the
    // day after the current logical day.
    final today = LogicalDateHelper.currentLogicalDate();
    DateTime selectedDate = LogicalDateHelper.addDays(today, 1);
    TimeOfDay selectedTime = const TimeOfDay(hour: 23, minute: 59);

    showDfSheet<void>(
      context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => DfSheetBody(
          title: tr('Нова навчальна задача', 'New study task'),
          showClose: true,
          children: [
            // Subject dropdown
            DfDropdown<String>(
              label: tr('Предмет', 'Subject'),
              value: selectedSubject,
              items: [
                for (final s in subjectsList) (s, s),
                (otherSubjectMarker, tr('Інше', 'Other')),
              ],
              onChanged: (v) => setModalState(() => selectedSubject = v),
            ),
            if (selectedSubject == otherSubjectMarker) ...[
              DfField(
                controller: customSubjectController,
                label: tr('Вкажіть назву дисципліни', 'Specify subject name'),
              ),
            ],
            DfShake(
              key: createShakeKey,
              controller: titleController,
              hint: tr('Додайте назву', 'Add a name'),
              child: DfField(
                controller: titleController,
                label: tr('Назва', 'Title'),
                hint: tr('Лабораторна №2', 'Lab #2'),
              ),
            ),
            DfField(
              controller: descController,
              label: tr('Опис', 'Description'),
              hint: tr('Варіант, вимоги', 'Variant, requirements'),
              maxLines: 2,
            ),
            Row(
              children: [
                Expanded(
                  child: DfPick(
                    label: tr('Дата', 'Date'),
                    svg: StudyOsSvgIcons.calendarSvg,
                    value: _fmtDate(selectedDate),
                    onTap: () async {
                      final picked = await pickDateSheet(
                        ctx,
                        initialDate: selectedDate,
                        firstDate: today,
                        lastDate: LogicalDateHelper.addDays(today, 180),
                      );
                      if (picked != null) {
                        setModalState(() => selectedDate = picked);
                      }
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DfPick(
                    label: tr('Час', 'Time'),
                    svg: StudyOsSvgIcons.clockHourSvg,
                    value: hhmm(selectedTime.hour, selectedTime.minute),
                    onTap: () async {
                      final picked = await CupertinoWheelTimePicker.show(
                        ctx,
                        initialTime: selectedTime,
                      );
                      if (picked != null) {
                        setModalState(() => selectedTime = picked);
                      }
                    },
                  ),
                ),
              ],
            ),
            DfButton(
              expand: true,
              kind: DfButtonKind.primary,
              label: tr('Створити задачу', 'Create Task'),
              onTap: () async {
                if (titleController.text.trim().isEmpty) {
                  createShakeKey.currentState?.shake();
                  return;
                }
                if (saving) return;
                saving = true;
                final fullDue = DateTime(
                  selectedDate.year,
                  selectedDate.month,
                  selectedDate.day,
                  selectedTime.hour,
                  selectedTime.minute,
                );

                final resolvedSubject = selectedSubject == otherSubjectMarker
                    ? (customSubjectController.text.trim().isNotEmpty
                          ? customSubjectController.text.trim()
                          : tr('Інше', 'Other'))
                    : selectedSubject;

                final newTask = SubjectTask(
                  id: 'task_${DateTime.now().millisecondsSinceEpoch}',
                  subjectName: resolvedSubject,
                  title: titleController.text.trim(),
                  description: descController.text.trim().isNotEmpty
                      ? descController.text.trim()
                      : null,
                  dueDate: fullDue,
                  status: SubjectTaskStatus.notStarted,
                  createdAt: DateTime.now(),
                );

                final nav = Navigator.of(ctx);
                try {
                  await _tasksService.addTask(newTask);
                } catch (e) {
                  // Storage failed: the sheet stays open with the text.
                  ErrorLog.note('SUBJECT TASK ADD', e);
                  saving = false;
                  if (ctx.mounted) {
                    AppToast.showError(
                      ctx,
                      tr(
                        'Не вдалося зберегти. Спробуйте ще раз.',
                        'Could not save. Try again.',
                      ),
                    );
                  }
                  return;
                }
                // The list reloads from the service listener.
                if (mounted && ctx.mounted) nav.pop();
              },
            ),
          ],
        ),
      ),
    ).whenComplete(() {
      draft.close();
      disposeAfterClose(
          [titleController, descController, customSubjectController]);
    });
  }

  void showEditTaskDialog(SubjectTask task) {
    var saving = false;
    final subjectsList = List<String>.from(_kpiSubjects);
    final titleController = TextEditingController(text: task.title);
    final editShakeKey = GlobalKey<DfShakeState>();
    final descController = TextEditingController(text: task.description ?? '');
    final isCustomSubject = !subjectsList.contains(task.subjectName);
    final customSubjectController = TextEditingController(
      text: isCustomSubject ? task.subjectName : '',
    );
    String selectedSubject =
        isCustomSubject ? otherSubjectMarker : task.subjectName;
    DateTime selectedDate = task.dueDate;
    TimeOfDay selectedTime = TimeOfDay.fromDateTime(task.dueDate);

    showDfSheet<void>(
      context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => DfSheetBody(
          title: tr('Редагувати задачу', 'Edit task'),
          trailing: DfIconButton(
            svg: StudyOsSvgIcons.trashSvg,
            color: AppTheme.danger,
            tooltip: tr('Видалити задачу', 'Delete task'),
            onTap: () async {
              if (saving) return;
              final confirmed = await AppConfirmDialog.show(
                ctx,
                title: tr(
                  'Ви точно хочете видалити?',
                  'Are you sure you want to delete?',
                ),
                message: task.title,
              );
              if (confirmed != true) return;
              if (!ctx.mounted) return;
              saving = true;
              final nav = Navigator.of(ctx);
              try {
                await _tasksService.deleteTask(task.id);
              } catch (e) {
                ErrorLog.note('SUBJECT TASK DELETE', e);
                saving = false;
                if (ctx.mounted) {
                  AppToast.showError(
                    ctx,
                    tr(
                      'Не вдалося видалити задачу',
                      'Could not delete the task',
                    ),
                  );
                }
                return;
              }
              if (mounted && ctx.mounted) nav.pop();
            },
          ),
          showClose: true,
          children: [
            // Subject dropdown
            DfDropdown<String>(
              label: tr('Предмет', 'Subject'),
              value: selectedSubject,
              items: [
                for (final s in subjectsList) (s, s),
                (otherSubjectMarker, tr('Інше', 'Other')),
              ],
              onChanged: (v) => setModalState(() => selectedSubject = v),
            ),
            if (selectedSubject == otherSubjectMarker) ...[
              DfField(
                controller: customSubjectController,
                label: tr('Вкажіть назву дисципліни', 'Specify subject name'),
              ),
            ],
            DfShake(
              key: editShakeKey,
              controller: titleController,
              hint: tr('Додайте назву', 'Add a name'),
              child: DfField(
                controller: titleController,
                label: tr('Назва', 'Title'),
              ),
            ),
            DfField(
              controller: descController,
              label: tr('Опис', 'Description'),
              hint: tr('Варіант, вимоги', 'Variant, requirements'),
              maxLines: 2,
            ),
            Row(
              children: [
                Expanded(
                  child: DfPick(
                    label: tr('Дата', 'Date'),
                    svg: StudyOsSvgIcons.calendarSvg,
                    value: _fmtDate(selectedDate),
                    onTap: () async {
                      // A task due more than a year ago (or later)
                      // must still open: the range covers its date,
                      // or the picker fails its own check.
                      final now = LogicalDateHelper.currentLogicalDate();
                      final yearAgo = LogicalDateHelper.addDays(now, -365);
                      final yearOn = LogicalDateHelper.addDays(now, 365);
                      final picked = await pickDateSheet(
                        ctx,
                        initialDate: selectedDate,
                        firstDate: selectedDate.isBefore(yearAgo)
                            ? selectedDate
                            : yearAgo,
                        lastDate: selectedDate.isAfter(yearOn)
                            ? selectedDate
                            : yearOn,
                      );
                      if (picked != null) {
                        setModalState(() => selectedDate = picked);
                      }
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DfPick(
                    label: tr('Час', 'Time'),
                    svg: StudyOsSvgIcons.clockHourSvg,
                    value: hhmm(selectedTime.hour, selectedTime.minute),
                    onTap: () async {
                      final picked = await CupertinoWheelTimePicker.show(
                        ctx,
                        initialTime: selectedTime,
                      );
                      if (picked != null) {
                        setModalState(() => selectedTime = picked);
                      }
                    },
                  ),
                ),
              ],
            ),
            DfButton(
              expand: true,
              label: tr('Зберегти зміни', 'Save Changes'),
              onTap: () async {
                if (titleController.text.trim().isEmpty) {
                  editShakeKey.currentState?.shake();
                  return;
                }
                // A second tap while saving must not pop twice.
                if (saving) return;
                saving = true;
                final fullDue = DateTime(
                  selectedDate.year,
                  selectedDate.month,
                  selectedDate.day,
                  selectedTime.hour,
                  selectedTime.minute,
                );

                final effectiveSubject = selectedSubject == otherSubjectMarker
                    ? (customSubjectController.text.trim().isNotEmpty
                          ? customSubjectController.text.trim()
                          : tr('Інше', 'Other'))
                    : selectedSubject;

                // Read the current copy: a completion from sync or
                // another device must not be undone by this save.
                final matches = _tasksService.allTasks
                    .where((t) => t.id == task.id)
                    .toList();
                final base = matches.isEmpty ? task : matches.first;
                final updated = base.copyWith(
                  title: titleController.text.trim(),
                  description: descController.text.trim().isNotEmpty
                      ? descController.text.trim()
                      : null,
                  // An emptied field removes the description.
                  clearDescription: descController.text.trim().isEmpty,
                  subjectName: effectiveSubject,
                  dueDate: fullDue,
                );

                final nav = Navigator.of(ctx);
                try {
                  await _tasksService.updateTask(updated);
                } catch (e) {
                  ErrorLog.note('SUBJECT TASK UPDATE', e);
                  saving = false;
                  if (ctx.mounted) {
                    AppToast.showError(
                      ctx,
                      tr(
                        'Не вдалося зберегти. Спробуйте ще раз.',
                        'Could not save. Try again.',
                      ),
                    );
                  }
                  return;
                }
                // The list reloads from the service listener.
                if (mounted && ctx.mounted) nav.pop();
              },
            ),
          ],
        ),
      ),
    ).whenComplete(() => disposeAfterClose([titleController, descController, customSubjectController]));
  }

  @override
  Widget build(BuildContext context) {
    trackShown();
    var activeCount = 0;
    var completedCount = 0;
    for (final t in _tasks) {
      if (t.status == SubjectTaskStatus.completed) {
        completedCount++;
      } else {
        activeCount++;
      }
    }
    final now = LogicalDateHelper.clock();
    final displayList = _computeDisplayTasks(now);
    final allAvailableSubjects = _computeAvailableSubjects();

    final desk = dfIsDesktop(context);
    final pad = desk ? 32.0 : 16.0;

    Widget list() {
      if (_isLoading) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(40),
            child: SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                  strokeWidth: 2.5, color: AppTheme.primaryAccent),
            ),
          ),
        );
      }
      if (_loadError) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DfEmpty(
              svg: StudyOsSvgIcons.alertTriangleSvg,
              title: tr('Не вдалося прочитати задачі', 'Could not read the tasks'),
              text: tr('Вони лишилися на пристрої.', 'They are still on the device.'),
            ),
            const SizedBox(height: 12),
            DfButton(
              label: tr('Спробувати ще раз', 'Try again'),
              kind: DfButtonKind.secondary,
              onTap: _loadData,
            ),
          ],
        );
      }
      if (displayList.isEmpty) {
        return DfEmpty(
          svg: StudyOsSvgIcons.checkSvg,
          title: _activeTab == 0
              ? tr('Усі задачі виконано', 'All tasks completed')
              : tr('Немає виконаних задач', 'No completed tasks yet'),
          text: _activeTab == 0
              ? tr('Нові задачі зʼявляться тут', 'New tasks will appear here')
              : null,
        );
      }
      return DfCard(
        child: RepaintBoundary(
          child: AnimatedSize(
            duration: AppMotion.of(context, AppMotion.slow),
            curve: AppMotion.easeOut,
            alignment: Alignment.topCenter,
            child: DfAnimatedColumn<SubjectTask>(
              items: _swipedIds.isEmpty
                  ? displayList
                  : displayList
                      .where((t) => !_swipedIds.contains(t.id))
                      .toList(),
              idOf: (t) => t.id,
              itemBuilder: (_, t) => DfSwipeDone(
                itemKey: ValueKey('swipe_kpi_${t.id}'),
                enabled: _swipeKpi &&
                    t.status != SubjectTaskStatus.completed &&
                    !_swipedIds.contains(t.id),
                onDone: () => _kpiSwiped(t),
                child: _buildTaskCard(t, now),
              ),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: RefreshIndicator(
        onRefresh: _loadData,
        color: AppTheme.primaryAccent,
        backgroundColor: AppTheme.elev,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 130),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 720 + pad * 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (allAvailableSubjects.length > 1) ...[
                    DfEnter(
                        index: 2,
                        child: DfWheelScroll(
                            builder: (_, wheel) => SingleChildScrollView(
                                  controller: wheel,
                                  scrollDirection: Axis.horizontal,
                                  padding:
                                      EdgeInsets.symmetric(horizontal: pad),
                                  child: Row(
                                    children: [
                                      for (final s in [
                                        'all',
                                        ...allAvailableSubjects
                                      ])
                                        Padding(
                                          padding:
                                              const EdgeInsets.only(right: 8),
                                          child: DfChip(
                                            label: s == 'all'
                                                ? tr('Усі', 'All')
                                                : s,
                                            selected:
                                                _selectedSubjectFilter == s,
                                            onTap: () =>
                                                _switchSubjectFilter(s),
                                          ),
                                        ),
                                    ],
                                  ),
                                ))),
                    const SizedBox(height: 14),
                  ],
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: pad),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        DfEnter(
                            index: 3,
                            child: DfSegmented<int>.small(
                              value: _activeTab,
                              onChanged: _switchActiveTab,
                              items: [
                                DfSeg(0, AppStrings.activeTab,
                                    count: activeCount),
                                DfSeg(1, AppStrings.completedTab,
                                    count: completedCount),
                              ],
                            )),
                        const SizedBox(height: 14),
                        DfEnter(
                            index: 4,
                            child: FadeTransition(
                              opacity: _fadeAnimation,
                              child: SlideTransition(
                                position: _slideAnimation,
                                child: list(),
                              ),
                            )),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTaskCard(SubjectTask task, DateTime now) {
    final isDone = task.status == SubjectTaskStatus.completed;
    final isOverdue = !isDone && TasksScreenState.isOverdue(task, now);

    // Days count from the logical day (starts at 05:00), not from midnight.
    final diffDays = LogicalDateHelper.daysFromToday(task.dueDate);

    String daysRemainingText;
    Color daysRemainingColor;

    if (isDone) {
      daysRemainingText = tr('Виконано', 'Done');
      daysRemainingColor = AppTheme.text2;
    } else if (isOverdue) {
      final daysPast = -diffDays;
      // Due earlier on this logical day: overdue by hours, not by a day.
      daysRemainingText =
          daysPast <= 0 ? tr('Сьогодні', 'Today') : '-${daysCount(daysPast)}';
      daysRemainingColor =
          AppTheme.danger; // Pleasant soft rose-red for overdue
    } else {
      daysRemainingText = switch (diffDays) {
        0 => tr('сьогодні', 'today'),
        1 => tr('завтра', 'tomorrow'),
        _ => daysCount(diffDays),
      };
      // Muted warm amber/yellow for 2 days or less.
      daysRemainingColor = diffDays <= 2 ? AppTheme.warning : AppTheme.text2;
    }

    final dateLabel = tr('до ${formatShortDate(task.dueDate)}',
        'By ${formatShortDate(task.dueDate)}');

    return DfRow(
      key: ValueKey(task.id),
      padding: EdgeInsets.fromLTRB(_swipeKpi && !isDone ? 16 : 4, 8, 16, 8),
      onTap: () => showEditTaskDialog(task),
      // Swipe mode: no box on open tasks; done ones can be unticked.
      leading: _swipeKpi && !isDone
          ? null
          : DfCheckbox(
              value: isDone,
              round: true,
              color: AppTheme.success,
              onTap: () => _toggleTaskCompletion(task),
            ),
      body: DfRowText(
        overline: task.subjectName.trim(),
        overlineColor: AppTheme.violet,
        title: task.title,
        done: isDone,
        subtitle: task.description?.trim(),
      ),
      trailing: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(daysRemainingText,
                style: dfNum(size: 14, color: daysRemainingColor)),
            const SizedBox(height: 2),
            Text(
              dateLabel,
              style: TextStyle(
                fontSize: 12.5,
                color: isOverdue ? AppTheme.danger : AppTheme.text2,
                fontFeatures: AppTheme.tabular,
              ),
            ),
          ],
      ),
    );
  }
}
