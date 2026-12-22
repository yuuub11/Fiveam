import '../../domain/models/google_calendar_event_item.dart';
import '../../data/services/external_calendar_service.dart';
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart'
    show
        DelayedMultiDragGestureRecognizer,
        MultiDragGestureRecognizer,
        kLongPressTimeout;
import '../../data/services/ui_prefs_service.dart';
import '../widgets/form_draft.dart';
import '../widgets/category_picker.dart';
import 'habits_screen.dart' show openNewHabitEditor;
import '../widgets/df_ui.dart';
import '../widgets/plan_calendar.dart';
import 'dart:async';
import 'package:material_ui/material_ui.dart';
import '../../core/localization/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/planner_entities.dart';
import '../../data/services/settings_service.dart';
import '../../data/services/tasks_storage_service.dart';
import '../../data/services/habits_storage_service.dart';
import '../../core/utils/logical_date_helper.dart';
import '../../core/utils/stable_hash.dart';
import '../widgets/app_toast.dart';
import '../widgets/app_confirm_dialog.dart';
import '../widgets/study_os_svg_icons.dart';
import '../widgets/cupertino_wheel_time_picker.dart';
import '../../data/services/android_widget_service.dart';
import '../../core/utils/time_format.dart';
import '../../core/utils/color_hex.dart';
import '../../core/localization/date_names.dart';
import '../../core/utils/server_clock.dart';

part 'plan/plan_models.dart';
part 'plan/slot_editor.dart';

class DailyTasksScreen extends StatefulWidget {
  final VoidCallback onOpenVoice;
  final VoidCallback? onOpenSettings;
  final int initialViewMode;

  const DailyTasksScreen({
    super.key,
    required this.onOpenVoice,
    this.onOpenSettings,
    this.initialViewMode = 0,
  });

  @override
  State<DailyTasksScreen> createState() => _DailyTasksScreenState();
}

class _DailyTasksScreenState extends State<DailyTasksScreen>
    with
        SingleTickerProviderStateMixin,
        DfReplayListener<DailyTasksScreen>,
        DfShownOnly<DailyTasksScreen>
    implements DfCreatesItems, DfShowsMainView {
  final SettingsService _settingsService = SettingsService();

  // 0 = Розклад дня, 1 = Завдання
  int _mainViewMode = 0;

  // 0 = Сьогодні, 1 = Завтра
  int _selectedDayTab = 0;

  DateTime get _selectedLogicalDate => _selectedDayTab == 0
      ? LogicalDateHelper.currentLogicalDate()
      : LogicalDateHelper.nextLogicalDate();

  String get _activeDate => LogicalDateHelper.formatKey(_selectedLogicalDate);

  // For tasks sub-mode: 0 = На сьогодні, 1 = На тиждень
  int _tasksSubMode = 0;
  late final AnimationController _switchController;
  late final Animation<double> _fadeAnimation;
  late final Animation<Offset> _slideAnimation;

  String _searchQuery = '';

  /// How many task cards are built per list; more come on scroll. All at once
  /// took
  /// 1.4 s with 300 tasks.
  static const _taskPage = 20;
  int _taskLimit = _taskPage;

  /// True when a list has more tasks than are built now.
  bool _moreTasks = false;

  bool _maybeShowMoreTasks(ScrollNotification n) {
    if (_moreTasks &&
        n.depth == 0 &&
        n.metrics.axis == Axis.vertical &&
        n.metrics.extentAfter < 1000) {
      _moreTasks = false; // one step per frame
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _taskLimit += _taskPage);
      });
    }
    return false;
  }

  Timer? _searchDebounce;

  /// Redraws at each new minute: the "Зараз" badge and the red time line
  /// read the clock in build and stood still before.
  Timer? _minuteTicker;

  void _startMinuteTicker() {
    final now = DateTime.now();
    final toNext = Duration(
      seconds: 60 - now.second,
      milliseconds: -now.millisecond,
    );
    _minuteTicker = Timer(toNext, () {
      // Hidden tab: no rebuild; showing the tab rebuilds it anyway.
      if (mounted && isShown) setState(() {});
      _minuteTicker = Timer.periodic(const Duration(minutes: 1), (_) {
        if (mounted && isShown) setState(() {});
      });
    });
  }

  final TextEditingController _searchController = TextEditingController();

  // User goals (Weekly + Monthly shown in tasks tab)
  String _weeklyGoal = SettingsService.defaultWeeklyGoal;
  String _monthlyGoal = SettingsService.defaultMonthlyGoal;

  // Schedule timeline items (clean slate from 0)
  List<_ScheduleSlotModel> _scheduleSlots = [];

  // Daily & Weekly task items (clean slate from 0)
  List<_DailyTaskViewModel> _displayTasks = [];

  // Animation tracking sets
  final Set<String> _completingTaskIds = {};
  final Set<String> _completingSlotIds = {};

  // Expandable completed sections toggles (visible by default so tasks don't vanish)
  bool _showCompletedSlots = false;
  bool _showCompletedTasks = false;

  @override
  void initState() {
    super.initState();
    _startMinuteTicker();
    UiPrefsService().addListener(_onUiPrefs);
    ExternalCalendarService().addListener(_onTasksStorageChanged);
    ExternalCalendarService().loadDone();
    _mainViewMode = widget.initialViewMode;
    _switchController = AnimationController(
      vsync: this,
      duration: AppMotion.slide,
      value: 1.0,
    );
    final curved = _switchController.drive(
      CurveTween(curve: AppMotion.easeOut),
    );
    _fadeAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(curved);
    _slideAnimation = Tween<Offset>(
      begin: const Offset(0, 0.012),
      end: Offset.zero,
    ).animate(curved);
    _loadUserGoal();
    TasksStorageService().addListener(_onTasksStorageChanged);
    _settingsService.addListener(_onSettingsChanged);
    TasksStorageService().checkAndPurgeCompletedPastTasks();
    _loadFromTasksStorage();
    AndroidWidgetService().requestUpdate();
  }

  /// Widget tap: the day plan.
  @override
  void showMainView() => _switchMainViewMode(0);

  void _switchMainViewMode(int mode) {
    if (_mainViewMode == mode) return;
    setState(() => _mainViewMode = mode);
    _switchController.forward(from: 0.0);
  }

  void _switchTasksSubMode(int mode) {
    if (_tasksSubMode == mode) return;
    // Only the list below the switch animates; goals, switch and search stay put.
    setState(() {
      _tasksSubMode = mode;
      _taskLimit = _taskPage;
    });
  }

  /// The tab was opened again: show today in the schedule and the tasks.
  @override
  void onReplay() {
    _switchDayTab(0);
    _switchTasksSubMode(0);
  }

  void _switchDayTab(int tab) {
    if (_selectedDayTab == tab) return;
    // Today <-> tomorrow: the list changes at once, with no fade.
    setState(() {
      _selectedDayTab = tab;
    });
    _loadFromTasksStorage();
  }

  void _onUiPrefs() => whenShown(_rebuild);

  void _rebuild() => setState(() {});

  @override
  void dispose() {
    _minuteTicker?.cancel();
    _searchDebounce?.cancel();
    UiPrefsService().removeListener(_onUiPrefs);
    ExternalCalendarService().removeListener(_onTasksStorageChanged);
    _switchController.dispose();
    TasksStorageService().removeListener(_onTasksStorageChanged);
    _settingsService.removeListener(_onSettingsChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _onSettingsChanged() {
    if (!mounted) return;
    // Goals changed in Settings or by sync show here at once.
    final s = _settingsService.cachedSettings;
    setState(() {
      _weeklyGoal = SettingsService.sanitizeWeeklyGoal(s.weeklyGoal);
      _monthlyGoal = SettingsService.sanitizeMonthlyGoal(s.monthlyGoal);
    });
  }

  void _onTasksStorageChanged() {
    // Hidden tab: the lists are made again when the tab is shown.
    whenShown(_loadFromTasksStorage);
  }

  void _loadFromTasksStorage() {
    final curLogDate = _activeDate;
    final store = TasksStorageService();

    final slots =
        store
            .slotsForDate(curLogDate)
            .map((s) => _ScheduleSlotModel.fromItem(s))
            .toList()
          ..addAll(_calendarSlots(curLogDate))
          ..sort(
            (a, b) => LogicalDateHelper.compareTimes(a.startTime, b.startTime),
          );
    final shadowed = store.shadowedBySlotTest();
    final tasks = store.allTasks
        .where((t) =>
            t.scheduledTime == null &&
            !shadowed(t) &&
            !TasksStorageService.isDoneOnPastDay(t))
        .map((t) => _DailyTaskViewModel.fromTaskItem(t))
        .toList();

    setState(() {
      _scheduleSlots = slots;
      _displayTasks = tasks;
    });
  }

  Future<void> _loadUserGoal() async {
    try {
      final s = await _settingsService.getSettings();
      if (mounted) {
        setState(() {
          _weeklyGoal = SettingsService.sanitizeWeeklyGoal(s.weeklyGoal);
          _monthlyGoal = SettingsService.sanitizeMonthlyGoal(s.monthlyGoal);
        });
      }
    } catch (_) {}
  }

  /// Default weekly deadline: the end of the logical day a week from today
  /// (as a picked date, 23:59).
  static DateTime _defaultWeeklyDeadline() {
    final d = LogicalDateHelper.addDays(
      LogicalDateHelper.currentLogicalDate(),
      7,
    );
    return DateTime(d.year, d.month, d.day, 23, 59);
  }

  /// Saves only the goal that was edited: the other one may have changed
  /// in Settings or by sync since this screen read it.
  Future<void> _saveUserGoal({required bool weekly}) async {
    try {
      final s = await _settingsService.getSettings();
      await _settingsService.saveSettings(
        weekly
            ? s.copyWith(weeklyGoal: _weeklyGoal)
            : s.copyWith(monthlyGoal: _monthlyGoal),
      );
    } catch (_) {}
  }

  Future<void> _toggleTaskWithAnimation(String taskId) async {
    final i = _displayTasks.indexWhere((t) => t.id == taskId);
    if (i == -1) return; // removed by a sync reload meanwhile
    // A second tap during the 260 ms animation must not toggle it back.
    if (_completingTaskIds.contains(taskId)) return;
    final task = _displayTasks[i];
    if (!task.isCompleted) {
      setState(() => _completingTaskIds.add(taskId));
      await Future.delayed(const Duration(milliseconds: 260));
      if (!mounted) {
        // Closed meanwhile: the tap still counts.
        _completingTaskIds.remove(taskId);
        await _storeToggleTask(taskId);
        return;
      }
      setState(() {
        _completingTaskIds.remove(taskId);
        task.isCompleted = true;
      });
      await _storeToggleTask(taskId);
    } else {
      setState(() {
        task.isCompleted = false;
      });
      await _storeToggleTask(taskId);
    }
  }

  bool get _swipePlan => UiPrefsService().swipes(CompleteSection.plan);

  /// Tap mode: "Change order" shows drag handles on the active tasks.
  bool _reorderTasks = false;

  /// A task was dragged in [shown]: the new order is saved and the list
  /// switches to the manual order (Personalization → Plan → Task order).
  Future<void> _reorderTask(
    List<_DailyTaskViewModel> shown,
    int from,
    int to,
  ) async {
    // [to] is already the index after removing [from] (onReorderItem).
    final ids = shown.map((t) => t.id).toList();
    final next = reorderedFullList(
      full: [
        for (final t in _sortTasks(_displayTasks)) t.id,
        ...TasksStorageService().taskOrder,
      ],
      shown: ids,
      from: from,
      to: to,
    );
    // setTaskOrder updates the order in memory at once; the rebuild then
    // shows the dropped task in its new place without a jump back.
    final saved = TasksStorageService().setTaskOrder(next);
    final toManual = UiPrefsService().taskSort != 'manual'
        ? UiPrefsService().setTaskSort('manual')
        : Future<void>.value();
    setState(() {});
    await Future.wait([saved, toManual]);
  }

  bool get _swipeTasks => UiPrefsService().swipes(CompleteSection.tasks);

  void _slotSwiped(_ScheduleSlotModel slot) {
    setState(() => slot.isDone = true);
    _toggleSlotStore(slot);
  }

  static const _calPrefix = 'gcal_';

  /// Calendar events by plan-row id (rows that are calendar events).
  final Map<String, GoogleCalendarEventItem> _calEvents = {};

  /// Timed events of the connected calendar as rows of the day plan
  /// (Personalization → Calendar in the day plan). Fiveam's own events are
  /// the plan items themselves, so they are left out. No colour.
  List<_ScheduleSlotModel> _calendarSlots(String dayKey) {
    _calEvents.clear();
    final ui = UiPrefsService();
    final svc = ExternalCalendarService();
    if (!ui.calendarInPlan || svc.source == CalendarSource.none) return [];
    final day = DateTime.tryParse(dayKey);
    if (day == null) return [];
    // With the source and reset count: after a switch (Google, phone) or an
    // account change the month is asked for again.
    final monthKey =
        '${svc.source.name}|${svc.generation}|${day.year}-${day.month}';
    if (_calMonthAsked != monthKey) {
      _calMonthAsked = monthKey;
      WidgetsBinding.instance.addPostFrameCallback((_) => svc.ensureMonth(day));
    }
    final out = <_ScheduleSlotModel>[];
    for (final e in svc.eventsOn(day)) {
      if (e.isFromApp || e.isAllDay || e.start == null) continue;
      final id = '$_calPrefix${e.id}';
      _calEvents[id] = e;
      final end = e.end ?? e.start!.add(const Duration(hours: 1));
      final m = _ScheduleSlotModel(
        id: id,
        startTime: hhmmOf(e.start!),
        endTime: hhmmOf(end),
        title: e.summary.isEmpty ? tr('(без назви)', '(no title)') : e.summary,
        category: '',
        icon: Icons.event,
        color: AppTheme.text3,
        alarmEnabled: false,
        description: (e.description ?? '').trim(),
        location: e.location ?? '',
      );
      m.isDone = svc.isDone(dayKey, e.id);
      out.add(m);
    }
    return out;
  }

  bool _isCalendarRow(_ScheduleSlotModel s) => s.id.startsWith(_calPrefix);

  /// Saves a tick: plan items in the plan, calendar rows on this device.
  Future<void> _toggleSlotStore(_ScheduleSlotModel slot) async {
    if (_isCalendarRow(slot)) {
      await ExternalCalendarService().toggleDone(
        _activeDate,
        slot.id.substring(_calPrefix.length),
      );
      return;
    }
    await TasksStorageService().toggleScheduleSlot(slot.id);
  }

  void _taskSwiped(_DailyTaskViewModel task) {
    setState(() => task.isCompleted = true);
    _storeToggleTask(task.id);
  }

  /// Deletes a task; false (with a message) when the save failed.
  Future<bool> _storeDeleteTask(String taskId) async {
    try {
      await TasksStorageService().deleteTask(taskId);
      return true;
    } catch (e) {
      debugPrint('[DAILY TASKS] delete not saved: $e');
      if (mounted) {
        AppToast.showError(
          context,
          tr('Не вдалося видалити задачу', 'Could not delete the task'),
        );
      }
      return false;
    }
  }

  /// Saves a task tick. A failed save puts the stored state back (the
  /// store reloads and the lists follow); the error must not escape.
  Future<void> _storeToggleTask(String taskId) async {
    try {
      await TasksStorageService().toggleTask(taskId);
    } catch (e) {
      debugPrint('[DAILY TASKS] toggle not saved: $e');
      if (mounted) _loadFromTasksStorage();
    }
  }

  Future<void> _toggleSlotWithAnimation(_ScheduleSlotModel slot) async {
    // A second tap during the 260 ms animation must not toggle it back.
    if (_completingSlotIds.contains(slot.id)) return;
    if (!slot.isDone) {
      setState(() => _completingSlotIds.add(slot.id));
      await Future.delayed(const Duration(milliseconds: 260));
      if (!mounted) {
        _completingSlotIds.remove(slot.id);
        await _toggleSlotStore(slot);
        return;
      }
      setState(() {
        _completingSlotIds.remove(slot.id);
        slot.isDone = true;
      });
      await _toggleSlotStore(slot);
    } else {
      setState(() {
        slot.isDone = false;
      });
      await _toggleSlotStore(slot);
    }
  }

  void _editWeeklyGoal() => _editGoal(isWeekly: true);
  void _editMonthlyGoal() => _editGoal(isWeekly: false);

  void _editGoal({required bool isWeekly}) {
    // Only the real goal goes into the field; the prompt is a hint that
    // disappears with the first letter.
    final controller = TextEditingController(
      text: isWeekly ? _weeklyGoal : _monthlyGoal,
    );
    showAppDialog(
      barrierColor: AppTheme.scrim,
      context: context,
      animationStyle: AppTheme.dialogAnimation,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.elev,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          isWeekly
              ? AppStrings.weeklyGoalDialogTitle
              : AppStrings.monthlyGoalDialogTitle,
          style: TextStyle(color: AppTheme.text, fontWeight: FontWeight.w600),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isWeekly
                  ? AppStrings.weeklyGoalDialogDesc
                  : AppStrings.monthlyGoalDialogDesc,
              style: TextStyle(color: AppTheme.text2, fontSize: 12),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              style: TextStyle(color: AppTheme.text, fontSize: 14),
              maxLines: 2,
              autofocus: true,
              decoration: InputDecoration(
                hintText: isWeekly
                    ? tr(
                        'Вкажіть ціль на цей тиждень...',
                        'Set your weekly goal...',
                      )
                    : tr(
                        'Вкажіть ціль на цей місяць...',
                        'Set your monthly goal...',
                      ),
                filled: true,
                fillColor: AppTheme.field,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppTheme.rCtl),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              AppStrings.cancel,
              style: TextStyle(color: AppTheme.text2),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.accentFill,
            ),
            onPressed: () {
              // An empty field clears the goal.
              final text = controller.text.trim();
              setState(() {
                if (isWeekly) {
                  _weeklyGoal = text;
                } else {
                  _monthlyGoal = text;
                }
              });
              _saveUserGoal(weekly: isWeekly);
              Navigator.pop(ctx);
            },
            child: Text(
              AppStrings.save,
              style: TextStyle(
                color: AppTheme.text,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    ).whenComplete(() => disposeAfterClose([controller]));
  }

  static String _formatTimeDisplay(String? raw) =>
      normalizeHhmm(raw, empty: '');

  void _showEditScheduleSlotDialog(_ScheduleSlotModel slot, int index) =>
      _showScheduleSlotModal(existingSlot: slot, index: index);

  /// Called by the shell "+" button.
  @override
  void openCreate() => _showCreateDialog();

  void _showCreateDialog() {
    if (_mainViewMode == 0) {
      _showScheduleSlotModal();
    } else {
      _showCreateTaskDialog();
    }
  }

  Future<void> _showScheduleSlotModal({
    _ScheduleSlotModel? existingSlot,
    int? index,
  }) async {
    final draft = await showDfPopup<_SlotDraft>(
      context,
      (_) => _SlotEditor(
        slot: existingSlot,
        day: _selectedLogicalDate,
        usedColorIds: {
          for (final s in _scheduleSlots)
            if (s.colorId != null) s.colorId!,
        },
      ),
    );
    if (draft == null || !mounted) return;
    if (draft.switchKind == 1) return _showCreateTaskDialog();
    if (draft.switchKind == 2) return openNewHabitEditor(context);

    final curLogDate = _activeDate;
    if (draft.delete && existingSlot != null) {
      // deleteScheduleSlot cancels the reminder itself (when alarms work).
      if (!await _saved(
        () => TasksStorageService().deleteScheduleSlot(existingSlot.id),
      )) {
        return;
      }
      if (!mounted) return;
      setState(
        () => _scheduleSlots.removeWhere((s) => s.id == existingSlot.id),
      );
      AppToast.show(
        context,
        tr('Пункт розкладу видалено', 'Schedule item deleted'),
      );
      return;
    }

    if (existingSlot != null) {
      // A new series only for an item that is not in one yet: turning
      // "Щотижня" on again (the editor shows it on for a series item) made
      // a second series with twin reminders.
      final startSeries = draft.weekly && existingSlot.seriesId == null;
      final newSeriesId = '${DateTime.now().microsecondsSinceEpoch}';
      setState(() {
        if (startSeries) existingSlot.seriesId = newSeriesId;
        if (!draft.weekly) existingSlot.seriesId = null;
        existingSlot.title = draft.title;
        existingSlot.category = draft.category;
        existingSlot.description = draft.description;
        existingSlot.startTime = draft.start;
        existingSlot.endTime = draft.end;
        existingSlot.alarmEnabled = draft.alarm;
        existingSlot.isRecurring = draft.weekly;
        existingSlot.recurringDays = draft.days;
        existingSlot.location = draft.location;
        existingSlot.guests = draft.guests;
        existingSlot.addMeet = draft.addMeet;
        existingSlot.colorId = draft.colorId;
        // The app shows the same colour as Google Calendar.
        final g = GoogleCalendarEventItem.planColorValue(draft.colorId);
        if (g != null) existingSlot.color = Color(g);
      });
      if (!await _saved(
        () => TasksStorageService().updateScheduleSlot(
          existingSlot.toItem(curLogDate),
        ),
      )) {
        return;
      }
      // "Щотижня" turned on while editing: this item stays, and the repeats
      // start from the next chosen day (before, nothing was made, but the
      // toast said "saved").
      var repeats = 0;
      if (startSeries) {
        final base =
            DateTime.tryParse(curLogDate) ??
            LogicalDateHelper.currentLogicalDate();
        final seriesId = newSeriesId;
        final series = <ScheduleSlotItem>[
          for (final d in _seriesDays(draft, base))
            if (!d.isAtSameMomentAs(base))
              existingSlot
                  .copyAsRepeat('slot_${seriesId}_${d.millisecondsSinceEpoch}')
                  .toItem(LogicalDateHelper.formatKey(d)),
        ];
        repeats = series.length;
        if (series.isNotEmpty &&
            !await _saved(
              () => TasksStorageService().addScheduleSlots(series),
            )) {
          return;
        }
        if (!mounted) return;
      }
      _loadFromTasksStorage();
      if (mounted) {
        AppToast.showSuccess(
          context,
          repeats > 0
              ? tr(
                  'Збережено. Додано $repeats '
                      '${ukPlural(repeats, 'повторення', 'повторення', 'повторень')}',
                  'Saved. Added $repeats ${enPlural(repeats, 'repeat', 'repeats')}',
                )
              : tr('Зміни розкладу збережено', 'Schedule changes saved'),
        );
      }
      return;
    }

    // Personalization → Colours: a colour no other item of the day has.
    // The colour picked in the form (also sent to Google Calendar);
    // without one, a colour no other item of the day has.
    final picked = GoogleCalendarEventItem.planColorValue(draft.colorId);
    final newColor = picked != null
        ? Color(picked)
        : UiPrefsService().itemColors
        ? UiPrefsService.pickFreeColor(
            AppTheme.habitPalette,
            _scheduleSlots.map((s) => s.color),
          )
        : AppTheme.primaryAccent;
    final newSeriesId = '${DateTime.now().microsecondsSinceEpoch}';
    _ScheduleSlotModel make(String id, bool weekly) => _ScheduleSlotModel(
      id: id,
      startTime: draft.start,
      endTime: draft.end,
      title: draft.title,
      category: draft.category,
      description: draft.description,
      icon: HabitsStorageService.resolveIcon(0xe58b, draft.category),
      color: newColor,
      alarmEnabled: draft.alarm,
      isRecurring: weekly,
      recurringDays: draft.days,
      location: draft.location,
      guests: draft.guests,
      addMeet: draft.addMeet,
      colorId: draft.colorId,
      seriesId: weekly ? newSeriesId : null,
    );

    if (draft.weekly) {
      final baseDt =
          DateTime.tryParse(curLogDate) ??
          LogicalDateHelper.currentLogicalDate();
      final seriesId = newSeriesId;
      final series = <ScheduleSlotItem>[];
      for (final d in _seriesDays(draft, baseDt)) {
        final dKey = LogicalDateHelper.formatKey(d);
        // One id prefix per series: a second weekly series on the same
        // days must not get the same ids (it would replace the first).
        final slot = make('slot_${seriesId}_${d.millisecondsSinceEpoch}', true);
        series.add(slot.toItem(dKey));
      }
      final added = series.length;
      // One save for the whole series; the list reloads below.
      if (!await _saved(() => TasksStorageService().addScheduleSlots(series))) {
        return;
      }
      if (!mounted) return;
      _loadFromTasksStorage();
      if (added == 0) {
        // No chosen weekday falls between today and the end date.
        AppToast.showError(
          context,
          tr(
            'Жодного повторення: перевірте дні та дату завершення',
            'No repeats: check the days and the end date',
          ),
        );
      } else {
        AppToast.showSuccess(
          context,
          tr(
            'Додано $added '
                '${ukPlural(added, 'повторення', 'повторення', 'повторень')}',
            'Added $added ${enPlural(added, 'repeat', 'repeats')}',
          ),
        );
      }
      return;
    }

    final slot = make('slot_${DateTime.now().millisecondsSinceEpoch}', false);
    setState(() {
      _scheduleSlots.add(slot);
      _scheduleSlots.sort(
        (a, b) => LogicalDateHelper.compareTimes(a.startTime, b.startTime),
      );
    });
    if (!await _saved(
      () => TasksStorageService().addScheduleSlot(slot.toItem(curLogDate)),
    )) {
      return;
    }
    if (!mounted) return;
    _loadFromTasksStorage();
    if (mounted) {
      AppToast.showSuccess(
        context,
        tr('Додано в розклад дня', 'Added to daily schedule'),
      );
    }
  }

  /// Runs a plan save. On an error (the device storage failed) the list is
  /// read again, so it shows what is really saved, and the user is told.
  /// False: stop (error, or the screen is gone).
  Future<bool> _saved(Future<void> Function() save) async {
    try {
      await save();
      return mounted;
    } catch (e) {
      debugPrint('[PLAN SAVE] $e');
      if (!mounted) return false;
      _loadFromTasksStorage();
      AppToast.showError(
        context,
        tr(
          'Не вдалося зберегти. Спробуйте ще раз.',
          'Could not save. Try again.',
        ),
      );
      return false;
    }
  }

  /// Days of a weekly series from [base]: the chosen weekdays until the end
  /// date (inclusive) or for the chosen number of weeks.
  static Iterable<DateTime> _seriesDays(_SlotDraft draft, DateTime base) sync* {
    final until = draft.until;
    final limit = until != null
        ? DateTime(until.year, until.month, until.day)
        : DateTime(base.year, base.month, base.day + draft.weeks * 7);
    for (
      var d = DateTime(base.year, base.month, base.day);
      !d.isAfter(limit);
      d = DateTime(d.year, d.month, d.day + 1)
    ) {
      if (draft.days.contains(d.weekday)) yield d;
    }
  }

  void _showCreateTaskDialog() {
    final titleController = TextEditingController();
    final descController = TextEditingController();
    final draft =
        FormDraft('task', {'title': titleController, 'desc': descController});
    int selectedMode = _tasksSubMode.clamp(0, 2);
    // "General" tasks: deadline date; none picked = one week from today.
    DateTime? pickedDeadline;
    // A second tap while the first save runs must not add the task twice.
    var saving = false;
    String category = '';
    PriorityLevel priority = PriorityLevel.low;
    final titleShakeKey = GlobalKey<DfShakeState>();

    showAppSheet(
      barrierColor: AppTheme.scrim,
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      sheetAnimationStyle: AppTheme.sheetAnimation,
      backgroundColor: AppTheme.elev,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          return Padding(
            padding: EdgeInsets.only(
              left: 18,
              right: 18,
              top: 0,
              bottom: MediaQuery.viewInsetsOf(ctx).bottom + 20,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr('Нова задача', 'New Task'),
                    style: TextStyle(
                      color: AppTheme.text,
                      fontSize: 19,
                      letterSpacing: -0.4,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 12),
                  ...[
                    DfSegmented<int>.small(
                      value: 1,
                      onChanged: (v) {
                        if (v == 1) return;
                        Navigator.pop(ctx);
                        if (v == 0) _showScheduleSlotModal();
                        if (v == 2) openNewHabitEditor(context);
                      },
                      items: [
                        DfSeg(0, tr('Розклад', 'Schedule')),
                        DfSeg(1, tr('Задача', 'Task')),
                        DfSeg(2, tr('Звичка', 'Habit')),
                      ],
                    ),
                    const SizedBox(height: 12),
                  ],
                  DfSegmented<int>.small(
                    value: selectedMode,
                    onChanged: (v) => setModalState(() => selectedMode = v),
                    items: [
                      DfSeg(0, tr('Сьогодні', 'Today')),
                      DfSeg(1, tr('Завтра', 'Tomorrow')),
                      DfSeg(2, tr('Загалом', 'General')),
                    ],
                  ),
                  if (selectedMode == 2) ...[
                    const SizedBox(height: 10),
                    DfCard(
                      child: DfRow(
                        onTap: () async {
                          final today = LogicalDateHelper.currentLogicalDate();
                          final picked = await showDatePicker(
                            context: ctx,
                            initialDate:
                                pickedDeadline ??
                                LogicalDateHelper.addDays(today, 7),
                            firstDate: today,
                            lastDate: DateTime(today.year + 10),
                          );
                          if (!ctx.mounted) return;
                          if (picked != null) {
                            setModalState(() => pickedDeadline = picked);
                          }
                        },
                        leading: StudyOsSvgIcons.icon(
                          StudyOsSvgIcons.calendarSvg,
                          size: 18,
                          color: AppTheme.text2,
                        ),
                        body: DfRowText(
                          title: tr('Дедлайн', 'Deadline'),
                          titleLines: 1,
                          subtitle: pickedDeadline == null
                              ? tr(
                                  'Через тиждень (за замовчуванням)',
                                  'In a week (default)',
                                )
                              : formatShortDate(pickedDeadline!),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  DfShake(
                    key: titleShakeKey,
                    controller: titleController,
                    hint: tr('Додайте назву', 'Add a name'),
                    child: TextField(
                      controller: titleController,
                      style: TextStyle(color: AppTheme.text, fontSize: 14),
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: AppTheme.field,
                        labelText: tr('Назва задачі', 'Task title'),
                        labelStyle: TextStyle(
                          color: AppTheme.text2,
                          fontSize: 12,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppTheme.rCtl),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: descController,
                    style: TextStyle(color: AppTheme.text, fontSize: 13),
                    maxLines: 2,
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: AppTheme.field,
                      labelText: tr('Опис / нотатки', 'Description / notes'),
                      labelStyle: TextStyle(
                        color: AppTheme.text2,
                        fontSize: 12,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppTheme.rCtl),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  CategoryField(
                    value: category,
                    onChanged: (v) => setModalState(() => category = v),
                  ),
                  const SizedBox(height: 18),
                  DfButton(
                    expand: true,
                    label: selectedMode == 2
                        ? tr('Додати в Загалом', 'Add to General')
                        : selectedMode == 1
                        ? tr(
                            'Додати в задачі на завтра',
                            'Add to tomorrow\'s tasks',
                          )
                        : tr(
                            'Додати в задачі на сьогодні',
                            'Add to today\'s tasks',
                          ),
                    onTap: () async {
                      final title = titleController.text.trim();
                      if (title.isEmpty) {
                        titleShakeKey.currentState?.shake();
                        return;
                      }

                      final todayKey = LogicalDateHelper.formatKey(
                        LogicalDateHelper.currentLogicalDate(),
                      );
                      final tomorrowKey = LogicalDateHelper.formatKey(
                        LogicalDateHelper.nextLogicalDate(),
                      );
                      final isWeekly = selectedMode == 2;
                      final targetDate = selectedMode == 1
                          ? tomorrowKey
                          : todayKey;

                      final newTask = _DailyTaskViewModel(
                        id: 'dt_${DateTime.now().millisecondsSinceEpoch}',
                        title: title,
                        description: descController.text.trim().isNotEmpty
                            ? descController.text.trim()
                            : null,
                        tag: category,
                        timeMinutes: 30,
                        priority: priority,
                        isCompleted: false,
                        isWeeklyTask: isWeekly,
                        deadline: isWeekly
                            ? (pickedDeadline != null
                                  ? DateTime(
                                      pickedDeadline!.year,
                                      pickedDeadline!.month,
                                      pickedDeadline!.day,
                                      23,
                                      59,
                                    )
                                  : _defaultWeeklyDeadline())
                            : null,
                        logicalDate: targetDate,
                      );

                      if (saving) return;
                      saving = true;
                      setState(() {
                        _displayTasks = [..._displayTasks, newTask];
                      });

                      try {
                        await TasksStorageService().addTask(
                          newTask.toTaskItem(targetDate),
                        );
                      } catch (e) {
                        // Not saved: the list must not show it, and the
                        // button must work again.
                        saving = false;
                        if (mounted) {
                          setState(
                            () => _displayTasks = [
                              for (final t in _displayTasks)
                                if (t.id != newTask.id) t,
                            ],
                          );
                          AppToast.showError(
                            context,
                            tr(
                              'Не вдалося зберегти задачу',
                              'Could not save the task',
                            ),
                          );
                        }
                        return;
                      }

                      if (mounted && ctx.mounted) {
                        Navigator.pop(ctx);
                        AppToast.showSuccess(
                          context,
                          tr('Задачу успішно додано!', 'Task added!'),
                        );
                      }
                    },
                  ),
                ],
              ),
            ),
          );
        },
      ),
    ).whenComplete(() {
      draft.close();
      disposeAfterClose([titleController, descController]);
    });
  }

  void _showEditTaskModal(_DailyTaskViewModel task) {
    // A second tap on Save while it runs must not save twice (two slots).
    var saving = false;
    final titleController = TextEditingController(text: task.title);
    final descController = TextEditingController(text: task.description ?? '');
    String category = task.tag;
    PriorityLevel priority = task.priority;

    final todayKey = LogicalDateHelper.formatKey(
      LogicalDateHelper.currentLogicalDate(),
    );
    final tomorrowKey = LogicalDateHelper.formatKey(
      LogicalDateHelper.nextLogicalDate(),
    );

    int selectedMode;
    // Logical today: right after midnight the calendar date is already
    // the next day.
    DateTime customDate = LogicalDateHelper.currentLogicalDate();
    if (task.isWeeklyTask || task.deadline != null) {
      selectedMode = 2; // This week
    } else if (task.logicalDate == tomorrowKey) {
      selectedMode = 1; // Tomorrow
    } else if (task.logicalDate == todayKey || task.logicalDate.isEmpty) {
      selectedMode = 0; // Today
    } else {
      selectedMode = 3; // Custom date
      final parsed = DateTime.tryParse(task.logicalDate);
      if (parsed != null) customDate = parsed;
    }

    bool moveToSchedule = false;
    TimeOfDay startTime = const TimeOfDay(hour: 9, minute: 0);
    TimeOfDay endTime = const TimeOfDay(hour: 10, minute: 0);
    final editShakeKey = GlobalKey<DfShakeState>();

    showAppSheet(
      barrierColor: AppTheme.scrim,
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      sheetAnimationStyle: AppTheme.sheetAnimation,
      backgroundColor: AppTheme.elev,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          return Padding(
            padding: EdgeInsets.only(
              left: 18,
              right: 18,
              top: 0,
              bottom: MediaQuery.viewInsetsOf(ctx).bottom + 20,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          tr('Редагувати задачу', 'Edit Task'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: AppTheme.text,
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      IconButton(
                        icon: StudyOsSvgIcons.icon(
                          StudyOsSvgIcons.trashSvg,
                          color: AppTheme.danger,
                          size: 20,
                        ),
                        tooltip: tr('Видалити задачу', 'Delete task'),
                        onPressed: () async {
                          final confirmed = await AppConfirmDialog.show(
                            ctx,
                            title: tr(
                              'Ви точно хочете видалити?',
                              'Are you sure you want to delete?',
                            ),
                            message: task.title,
                          );
                          if (confirmed != true) return;
                          if (!await _storeDeleteTask(task.id)) return;
                          if (mounted) {
                            _loadFromTasksStorage();
                          }
                          if (mounted && ctx.mounted) {
                            Navigator.pop(ctx);
                            AppToast.show(
                              context,
                              tr('Задачу видалено', 'Task deleted'),
                            );
                          }
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // Mode Segment: [Сьогодні] | [Завтра] | [Тиждень] | [Дата]
                  // The shared segmented control (it was a copy of it).
                  DfSegmented<int>.small(
                    items: [
                      DfSeg(0, tr('Сьогодні', 'Today')),
                      DfSeg(1, tr('Завтра', 'Tomorrow')),
                      DfSeg(2, tr('Загалом', 'General')),
                      DfSeg(
                        3,
                        selectedMode == 3
                            ? formatShortDate(customDate)
                            : tr('Дата', 'Date'),
                      ),
                    ],
                    value: selectedMode,
                    onChanged: (v) async {
                      if (v != 3) {
                        setModalState(() => selectedMode = v);
                        return;
                      }
                      final picked = await showDatePicker(
                        context: ctx,
                        initialDate: customDate,
                        firstDate: DateTime(2020),
                        lastDate: DateTime(DateTime.now().year + 10),
                      );
                      if (!ctx.mounted) return;
                      if (picked != null) {
                        setModalState(() {
                          customDate = picked;
                          selectedMode = 3;
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 14),

                  // Title
                  DfShake(
                    key: editShakeKey,
                    controller: titleController,
                    hint: tr('Додайте назву', 'Add a name'),
                    child: TextField(
                      controller: titleController,
                      style: TextStyle(color: AppTheme.text, fontSize: 14),
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: AppTheme.field,
                        labelText: tr('Назва задачі', 'Task title'),
                        labelStyle: TextStyle(
                          color: AppTheme.text2,
                          fontSize: 12,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),

                  // Description / Notes
                  TextField(
                    controller: descController,
                    style: TextStyle(color: AppTheme.text, fontSize: 13),
                    maxLines: 2,
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: AppTheme.field,
                      labelText: tr('Опис / нотатки', 'Description / notes'),
                      labelStyle: TextStyle(
                        color: AppTheme.text2,
                        fontSize: 12,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),

                  // Category
                  CategoryField(
                    value: category,
                    onChanged: (v) => setModalState(() => category = v),
                  ),
                  const SizedBox(height: 14),

                  // Move to Schedule Switch Section ("Поставити в план на день")
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.field,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: moveToSchedule
                            ? AppTheme.primaryAccent.withValues(alpha: 0.5)
                            : AppTheme.surface2,
                      ),
                    ),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            StudyOsSvgIcons.icon(
                              StudyOsSvgIcons.calendarSvg,
                              size: 18,
                              color: moveToSchedule
                                  ? AppTheme.primaryAccent
                                  : AppTheme.text2,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    tr(
                                      'Поставити в розклад дня з часом',
                                      'Move to day schedule with time',
                                    ),
                                    style: TextStyle(
                                      color: AppTheme.text,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    tr(
                                      'Синхронізується з Google Календарем',
                                      'Auto-syncs with Google Calendar',
                                    ),
                                    style: TextStyle(
                                      color: AppTheme.text2,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Switch.adaptive(
                              value: moveToSchedule,
                              activeTrackColor: AppTheme.accentFill,
                              onChanged: (val) =>
                                  setModalState(() => moveToSchedule = val),
                            ),
                          ],
                        ),
                        if (moveToSchedule) ...[
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(8),
                                  onTap: () async {
                                    final picked =
                                        await CupertinoWheelTimePicker.show(
                                          ctx,
                                          initialTime: startTime,
                                          title: tr(
                                            'Оберіть час початку',
                                            'Select start time',
                                          ),
                                        );
                                    if (!ctx.mounted) return;
                                    if (picked != null) {
                                      final autoEnd =
                                          CupertinoWheelTimePicker.addOneHour(
                                            picked,
                                          );
                                      setModalState(() {
                                        startTime = picked;
                                        endTime = autoEnd;
                                      });
                                      if (!ctx.mounted) return;
                                      await Future.delayed(
                                        const Duration(milliseconds: 120),
                                      );
                                      if (!ctx.mounted) return;
                                      final pickedEnd =
                                          await CupertinoWheelTimePicker.show(
                                            ctx,
                                            initialTime: autoEnd,
                                            title: tr(
                                              'Оберіть час завершення',
                                              'Select end time',
                                            ),
                                          );
                                      if (!ctx.mounted) return;
                                      if (pickedEnd != null) {
                                        setModalState(
                                          () => endTime = pickedEnd,
                                        );
                                      }
                                    }
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 8,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppTheme.surface,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          tr('Початок', 'Start'),
                                          style: TextStyle(
                                            color: AppTheme.text2,
                                            fontSize: 11.5,
                                          ),
                                        ),
                                        Text(
                                          hhmm(
                                            startTime.hour,
                                            startTime.minute,
                                          ),
                                          style: TextStyle(
                                            color: AppTheme.text,
                                            fontSize: 15,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(8),
                                  onTap: () async {
                                    final picked =
                                        await CupertinoWheelTimePicker.show(
                                          ctx,
                                          initialTime: endTime,
                                          title: tr(
                                            'Оберіть час завершення',
                                            'Select end time',
                                          ),
                                        );
                                    if (!ctx.mounted) return;
                                    if (picked != null) {
                                      setModalState(() => endTime = picked);
                                    }
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 8,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppTheme.surface,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          tr('Кінець', 'End'),
                                          style: TextStyle(
                                            color: AppTheme.text2,
                                            fontSize: 11.5,
                                          ),
                                        ),
                                        Text(
                                          hhmm(endTime.hour, endTime.minute),
                                          style: TextStyle(
                                            color: AppTheme.text,
                                            fontSize: 15,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),

                  // Save Button
                  DfButton(
                    expand: true,
                    label: tr('Зберегти зміни', 'Save Changes'),
                    onTap: () async {
                      final title = titleController.text.trim();
                      if (title.isEmpty) {
                        editShakeKey.currentState?.shake();
                        return;
                      }
                      if (saving) return;
                      saving = true;

                      final String targetDate;
                      if (selectedMode == 0) {
                        targetDate = todayKey;
                      } else if (selectedMode == 1) {
                        targetDate = tomorrowKey;
                      } else if (selectedMode == 2) {
                        targetDate = todayKey;
                      } else {
                        targetDate = LogicalDateHelper.formatKey(customDate);
                      }
                      final isWeekly = selectedMode == 2;

                      if (moveToSchedule) {
                        if (endTime.hour * 60 + endTime.minute <=
                            startTime.hour * 60 + startTime.minute) {
                          saving = false;
                          AppToast.showError(
                            context,
                            tr(
                              'Кінець має бути пізніше за початок',
                              'The end must be after the start',
                            ),
                          );
                          return;
                        }

                        final newSlot = ScheduleSlotItem(
                          id: 'slot_${DateTime.now().millisecondsSinceEpoch}',
                          logicalDate: targetDate,
                          startTime: hhmm(startTime.hour, startTime.minute),
                          endTime: hhmm(endTime.hour, endTime.minute),
                          title: title,
                          category: category,
                          iconCodePoint: 0xe84f,
                          colorHex: '#8EA2F7',
                          alarmEnabled: true,
                          isDone: task.isCompleted,
                          // The task is deleted below: its note moves along.
                          description: descController.text.trim().isNotEmpty
                              ? descController.text.trim()
                              : null,
                        );

                        // Both steps or none: a failure after the slot is
                        // added removes it again, so no duplicate stays.
                        try {
                          await TasksStorageService().addScheduleSlot(newSlot);
                          try {
                            await TasksStorageService().deleteTask(task.id);
                          } catch (_) {
                            await TasksStorageService().deleteScheduleSlot(
                              newSlot.id,
                            );
                            rethrow;
                          }
                        } catch (e) {
                          saving = false;
                          if (mounted) {
                            AppToast.showError(
                              context,
                              tr(
                                'Не вдалося перенести в розклад',
                                'Could not move to the schedule',
                              ),
                            );
                          }
                          return;
                        }

                        if (mounted) {
                          _loadFromTasksStorage();
                        }

                        if (mounted && ctx.mounted) {
                          Navigator.pop(ctx);
                          AppToast.showSuccess(
                            context,
                            tr(
                              'Задачу перенесено в розклад дня та синхронізовано з календарем!',
                              'Task moved to day schedule and synced to calendar!',
                            ),
                          );
                        }
                      } else {
                        final updatedItem = TaskItem(
                          id: task.id,
                          title: title,
                          description: descController.text.trim().isNotEmpty
                              ? descController.text.trim()
                              : null,
                          category: category,
                          logicalDate: targetDate,
                          scheduledTime: null,
                          durationMinutes: task.timeMinutes > 0
                              ? task.timeMinutes
                              : 30,
                          priority: priority,
                          // Current state, not the copy from when the sheet
                          // opened: a completion from sync must survive a save.
                          isCompleted: TasksStorageService().allTasks
                              .where((t) => t.id == task.id)
                              .map((t) => t.isCompleted)
                              .followedBy([task.isCompleted])
                              .first,
                          // Keep the completion day (Today tab, month stats).
                          completedAtDate: TasksStorageService().allTasks
                              .where((t) => t.id == task.id)
                              .map((t) => t.completedAtDate)
                              .followedBy([null])
                              .first,
                          deadline: isWeekly
                              // Keep the deadline the task already has.
                              ? (task.deadline ?? _defaultWeeklyDeadline())
                              : null,
                          updatedAt: ServerClock.now(),
                        );

                        try {
                          await TasksStorageService().updateTask(updatedItem);
                        } catch (e) {
                          // Not saved: the button must work again.
                          saving = false;
                          if (mounted) {
                            AppToast.showError(
                              context,
                              tr(
                                'Не вдалося зберегти задачу',
                                'Could not save the task',
                              ),
                            );
                          }
                          return;
                        }

                        if (mounted) {
                          _loadFromTasksStorage();
                        }

                        if (mounted && ctx.mounted) {
                          Navigator.pop(ctx);
                          AppToast.showSuccess(
                            context,
                            tr('Задачу успішно оновлено!', 'Task updated!'),
                          );
                        }
                      }
                    },
                  ),
                ],
              ),
            ),
          );
        },
      ),
    ).whenComplete(() => disposeAfterClose([titleController, descController]));
  }

  // Priority-first sorting helper: High (0) -> Medium (1) -> Low (2)
  int _priorityWeight(PriorityLevel p) {
    switch (p) {
      case PriorityLevel.urgent:
      case PriorityLevel.high:
        return 0;
      case PriorityLevel.medium:
        return 1;
      case PriorityLevel.low:
        return 2;
    }
  }

  List<_DailyTaskViewModel> _sortTasks(List<_DailyTaskViewModel> list) {
    final sorted = List<_DailyTaskViewModel>.from(list);
    final mode = UiPrefsService().taskSort;
    final added = {for (var i = 0; i < list.length; i++) list[i].id: i};
    // Manual order: position of each id, built once (the first place of an
    // id wins, as indexOf did).
    final order = mode == 'manual'
        ? TasksStorageService().taskOrder
        : const <String>[];
    final manualPos = <String, int>{};
    for (var i = 0; i < order.length; i++) {
      manualPos.putIfAbsent(order[i], () => i);
    }
    final manualEnd = order.length;
    sorted.sort((a, b) {
      // Completed items go to the very bottom
      if (a.isCompleted != b.isCompleted) {
        return a.isCompleted ? 1 : -1;
      }
      // Settings → Personalization → task order.
      if (mode == 'manual') {
        int at(String id) => manualPos[id] ?? manualEnd + added[id]!;

        return at(a.id).compareTo(at(b.id));
      }
      if (mode == 'created') {
        return added[a.id]!.compareTo(added[b.id]!);
      }
      if (mode == 'priority') {
        final p = _priorityWeight(
          a.priority,
        ).compareTo(_priorityWeight(b.priority));
        if (p != 0) return p;
      }

      // Primary sort: remaining days / deadline ascending (fewer days / closer deadline on top)
      final deadA = a.effectiveDeadline;
      final deadB = b.effectiveDeadline;
      final comp = deadA.compareTo(deadB);
      if (comp != 0) {
        return comp;
      }

      // Secondary sort: priority level (High > Medium > Low)
      final pA = _priorityWeight(a.priority);
      final pB = _priorityWeight(b.priority);
      if (pA != pB) {
        return pA.compareTo(pB);
      }

      // Tertiary sort: duration in minutes
      return a.timeMinutes.compareTo(b.timeMinutes);
    });
    return sorted;
  }

  @override
  Widget build(BuildContext context) {
    trackShown();
    // Reset before building; _buildTasksChecklistLists sets it when visible.
    _moreTasks = false;
    final desk = dfIsDesktop(context);
    Widget animated(Widget child) => FadeTransition(
      opacity: _fadeAnimation,
      child: SlideTransition(position: _slideAnimation, child: child),
    );
    // Desktop: each column has its own day, today's date stays on top.
    Widget columnHead(String text, List<Widget> chips) => Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: AppTheme.line)),
      ),
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.3,
                color: AppTheme.text,
              ),
            ),
          ),
          DfChipRow(chips: chips),
        ],
      ),
    );

    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: NotificationListener<ScrollNotification>(
        onNotification: _maybeShowMoreTasks,
        child: DfPage(
          maxWidth: 1020,
          children: [
            _buildHeader(),
            if (desk)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        columnHead(tr('Розклад', 'Schedule'), _dayChips()),
                        const SizedBox(height: 14),
                        animated(_buildScheduleTimelineView()),
                      ],
                    ),
                  ),
                  const SizedBox(width: 28),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        columnHead(tr('Задачі', 'Tasks'), _taskChips()),
                        const SizedBox(height: 14),
                        _buildTasksChecklistView(),
                      ],
                    ),
                  ),
                ],
              )
            else ...[
              DfTabs<int>(
                value: _mainViewMode,
                onChanged: _switchMainViewMode,
                items: [
                  DfSeg(0, tr('Розклад', 'Schedule')),
                  DfSeg(1, tr('Задачі', 'Tasks')),
                ],
                chips: _mainViewMode == 0 ? _dayChips() : _taskChips(),
              ),
              animated(
                _mainViewMode == 0
                    ? _buildScheduleTimelineView()
                    : _buildTasksChecklistView(),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// The day the open list is about (today for "Later" and on a computer).
  DateTime _shownDay(bool desk) {
    final tomorrow = !desk &&
        (_mainViewMode == 0 ? _selectedDayTab == 1 : _tasksSubMode == 1);
    return tomorrow
        ? LogicalDateHelper.nextLogicalDate()
        : LogicalDateHelper.currentLogicalDate();
  }

  Widget _dayTitle(bool desk) {
    final d = _shownDay(desk);
    final wd = tr(
      _ukWdLongPlan[d.weekday - 1].toLowerCase(),
      _enWdLongPlan[d.weekday - 1],
    );
    final word = desk
        ? '${tr(_ukMonthsGenPlan[d.month - 1], DateNames.enMonths[d.month - 1])}, $wd'
        : wd;
    // One line that shrinks when the screen is narrow or the font is large.
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Semantics(
        header: true,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(
              '${d.day}',
              style: dfNum(size: 44, height: 1.1, letterSpacing: -1.5),
            ),
            const SizedBox(width: 9),
            Text(
              word,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w500,
                color: AppTheme.text,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader() {
    final desk = dfIsDesktop(context);
    final total = _scheduleSlots.length;
    final done = _scheduleSlots.where((s) => s.isDone).length;

    return DfHeader(
      title: tr('План', 'Plan'),
      titleWidget: _dayTitle(desk),
      titleTrailing: desk ? const PlanCalendarButton() : null,
      actions: [
        if (!desk) ...[const PlanCalendarButton(), const SizedBox(width: 6)],
        if (total > 0) ...[
          DfRing(
            // The ring is full (green) at the user's daily goal.
            value: (done / total) / (UiPrefsService().dayGoalPercent / 100),
            size: 42,
            label: '$done/$total',
            color: done / total >= UiPrefsService().dayGoalPercent / 100
                ? AppTheme.success
                : null,
          ),
          const SizedBox(width: 6),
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
            onTap: _showCreateDialog,
          ),
        ] else if (widget.onOpenSettings != null)
          DfIconButton(
            svg: StudyOsSvgIcons.settingsGearSvg,
            tooltip: tr('Налаштування', 'Settings'),
            onTap: widget.onOpenSettings,
          ),
      ],
    );
  }

  Widget _dayChip(
    DateTime d, {
    required bool selected,
    required VoidCallback onTap,
    bool later = false,
  }) {
    final wd = tr(
      DateNames.ukWeekdays[d.weekday - 1],
      DateNames.enWeekdays[d.weekday - 1],
    ).toLowerCase();
    return DfDayChip(
      top: later ? tr('далі', 'later') : wd,
      main: later ? '${d.day}+' : '${d.day}',
      selected: selected,
      onTap: onTap,
      semantic: later
          ? tr('Пізніше', 'Later')
          : LogicalDateHelper.daysBetween(
                  LogicalDateHelper.currentLogicalDate(), d) ==
              0
          ? tr('Сьогодні', 'Today')
          : tr('Завтра', 'Tomorrow'),
    );
  }

  List<Widget> _dayChips() => [
    _dayChip(
      LogicalDateHelper.currentLogicalDate(),
      selected: _selectedDayTab == 0,
      onTap: () => _switchDayTab(0),
    ),
    _dayChip(
      LogicalDateHelper.nextLogicalDate(),
      selected: _selectedDayTab == 1,
      onTap: () => _switchDayTab(1),
    ),
  ];

  List<Widget> _taskChips() {
    final next = LogicalDateHelper.nextLogicalDate();
    return [
      _dayChip(
        LogicalDateHelper.currentLogicalDate(),
        selected: _tasksSubMode == 0,
        onTap: () => _switchTasksSubMode(0),
      ),
      _dayChip(
        next,
        selected: _tasksSubMode == 1,
        onTap: () => _switchTasksSubMode(1),
      ),
      _dayChip(
        DateTime(next.year, next.month, next.day + 1),
        selected: _tasksSubMode == 2,
        onTap: () => _switchTasksSubMode(2),
        later: true,
      ),
    ];
  }

  // Goals Section (Weekly + Monthly) shown inside the Tasks tab
  String get _localizedWeeklyGoal => _weeklyGoal.trim().isEmpty
      ? tr('Вкажіть ціль на цей тиждень...', 'Set your weekly goal...')
      : _weeklyGoal;

  String get _localizedMonthlyGoal => _monthlyGoal.trim().isEmpty
      ? tr('Вкажіть ціль на цей місяць...', 'Set your monthly goal...')
      : _monthlyGoal;

  Widget _buildGoalsSection() {
    final now = LogicalDateHelper.currentLogicalDate();
    final lastDayOfMonth = DateTime(now.year, now.month + 1, 0).day;
    String left(int d) => d == 0
        ? tr('останній день', 'last day')
        : tr('$d ${ukDaysWord(d)}', '$d ${d == 1 ? 'day' : 'days'}');

    Widget goal(
      String label,
      String badge,
      String text,
      VoidCallback onTap, {
      required bool empty,
    }) {
      return DfRow(
        onTap: onTap,
        padding: const EdgeInsets.fromLTRB(16, 11, 16, 11),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(fontSize: 13, color: AppTheme.text2)),
            const SizedBox(height: 2),
            // No goal yet: the prompt reads as a hint, not as a goal.
            Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 16,
                height: 1.3,
                fontWeight: empty ? FontWeight.w400 : FontWeight.w600,
                letterSpacing: -0.15,
                color: empty ? AppTheme.text3 : AppTheme.text,
              ),
            ),
          ],
        ),
        trailing: Text(
          badge,
          style: TextStyle(
            fontSize: 14,
            color: AppTheme.text2,
            fontFeatures: AppTheme.tabular,
          ),
        ),
      );
    }

    final ui = UiPrefsService();
    return DfGroup(
      children: [
        if (ui.showWeeklyGoal)
          goal(
            tr('Тиждень', 'Week'),
            left(7 - now.weekday),
            _localizedWeeklyGoal,
            _editWeeklyGoal,
            empty: _weeklyGoal.trim().isEmpty,
          ),
        if (ui.showMonthlyGoal)
          goal(
            tr('Місяць', 'Month'),
            left(lastDayOfMonth - now.day),
            _localizedMonthlyGoal,
            _editMonthlyGoal,
            empty: _monthlyGoal.trim().isEmpty,
          ),
      ],
    );
  }

  /// The "Done" block grows in and out smoothly instead of popping.
  Widget _doneFoldSlot(Widget? fold) => AnimatedSize(
    duration: AppMotion.of(context, AppMotion.slow),
    curve: AppMotion.easeOut,
    alignment: Alignment.topCenter,
    child: fold == null
        ? const SizedBox(width: double.infinity)
        : Padding(padding: const EdgeInsets.only(top: 8), child: fold),
  );

  Widget _buildEmptyStatePlaceholder({
    String? svg,
    required String title,
    required String subtitle,
    VoidCallback? onAction,
    String? actionLabel,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DfEmpty(
          svg: svg ?? StudyOsSvgIcons.clockHourSvg,
          title: title,
          text: subtitle,
        ),
        if (onAction != null && actionLabel != null) ...[
          const SizedBox(height: 10),
          DfButton(
            label: actionLabel,
            svg: StudyOsSvgIcons.plusSvg,
            kind: DfButtonKind.secondary,
            onTap: onAction,
          ),
        ],
      ],
    );
  }

  // Chronological Reorderable Schedule Timeline View
  Widget _buildScheduleTimelineView() {
    final events = _calendarEventsSection();
    final core = _buildScheduleTimelineCore();
    if (events == null) return core;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [core, const SizedBox(height: 18), events],
    );
  }

  String _calMonthAsked = '';

  /// Events of the connected calendar for this day (Personalization →
  /// Calendar in the day plan). Fiveam's own events are the plan items
  /// above, so they are left out. Tap opens the event.
  Widget? _calendarEventsSection() {
    final ui = UiPrefsService();
    final svc = ExternalCalendarService();
    if (!ui.calendarInPlan || svc.source == CalendarSource.none) return null;
    final day = DateTime.tryParse(_activeDate);
    if (day == null) return null;
    // With the source and reset count: after a switch (Google, phone) or an
    // account change the month is asked for again.
    final monthKey =
        '${svc.source.name}|${svc.generation}|${day.year}-${day.month}';
    if (_calMonthAsked != monthKey) {
      _calMonthAsked = monthKey;
      WidgetsBinding.instance.addPostFrameCallback((_) => svc.ensureMonth(day));
    }
    // Timed events are rows of the plan above; here only all-day ones.
    if (!ui.calendarAllDayInPlan) return null;
    final events = svc
        .eventsOn(day)
        .where((e) => !e.isFromApp && e.isAllDay)
        .toList();
    if (events.isEmpty) return null;
    String hm(DateTime? d) => d == null ? '' : hhmmOf(d);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DfLabel(tr('З календаря', 'From the calendar'), count: events.length),
        const SizedBox(height: 8),
        DfGroup(
          children: [
            for (final e in events)
              DfRow(
                onTap: () => openEventEditor(context, day: day, event: e),
                leading: Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: e.colorValue != null
                        ? Color(e.colorValue!)
                        : AppTheme.accent,
                    shape: BoxShape.circle,
                  ),
                ),
                body: DfRowText(
                  title: e.summary.isEmpty
                      ? tr('(без назви)', '(no title)')
                      : e.summary,
                  titleLines: 1,
                  subtitle: e.isAllDay
                      ? tr('Весь день', 'All day')
                      : '${hm(e.start)}–${hm(e.end)}',
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildScheduleTimelineCore() {
    if (_scheduleSlots.isEmpty) {
      return _buildEmptyStatePlaceholder(
        svg: StudyOsSvgIcons.clockHourSvg,
        title: _selectedDayTab == 0
            ? AppStrings.emptyScheduleTitle
            : tr('Розклад на завтра порожній', 'Tomorrow\'s schedule is empty'),
        subtitle: _selectedDayTab == 0
            ? AppStrings.emptyScheduleSubtitle
            : tr(
                'Сплануйте свій день на завтра заздалегідь',
                'Plan your day for tomorrow in advance',
              ),
      );
    }

    // Personalization → Plan view: hour grid instead of the list.
    if (UiPrefsService().planView == 'hours') {
      return KeyedSubtree(
        key: ValueKey('hours_$_activeDate'),
        child: _buildHourGrid(),
      );
    }

    final open = _scheduleSlots.where((s) => !s.isDone).toList();
    // What goes on now stands above the list.
    final liveSlots = open.where((s) => _liveOf(s) != null).toList();
    final activeSlots = open.where((s) => _liveOf(s) == null).toList();
    final completedSlots = _scheduleSlots.where((s) => s.isDone).toList();

    // Keyed by day: another day is a new list (no rows collapsing out).
    Widget group(
      List<_ScheduleSlotModel> slots,
      bool completed, {
      bool live = false,
    }) =>
        AnimatedSize(
          key: ValueKey('slots_${_activeDate}_${live ? 'live' : completed}'),
          duration: AppMotion.of(context, AppMotion.slow),
          curve: AppMotion.easeOut,
          alignment: Alignment.topCenter,
          child: DfAnimatedColumn<_ScheduleSlotModel>(
            items: slots,
            idOf: (s) => s.id,
            separate: live,
            joined: !live,
            wrapInCard: false,
            itemBuilder: (_, s) => DfSwipeDone(
              itemKey: ValueKey('swipe_slot_${s.id}'),
              radius: live ? AppTheme.rCard : 0,
              enabled: _swipePlan && !completed && !s.isDone,
              onDone: () => _slotSwiped(s),
              child: _buildScheduleSlotCard(s),
            ),
          ),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        group(liveSlots, false, live: true),
        if (activeSlots.isNotEmpty) ...[
          if (liveSlots.isNotEmpty) const SizedBox(height: 14),
          DfLabel(
            _selectedDayTab == 0
                ? tr('Далі сьогодні', 'Up next today')
                : tr('Заплановано на завтра', 'Planned for tomorrow'),
            count: activeSlots.length,
          ),
          const SizedBox(height: 10),
        ],
        // Always mounted (see the tasks list): no jump on the last item.
        group(activeSlots, false),
        _doneFoldSlot(
          completedSlots.isEmpty
              ? null
              : DfFold(
                  title: tr('Виконано', 'Done'),
                  count: completedSlots.length,
                  open: _showCompletedSlots,
                  onToggle: () => setState(
                    () => _showCompletedSlots = !_showCompletedSlots,
                  ),
                  child: group(completedSlots, true),
                ),
        ),
      ],
    );
  }

  /// Day as an hour grid: each item is a block placed by its time; items
  /// that overlap stand side by side.
  Widget _buildHourGrid() {
    int? toMin(String t) => parseHhmm(_formatTimeDisplay(t));

    final items = <({_ScheduleSlotModel slot, int a, int b})>[];
    for (final s in _scheduleSlots) {
      final a = toMin(s.startTime);
      if (a == null) continue;
      var b = toMin(s.endTime) ?? a + 30;
      // Ends after midnight (23:00-01:00): put the end on the next day.
      if (b <= a) b += 1440;
      items.add((slot: s, a: a, b: b));
    }
    items.sort((x, y) => x.a.compareTo(y.a));
    if (items.isEmpty) return const SizedBox.shrink();

    const hourH = 60.0;
    final first = (items.first.a ~/ 60).clamp(0, 23);
    final last = ((items.map((e) => e.b).reduce(math.max) + 59) ~/ 60).clamp(
      first + 1,
      48, // an item that crosses midnight extends the grid past 24:00
    );
    double y(int min) => (min - first * 60) / 60 * hourH;

    // Lanes for overlapping items.
    final lanes = <int>[];
    final laneOf = <int>[];
    for (final it in items) {
      var lane = lanes.indexWhere((end) => end <= it.a);
      if (lane == -1) {
        lanes.add(it.b);
        lane = lanes.length - 1;
      } else {
        lanes[lane] = it.b;
      }
      laneOf.add(lane);
    }
    final laneCount = math.max(1, lanes.length);

    final now = DateTime.now();
    var nowMin = now.hour * 60 + now.minute;
    // After midnight the line belongs to the tail of a midnight-crossing item.
    if (last > 24 && nowMin < first * 60) nowMin += 1440;
    final showNow =
        _selectedDayTab == 0 && nowMin >= first * 60 && nowMin <= last * 60;

    return RepaintBoundary(
      child: DfCard(
        padding: const EdgeInsets.fromLTRB(8, 12, 12, 12),
        child: SizedBox(
          height: (last - first) * hourH,
          child: LayoutBuilder(
          builder: (context, box) {
            const labelW = 44.0;
            final laneW = (box.maxWidth - labelW) / laneCount;
            return Stack(
              clipBehavior: Clip.none,
              children: [
                for (var h = first; h <= last; h++) ...[
                  Positioned(
                    left: 0,
                    top: y(h * 60) - 7,
                    width: labelW - 6,
                    child: Text(
                      '${pad2(h % 24)}:00',
                      textAlign: TextAlign.right,
                      style: dfNum(
                        size: 11,
                        weight: FontWeight.w400,
                        color: AppTheme.text3,
                      ),
                    ),
                  ),
                  Positioned(
                    left: labelW,
                    right: 0,
                    top: y(h * 60),
                    child: Container(height: 1, color: AppTheme.line),
                  ),
                ],
                for (var i = 0; i < items.length; i++)
                  Positioned(
                    left: labelW + laneOf[i] * laneW + 2,
                    width: laneW - 4,
                    top: y(items[i].a) + 1,
                    // A short item still fits one line of text at the
                    // user's text size (26 px cut it at 130 %).
                    height: math.max(
                      MediaQuery.textScalerOf(context).scale(26.0),
                      y(items[i].b) - y(items[i].a) - 2,
                    ),
                    child: _hourBlock(items[i].slot),
                  ),
                if (showNow)
                  Positioned(
                    left: labelW - 4,
                    right: 0,
                    top: y(nowMin) - 1,
                    child: Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: AppTheme.danger,
                            shape: BoxShape.circle,
                          ),
                        ),
                        Expanded(
                          child: Container(height: 2, color: AppTheme.danger),
                        ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    ),
    );
  }

  Widget _hourBlock(_ScheduleSlotModel slot) {
    final done = slot.isDone;
    return DfPressable(
      scale: 0.98,
      onTap: () {
        // A calendar event opens its own editor (as in the list): the plan
        // editor would save a copy of it as a plan item.
        final ev = _calEvents[slot.id];
        if (ev != null) {
          final day =
              DateTime.tryParse(_activeDate) ??
              LogicalDateHelper.currentLogicalDate();
          openEventEditor(context, day: day, event: ev);
          return;
        }
        final idx = _scheduleSlots.indexOf(slot);
        if (idx != -1) _showEditScheduleSlotDialog(slot, idx);
      },
      child: Container(
        padding: const EdgeInsets.fromLTRB(8, 4, 6, 4),
        decoration: BoxDecoration(
          color: done ? AppTheme.surface2 : AppTheme.accentSoft,
          borderRadius: BorderRadius.circular(8),
          border: Border(
            left: BorderSide(
              color: done ? AppTheme.text3 : AppTheme.primaryAccent,
              width: 3,
            ),
          ),
        ),
        child: LayoutBuilder(
          builder: (context, box) {
            final tall = box.maxHeight >= 40;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    slot.title,
                    maxLines: tall ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: done ? AppTheme.text3 : AppTheme.text,
                      decoration: done ? TextDecoration.lineThrough : null,
                    ),
                  ),
                ),
                if (tall)
                  Text(
                    '${_formatTimeDisplay(slot.startTime)}–${_formatTimeDisplay(slot.endTime)}',
                    maxLines: 1,
                    style: dfNum(
                      size: 11,
                      weight: FontWeight.w400,
                      color: AppTheme.text2,
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// Start and end minutes of a slot that goes on now, else null.
  ({int from, int length, int left})? _liveOf(_ScheduleSlotModel slot) {
    if (slot.isDone || _selectedDayTab != 0) return null;
    final a = parseHhmm(_formatTimeDisplay(slot.startTime));
    final b = parseHhmm(_formatTimeDisplay(slot.endTime));
    if (a == null || b == null) return null;
    final now = DateTime.now();
    final nowMin = now.hour * 60 + now.minute;
    if (!isNowInSlot(nowMin, a, b)) return null;
    // Wraps past midnight: 23:00-01:00 at 23:30 has 1 h 30 left.
    return (
      from: a,
      length: (b - a + 1440) % 1440,
      left: (b - nowMin + 1440) % 1440,
    );
  }

  void _openSlot(_ScheduleSlotModel slot) {

    final ev = _calEvents[slot.id];
    if (ev != null) {
      final day =
          DateTime.tryParse(_activeDate) ??
          LogicalDateHelper.currentLogicalDate();
      openEventEditor(context, day: day, event: ev);
      return;
    }
    final idx = _scheduleSlots.indexOf(slot);
    if (idx != -1) _showEditScheduleSlotDialog(slot, idx);
    }

  Widget _buildScheduleSlotCard(_ScheduleSlotModel slot) {
    final done = slot.isDone || _completingSlotIds.contains(slot.id);
    final start = _formatTimeDisplay(slot.startTime);
    final end = _formatTimeDisplay(slot.endTime);

    final a = parseHhmm(start), b = parseHhmm(end);
    final live = _liveOf(slot);
    final calendarRow = _isCalendarRow(slot);
    String meta = ItemCategories.label(slot.category);
    if (a != null && b != null && b > a) {
      final d = AppStrings.formatDuration((b - a) ~/ 60, (b - a) % 60);
      meta = meta.isEmpty ? d : '$meta · $d';
    }
    if (calendarRow) {
      // The whole description from the calendar, under the duration.
      meta = [
        meta,
        if (slot.location.isNotEmpty) slot.location,
        if (slot.description.isNotEmpty) slot.description,
      ].where((s) => s.isNotEmpty).join('\n');
    }
    final row = DfRow(
      top: live != null,
      padding: EdgeInsets.fromLTRB(14, live != null ? 12 : 10, 4, live != null ? 0 : 10),
      onTap: live != null ? null : () => _openSlot(slot),
      leading: UiPrefsService().itemColors && !calendarRow
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 3,
                  height: 38,
                  margin: const EdgeInsets.only(right: 11),
                  decoration: BoxDecoration(
                    color: slot.color,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                DfTimeCol(start: start, end: end, done: done),
              ],
            )
          : DfTimeCol(start: start, end: end, done: done),
      body: DfRowText(
        title: slot.title,
        done: done,
        titleLines: 2,
        subtitle: meta,
        subtitleLines: calendarRow ? 40 : 1,
        titleSize: live != null ? 17 : 16,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (calendarRow)
            DfTag(tr('Календар', 'Calendar'), color: AppTheme.text3),
          // Swipe mode: no box on open items; ticked ones can be unticked.
          if (!_swipePlan || slot.isDone)
            DfCheckbox(
              value: done,
              round: true,
              color: AppTheme.success,
              onTap: () => _toggleSlotWithAnimation(slot),
            ),
        ],
      ),
    );
    if (live == null) return KeyedSubtree(key: ValueKey(slot.id), child: row);
    return DfPressable(
      key: ValueKey(slot.id),
      onTap: () => _openSlot(slot),
      scale: 0.99,
      child: DfCard(
        color: AppTheme.surface2,
        borderColor: AppTheme.lineStrong,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            row,
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 12),
              child: DfLiveLine(
                value: live.length == 0 ? 0 : 1 - live.left / live.length,
                left: AppStrings.formatDuration(
                    live.left ~/ 60, live.left % 60),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The filtered and sorted lists of the last build, and what they were
  /// made from: the minute tick and other rebuilds do not filter and sort
  /// again when nothing they use changed.
  Object? _listsKey;
  (List<_DailyTaskViewModel>, List<_DailyTaskViewModel>)? _lists;

  // Checklist mode with [Сьогодні] vs [Завтра] vs [Цього тижня] + Goals on top
  Widget _buildTasksChecklistView() {
    final todayKey = LogicalDateHelper.formatKey(
      LogicalDateHelper.currentLogicalDate(),
    );
    final tomorrowKey = LogicalDateHelper.formatKey(
      LogicalDateHelper.nextLogicalDate(),
    );
    final key = (
      _displayTasks,
      _searchQuery,
      _tasksSubMode,
      todayKey,
      UiPrefsService().taskSort,
      TasksStorageService().taskOrderStamp,
    );
    if (key != _listsKey) {
      _lists = _filterAndSort(todayKey, tomorrowKey);
      _listsKey = key;
    }
    final (activeList, completedList) = _lists!;
    final String emptyTitle;
    final String emptySubtitle;
    if (_tasksSubMode == 0) {
      emptyTitle = AppStrings.emptyTasksTitle;
      emptySubtitle = AppStrings.emptyTasksSubtitle;
    } else if (_tasksSubMode == 1) {
      emptyTitle = tr('Немає задач на завтра', 'No tasks for tomorrow');
      emptySubtitle = tr(
        'Додайте задачі, які плануєте виконати завтра',
        'Add tasks you plan to do tomorrow',
      );
    } else {
      emptyTitle = tr(
        'Немає задач у загальному списку',
        'No tasks in general list',
      );
      emptySubtitle = tr(
        'Додайте стратегічні або майбутні задачі',
        'Add strategic or upcoming tasks',
      );
    }
    return _buildTasksChecklistLists(
      activeList,
      completedList,
      emptyTitle,
      emptySubtitle,
    );
  }

  (List<_DailyTaskViewModel>, List<_DailyTaskViewModel>) _filterAndSort(
    String todayKey,
    String tomorrowKey,
  ) {
    final q = _searchQuery.trim().toLowerCase();
    final hasQuery = q.isNotEmpty;
    final activeList = <_DailyTaskViewModel>[];
    final completedList = <_DailyTaskViewModel>[];

    for (final t in _displayTasks) {
      if (hasQuery) {
        final matchTitle = t.title.toLowerCase().contains(q);
        final matchTag = t.tag.toLowerCase().contains(q);
        final matchDesc = t.description?.toLowerCase().contains(q) ?? false;
        if (!matchTitle && !matchTag && !matchDesc) continue;
      }

      final bool matchesMode;
      if (_tasksSubMode == 0) {
        if (t.isWeeklyTask) {
          matchesMode = false;
        } else if (!t.isCompleted) {
          matchesMode = t.logicalDate == todayKey ||
              t.logicalDate.compareTo(todayKey) < 0;
        } else {
          final compDate = t.completedAtDate ?? t.logicalDate;
          matchesMode = compDate == todayKey || t.logicalDate == todayKey;
        }
      } else if (_tasksSubMode == 1) {
        matchesMode = !t.isWeeklyTask && t.logicalDate == tomorrowKey;
      } else {
        matchesMode =
            t.isWeeklyTask || t.logicalDate.compareTo(tomorrowKey) > 0;
      }
      if (!matchesMode) continue;

      if (t.isCompleted) {
        completedList.add(t);
      } else {
        activeList.add(t);
      }
    }

    return (_sortTasks(activeList), _sortTasks(completedList));
  }

  Widget _buildTasksChecklistLists(
    List<_DailyTaskViewModel> activeList,
    List<_DailyTaskViewModel> completedList,
    String emptyTitle,
    String emptySubtitle,
  ) {
    // Today is computed once per build, not once per card.
    final logicalNow = LogicalDateHelper.currentLogicalDate();
    final todayDate = DateTime(
      logicalNow.year,
      logicalNow.month,
      logicalNow.day,
    );
    // Only the first [_taskLimit] cards of each list are built; the counts
    // still show the whole list.
    final shownActive = activeList.length > _taskLimit
        ? activeList.sublist(0, _taskLimit)
        : activeList;
    final shownDone = completedList.length > _taskLimit
        ? completedList.sublist(0, _taskLimit)
        : completedList;
    _moreTasks =
        activeList.length > _taskLimit ||
        (_showCompletedTasks && completedList.length > _taskLimit);
    Widget group(List<_DailyTaskViewModel> tasks) => AnimatedSize(
      duration: AppMotion.of(context, AppMotion.slow),
      curve: AppMotion.easeOut,
      alignment: Alignment.topCenter,
      child: DfAnimatedColumn<_DailyTaskViewModel>(
        items: tasks,
        idOf: (t) => t.id,
        joined: true,
        itemBuilder: (_, t) => DfSwipeDone(
          itemKey: ValueKey('swipe_task_${t.id}'),
          radius: 0,
          enabled: _swipeTasks && !t.isCompleted,
          onDone: () => _taskSwiped(t),
          child: _buildTaskCard(t, todayDate),
        ),
      ),
    );

    // Active tasks can always be dragged: hold the task and move it (long
    // press on a phone, a short hold with the mouse on a computer). "Change
    // order" also shows drag handles.
    Widget activeGroup(List<_DailyTaskViewModel> tasks) {
      final swipe = _swipeTasks;
      return AnimatedSize(
        duration: AppMotion.of(context, AppMotion.slow),
        curve: AppMotion.easeOut,
        alignment: Alignment.topCenter,
        child: tasks.isEmpty
            ? const SizedBox(width: double.infinity)
            : DfCard(child: ReorderableListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          itemCount: tasks.length,
          onReorderItem: (from, to) => _reorderTask(tasks, from, to),
          proxyDecorator: (child, _, _) => Material(
            color: AppTheme.surface2,
            elevation: 6,
            shadowColor: Colors.black45,
            borderRadius: BorderRadius.circular(AppTheme.rCtl),
            child: child,
          ),
          itemBuilder: (_, i) {
            final t = tasks[i];
            final card = Container(
              decoration: BoxDecoration(
                border: i == 0
                    ? null
                    : Border(top: BorderSide(color: AppTheme.line)),
              ),
              child: DfSwipeDone(
                itemKey: ValueKey('swipe_task_${t.id}'),
                radius: 0,
                enabled: swipe && !_reorderTasks && !t.isCompleted,
                onDone: () => _taskSwiped(t),
                child: _buildTaskCard(t, todayDate),
              ),
            );
            if (_reorderTasks) {
              return Row(
                key: ValueKey('order_${t.id}'),
                children: [
                  ReorderableDragStartListener(
                    index: i,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.grab,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
                        child: StudyOsSvgIcons.icon(
                          StudyOsSvgIcons.dragHandleSvg,
                          color: AppTheme.text3,
                          size: 20,
                        ),
                      ),
                    ),
                  ),
                  Expanded(child: card),
                ],
              );
            }
            return _HoldDragStartListener(
              key: ValueKey('order_${t.id}'),
              index: i,
              child: card,
            );
          },
        )),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (UiPrefsService().showWeeklyGoal ||
            UiPrefsService().showMonthlyGoal) ...[
          _buildGoalsSection(),
          const SizedBox(height: 14),
        ],
        // Search only helps in a long list.
        if (_displayTasks.length >= _searchFrom || _searchQuery.isNotEmpty) ...[
          _buildSearchPill(),
          const SizedBox(height: 14),
        ],
        DfSwitcher(
          child: Column(
            key: ValueKey('tasks_mode_$_tasksSubMode'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: DfLabel(
                      tr('Активні', 'Active'),
                      count: activeList.length,
                    ),
                  ),
                  // Tap mode: dragging needs a button (a long press there
                  // is not used for it).
                  if (!_swipeTasks && activeList.length > 1)
                    DfLink(
                      _reorderTasks
                          ? tr('Готово', 'Done')
                          : tr('Змінити порядок', 'Change order'),
                      svg: _reorderTasks ? null : StudyOsSvgIcons.dragHandleSvg,
                      onTap: () =>
                          setState(() => _reorderTasks = !_reorderTasks),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              if (activeList.isEmpty && completedList.isEmpty)
                _buildEmptyStatePlaceholder(
                  svg: _searchQuery.trim().isNotEmpty
                      ? StudyOsSvgIcons.searchSvg
                      : StudyOsSvgIcons.checklistSvg,
                  title: _searchQuery.trim().isNotEmpty
                      ? tr('Нічого не знайдено', 'Nothing found')
                      : emptyTitle,
                  subtitle: _searchQuery.trim().isNotEmpty
                      ? tr('Спробуйте інший запит', 'Try another query')
                      : emptySubtitle,
                )
              else ...[
                // Always mounted, also when empty: the last row then
                // collapses with the animation instead of the whole block
                // vanishing and the page jumping.
                activeGroup(shownActive),
                _doneFoldSlot(
                  completedList.isEmpty
                      ? null
                      : DfFold(
                          title: tr('Виконано', 'Done'),
                          count: completedList.length,
                          open: _showCompletedTasks,
                          onToggle: () => setState(
                            () => _showCompletedTasks = !_showCompletedTasks,
                          ),
                          child: group(shownDone),
                        ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  static const _searchFrom = 12;

  Widget _buildSearchPill() {
    return Container(
      // At least 48: large system text makes it taller instead of cutting
      // the text.
      constraints: const BoxConstraints(minHeight: 48),
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(AppTheme.rCtl),
        border: Border.all(color: AppTheme.line),
      ),
      child: Row(
        children: [
          StudyOsSvgIcons.icon(
            StudyOsSvgIcons.searchSvg,
            color: AppTheme.text2,
            size: 18,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: _searchController,
              style: TextStyle(color: AppTheme.text, fontSize: 15),
              cursorColor: AppTheme.primaryAccent,
              decoration: InputDecoration(
                hintText: AppStrings.searchTasksHint,
                hintStyle: TextStyle(color: AppTheme.text3, fontSize: 15),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                isDense: true,
                contentPadding: EdgeInsets.zero,
              ),
              // The list is filtered and sorted in build: one rebuild after
              // a short pause, not one per letter.
              onChanged: (val) {
                _searchDebounce?.cancel();
                _searchDebounce = Timer(const Duration(milliseconds: 180), () {
                  if (mounted) {
                    setState(() {
                      _searchQuery = val;
                      _taskLimit = _taskPage;
                    });
                  }
                });
              },
            ),
          ),
          if (_searchQuery.isNotEmpty)
            DfIconButton(
              svg: StudyOsSvgIcons.closeSvg,
              small: true,
              tooltip: tr('Очистити пошук', 'Clear search'),
              onTap: () {
                _searchDebounce?.cancel();
                _searchController.clear();
                setState(() {
                  _searchQuery = '';
                  _taskLimit = _taskPage;
                });
              },
            ),
        ],
      ),
    );
  }

  Widget _buildTaskCard(_DailyTaskViewModel task, DateTime today) {
    final isDone = task.isCompleted;
    final isCompleting = _completingTaskIds.contains(task.id);

    DateTime? targetDate = task.deadline;
    if (targetDate == null && task.logicalDate.isNotEmpty) {
      targetDate = DateTime.tryParse(task.logicalDate);
    }

    final done = isDone || isCompleting;
    String dueText = '';
    Color dueColor = AppTheme.text2;
    if (isDone) {
      dueText = '';
    } else if (targetDate != null) {
      // Calendar days (a DST change makes one day 23 h long).
      final d = LogicalDateHelper.daysBetween(today, targetDate);
      if (d < 0) {
        dueText = d == -1
            ? tr('вчора', 'yesterday')
            : tr('прострочено', 'overdue');
        dueColor = AppTheme.danger;
      } else if (d == 0) {
        // On the "Today" tab every task is for today: no label.
        dueText = _tasksSubMode == 0 ? '' : tr('сьогодні', 'today');
      } else if (d == 1) {
        dueText = _tasksSubMode == 1 ? '' : tr('завтра', 'tomorrow');
      } else if (d < 7) {
        dueText = tr('через $d дн', 'in $d d');
      } else {
        dueText = tr(
          'до ${targetDate.day} ${AppStrings.shortMonth(targetDate.month)}',
          'by ${AppStrings.shortMonth(targetDate.month)} ${targetDate.day}',
        );
      }
    }
    // Long press is kept free: it starts the drag that reorders tasks.
    return DfRow(
      key: ValueKey(task.id),
      padding: EdgeInsets.fromLTRB(
        _swipeTasks && !task.isCompleted ? 16 : 4,
        6,
        4,
        6,
      ),
      onTap: () => _showEditTaskModal(task),
      // Swipe mode: no box on open tasks; done ones can be unticked.
      leading: _swipeTasks && !task.isCompleted
          ? null
          : DfCheckbox(
              value: done,
              round: true,
              color: AppTheme.success,
              onTap: () => _toggleTaskWithAnimation(task.id),
            ),
      body: DfRowText(
        title: task.title,
        done: done,
        titleLines: 2,
        subtitle: task.description,
        subtitleLines: 1,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dueText.isNotEmpty)
            Text(
              dueText,
              style: TextStyle(
                fontSize: 14,
                color: dueColor,
                fontFeatures: AppTheme.tabular,
              ),
            ),
          DfIconButton(
            svg: StudyOsSvgIcons.trashSvg,
            small: true,
            tooltip: tr('Видалити задачу', 'Delete task'),
            onTap: () async {
              final confirmed = await AppConfirmDialog.show(
                context,
                title: tr(
                  'Ви точно хочете видалити?',
                  'Are you sure you want to delete?',
                ),
                message: task.title,
              );
              if (confirmed != true) return;
              if (!await _storeDeleteTask(task.id)) return;
              if (mounted) {
                _loadFromTasksStorage();
                AppToast.show(context, tr('Задачу видалено', 'Task deleted'));
              }
            },
          ),
        ],
      ),
    );
  }
}

/// Starts a reorder drag after the pointer is held still. Phones use the
/// usual long-press time; on a computer a short hold is enough, so a tap
/// still opens the task and a quick sideways move still swipes it.
class _HoldDragStartListener extends ReorderableDragStartListener {
  const _HoldDragStartListener({
    super.key,
    required super.child,
    required super.index,
  });

  static bool get _desktop =>
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.linux;

  @override
  MultiDragGestureRecognizer createRecognizer() =>
      DelayedMultiDragGestureRecognizer(
        debugOwner: this,
        delay: _desktop ? const Duration(milliseconds: 180) : kLongPressTimeout,
      );
}

/// The whole task order after a drag in [shown], a part of [full]: the moved
/// task goes next to its new neighbour, hidden tasks keep their places.
@visibleForTesting
List<String> reorderedFullList({
  required List<String> full,
  required List<String> shown,
  required int from,
  required int to,
}) {
  final seen = <String>{};
  final order = [
    for (final id in full)
      if (seen.add(id)) id,
  ];
  for (final id in shown) {
    if (seen.add(id)) order.add(id);
  }
  final ids = [...shown];
  final moved = ids.removeAt(from);
  ids.insert(to, moved);
  order.remove(moved);
  if (to + 1 < ids.length) {
    order.insert(order.indexOf(ids[to + 1]), moved);
  } else if (to > 0) {
    order.insert(order.indexOf(ids[to - 1]) + 1, moved);
  } else {
    order.insert(0, moved);
  }
  return order;
}

const _ukWdLongPlan = DateNames.ukWeekdaysLong;
const _enWdLongPlan = DateNames.enWeekdaysLong;
const _ukMonthsGenPlan = DateNames.ukMonthsGen;
