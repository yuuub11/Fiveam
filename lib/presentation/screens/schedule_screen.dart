import 'dart:async';
import '../widgets/df_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/localization/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/logical_date_helper.dart';
import '../../domain/models/planner_entities.dart';
import '../../data/services/ui_prefs_service.dart';
import '../../data/services/kpi_schedule_service.dart';
import '../../data/services/settings_service.dart';
import '../widgets/app_toast.dart';
import '../widgets/app_confirm_dialog.dart';
import '../widgets/study_os_svg_icons.dart';
import '../../data/services/google_calendar_service.dart';
import '../../data/services/android_widget_service.dart';
import '../../core/utils/time_format.dart';

class ScheduleScreen extends StatefulWidget {
  final void Function([String? window]) onOpenSettings;
  final VoidCallback onOpenVoice;

  /// Called when the selected or current study week changes (hub subtitle).
  final VoidCallback? onWeekChanged;

  const ScheduleScreen({
    super.key,
    required this.onOpenSettings,
    required this.onOpenVoice,
    this.onWeekChanged,
  });

  @override
  State<ScheduleScreen> createState() => ScheduleScreenState();
}

class ScheduleScreenState extends State<ScheduleScreen>
    with SingleTickerProviderStateMixin {
  final KpiScheduleService _scheduleService = KpiScheduleService();

  int _selectedWeek = 2; // 1, 2, or 3 (Сесія)
  int _currentKpiWeek = 2; // Real official week (1 or 2)
  int get currentKpiWeek => _currentKpiWeek;
  int get selectedWeek => _selectedWeek;
  int _selectedDayIndex = 0;
  bool _isLoading = true;
  String _loadedGroupId = '';
  List<KpiLesson> _allLessons = [];
  List<KpiLesson> _rawGroupLessons = [];
  List<KpiExam> _exams = [];
  late final AnimationController _switchController;
  // Redraws once a minute so the "Now" badge follows the clock.
  Timer? _nowTimer;
  late final Animation<double> _fadeAnimation;
  late final Animation<Offset> _slideAnimation;

  static const List<String> _canonicalDays = [
    'Пн',
    'Вт',
    'Ср',
    'Чт',
    'Пт',
    'Сб'
  ];

  List<int> _computeWeekDates() {
    // Calendar days, not 24-hour steps (DST weeks have 167 or 169 hours).
    // Classes follow the calendar day (they change at 00:00).
    final now = LogicalDateHelper.currentCalendarDate();
    final currentMonday = LogicalDateHelper.mondayOf(now);

    if (_selectedWeek == 3) {
      return List.generate(
          6, (i) => LogicalDateHelper.addDays(currentMonday, i).day);
    }

    DateTime targetMonday;
    if (_selectedWeek == _currentKpiWeek) {
      targetMonday = currentMonday;
    } else {
      // In semester schedule, alternating week corresponds to next week (+7 days)
      targetMonday = LogicalDateHelper.addDays(currentMonday, 7);
    }

    return List.generate(
        6, (i) => LogicalDateHelper.addDays(targetMonday, i).day);
  }

  @override
  void initState() {
    super.initState();
    _nowTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted && TickerMode.valuesOf(context).enabled) setState(() {});
    });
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
    _currentKpiWeek = _scheduleService.getCurrentWeekNumber();
    _selectedWeek = _currentKpiWeek;
    _shownDay = LogicalDateHelper.currentCalendarDate();
    _selectedDayIndex = _shownDay.weekday <= 6 ? _shownDay.weekday - 1 : 0;
    _scheduleService.addListener(_onScheduleChanged);
    SettingsService().addListener(_onSettingsChanged);
    // Room, teacher and class-link switches (Personalization) apply at once.
    UiPrefsService().addListener(_onUiPrefs);
    _loadSchedule();
    _refreshWeek();
  }

  /// The calendar day the screen shows as today (classes change at 00:00).
  DateTime _shownDay = DateTime(2000);

  /// Asks the KPI Campus API for the current week (1 or 2).
  void _refreshWeek() {
    _scheduleService.fetchCurrentWeekNumber().then((w) {
      if (mounted && (_currentKpiWeek != w)) {
        setState(() {
          // Follow the new week only if the user did not pick another view
          // (another week or the exam session) in the meantime.
          if (_selectedWeek == _currentKpiWeek) _selectedWeek = w;
          _currentKpiWeek = w;
        });
        WidgetsBinding.instance
            .addPostFrameCallback((_) => widget.onWeekChanged?.call());
      }
    }).catchError((Object e) => debugPrint('[KPI WEEK] $e'));
  }

  /// After 00:00 the open screen moves to the new day (and the new week on
  /// Monday). Returns true when the day changed.
  bool _followCalendarDay() {
    final today = LogicalDateHelper.currentCalendarDate();
    if (today == _shownDay) return false;
    _shownDay = today;
    final week = _scheduleService.getCurrentWeekNumber();
    final wd = today.weekday;
    setState(() {
      if (_selectedWeek == _currentKpiWeek) _selectedWeek = week;
      _currentKpiWeek = week;
      _selectedDayIndex = wd <= 6 ? wd - 1 : 0;
    });
    widget.onWeekChanged?.call();
    _refreshWeek();
    return true;
  }

  ValueNotifier<int>? _replay;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final r = DfReplayScope.of(context);
    if (r != _replay) {
      _replay?.removeListener(showToday);
      _replay = r;
      _replay?.addListener(showToday);
    }
  }

  /// Every time the KPI tab opens: today's day in the current study week.
  void showToday() {
    if (!mounted) return;
    if (_followCalendarDay()) return;
    final wd = _shownDay.weekday;
    setState(() {
      _selectedWeek = _currentKpiWeek;
      _selectedDayIndex = wd <= 6 ? wd - 1 : 0;
    });
    widget.onWeekChanged?.call();
  }

  /// The week chips stand in the KPI header.
  void switchWeek(int week) {
    if (_selectedWeek == week) return;
    setState(() => _selectedWeek = week);
    _switchController.forward(from: 0.0);
    widget.onWeekChanged?.call();
  }

  void _switchDay(int dayIndex) {
    if (_selectedDayIndex == dayIndex) return;
    setState(() => _selectedDayIndex = dayIndex);
    _switchController.forward(from: 0.0);
  }

  @override
  void dispose() {
    _nowTimer?.cancel();
    _switchController.dispose();
    _replay?.removeListener(showToday);
    _scheduleService.removeListener(_onScheduleChanged);
    SettingsService().removeListener(_onSettingsChanged);
    UiPrefsService().removeListener(_onUiPrefs);
    super.dispose();
  }

  void _onUiPrefs() {
    if (mounted) setState(() {});
  }

  void _onScheduleChanged() {
    if (!mounted) return;
    _followCalendarDay();
    _loadSchedule(forceRefresh: false);
  }

  Future<void> reloadSchedule() => _loadSchedule(forceRefresh: true);

  void _onSettingsChanged() {
    if (!mounted) return;
    final currentGroupId = SettingsService().cachedSettings.groupId;
    if (currentGroupId != _loadedGroupId) {
      _loadSchedule(forceRefresh: false);
    } else {
      final hidden = SettingsService()
          .cachedSettings
          .hiddenSubjects
          .map((s) => s.trim().toLowerCase())
          .toSet();
      setState(() {
        _allLessons = _rawGroupLessons
            .where((l) => !hidden.contains(l.name.trim().toLowerCase()))
            .toList();
      });
    }
  }

  /// Number of the newest [_loadSchedule] call. An older call that ends
  /// later (another group, a refresh) must not overwrite newer data.
  int _loadSeq = 0;

  Future<void> _loadSchedule({bool forceRefresh = false}) async {
    final seq = ++_loadSeq;
    final groupId = SettingsService().cachedSettings.groupId;
    // Spinner only for the first load or a new group; a refresh keeps the
    // shown lessons until the new ones arrive.
    final firstLoad = groupId != _loadedGroupId ||
        (_rawGroupLessons.isEmpty && _exams.isEmpty);
    if (firstLoad) setState(() => _isLoading = true);
    _loadedGroupId = groupId;
    final List<Object> results;
    try {
      results = await Future.wait([
        _scheduleService.fetchSchedule(
          groupId: groupId,
          forceRefresh: forceRefresh,
          includeHidden: true,
        ),
        _scheduleService.fetchExams(
          groupId: groupId,
          forceRefresh: forceRefresh,
        ),
      ]);
    } catch (e) {
      // Keep what is shown; only stop the spinner.
      if (mounted && seq == _loadSeq) setState(() => _isLoading = false);
      return;
    }
    if (seq != _loadSeq) return;
    final rawLessons = results[0] as List<KpiLesson>;
    final exams = results[1] as List<KpiExam>;
    final hidden = SettingsService()
        .cachedSettings
        .hiddenSubjects
        .map((s) => s.trim().toLowerCase())
        .toSet();
    final filteredLessons = rawLessons
        .where((l) => !hidden.contains(l.name.trim().toLowerCase()))
        .toList();
    if (mounted) {
      setState(() {
        _rawGroupLessons = rawLessons;
        _allLessons = filteredLessons;
        _exams = exams;
        _isLoading = false;
      });
    }
    AndroidWidgetService().requestUpdate();
  }

  Object? _weekLessonsKey;
  List<List<KpiLesson>> _cachedWeekLessons =
      const [<KpiLesson>[], <KpiLesson>[], <KpiLesson>[], <KpiLesson>[], <KpiLesson>[], <KpiLesson>[]];

  List<List<KpiLesson>> _getWeekLessons() {
    final key = (_allLessons, _selectedWeek);
    if (key == _weekLessonsKey) return _cachedWeekLessons;
    final buckets = List.generate(6, (_) => <KpiLesson>[]);
    for (final l in _allLessons) {
      if (l.week != _selectedWeek) continue;
      final normalized =
          KpiScheduleService.normalizeDayName(l.day).toUpperCase();
      for (var i = 0; i < _canonicalDays.length; i++) {
        if (normalized == _canonicalDays[i].toUpperCase()) {
          buckets[i].add(l);
          break;
        }
      }
    }
    for (final b in buckets) {
      b.sort((a, b) => a.time.compareTo(b.time));
    }
    _weekLessonsKey = key;
    _cachedWeekLessons = buckets;
    return buckets;
  }

  Set<String> _overlappingTimesInDay(List<KpiLesson> lessons) {
    final seenTimes = <String, Set<String>>{};
    for (final l in lessons) {
      final shortTime = _hhmm5(l.time);
      seenTimes.putIfAbsent(shortTime, () => <String>{}).add(l.name.trim());
    }
    return {
      for (final e in seenTimes.entries)
        if (e.value.length > 1) e.key,
    };
  }

  void showSubjectSelectorSheet() {
    final allSubjectsSet = <String>{};
    for (final l in _rawGroupLessons) {
      final name = l.name.trim();
      if (name.isNotEmpty) allSubjectsSet.add(name);
    }
    final allSubjects = allSubjectsSet.toList()..sort();

    // Group overlapping elective subjects (same week, day, time with different subject names)
    final overlappingSlots =
        KpiScheduleService.findOverlappingElectiveSlots(_rawGroupLessons);
    final electiveGroups = <String, List<String>>{};
    overlappingSlots.forEach((slotKey, subjects) {
      final signature = subjects.join(' || ');
      if (!electiveGroups.containsKey(signature)) {
        electiveGroups[signature] = subjects;
      }
    });
    final electiveSubjectsFlat = electiveGroups.values.expand((e) => e).toSet();
    final mandatorySubjects =
        allSubjects.where((s) => !electiveSubjectsFlat.contains(s)).toList();

    showAppSheet(
      barrierColor: AppTheme.scrim,
      sheetAnimationStyle: AppTheme.sheetAnimation,
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: AppTheme.elev,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final currentSettings = SettingsService().cachedSettings;
          // Letter case does not count (as in the schedule filter).
          final hiddenSet = currentSettings.hiddenSubjects
              .map((s) => s.trim().toLowerCase())
              .toSet();

          Future<void> toggleSubject(
              String subject, bool shouldBeVisible) async {
            final key = subject.trim().toLowerCase();
            final updatedHidden = currentSettings.hiddenSubjects
                .map((s) => s.trim())
                .where((s) => s.toLowerCase() != key)
                .toSet();
            if (!shouldBeVisible) updatedHidden.add(subject.trim());
            await SettingsService().saveSettings(
              currentSettings.copyWith(hiddenSubjects: updatedHidden.toList()),
            );
            if (!ctx.mounted) return;
            setSheetState(() {});
          }

          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.72,
            minChildSize: 0.45,
            maxChildSize: 0.92,
            builder: (ctx, scrollCtrl) => Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              tr('Вибір моїх предметів', 'Select My Subjects'),
                              style: TextStyle(
                                color: AppTheme.text,
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              tr(
                                'Приховайте чужі вибіркові дисципліни (Ф-каталог), щоб бачити лише свої пари',
                                'Hide elective courses you do not take so only your classes are shown',
                              ),
                              style: TextStyle(
                                  color: AppTheme.text2, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                      if (hiddenSet.isNotEmpty)
                        TextButton(
                          onPressed: () async {
                            await SettingsService().saveSettings(
                              currentSettings
                                  .copyWith(hiddenSubjects: const []),
                            );
                            if (!ctx.mounted) return;
                            setSheetState(() {});
                          },
                          child: Text(
                            tr('Показати всі', 'Show all'),
                            style: TextStyle(
                                color: AppTheme.primaryAccent, fontSize: 12),
                          ),
                        ),
                      IconButton(
                        tooltip: tr('Закрити', 'Close'),
                        onPressed: () => Navigator.pop(ctx),
                        icon: StudyOsSvgIcons.icon(StudyOsSvgIcons.closeSvg,
                            color: AppTheme.text3, size: 18),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: allSubjects.isEmpty
                        ? Center(
                            child: Text(
                              tr('Предметів у розкладі ще немає',
                                  'No subjects in schedule yet'),
                              style: TextStyle(color: AppTheme.text3),
                            ),
                          )
                        : ListView(
                            controller: scrollCtrl,
                            children: [
                              if (electiveGroups.isNotEmpty) ...[
                                Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: AppTheme.primaryAccent
                                        .withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: AppTheme.primaryAccent
                                          .withValues(alpha: 0.35),
                                    ),
                                  ),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      StudyOsSvgIcons.icon(
                                          StudyOsSvgIcons.infoSvg,
                                          color: AppTheme.primaryAccent,
                                          size: 18),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          tr(
                                            'Чому декілька пар стоять на один час? У КПІ вибіркові предмети (Ф-каталог / ЗВО) ставляться в один часовий слот для всієї групи. Залиште галочку лише навпроти того предмета, який обрали ви:',
                                            'Why are multiple classes at the same time? KPI schedules all group elective options in the same time slot. Keep checked only the elective(s) you personally take:',
                                          ),
                                          style: TextStyle(
                                            color: AppTheme.text,
                                            fontSize: 12,
                                            height: 1.35,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  tr('Вибіркові блоки (однаковий час пар)',
                                      'ELECTIVE BLOCKS (SAME TIME SLOT)'),
                                  style: TextStyle(
                                    color: AppTheme.primaryAccent,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: 0,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                ...electiveGroups.values.map((groupSubjects) {
                                  return Container(
                                    margin: const EdgeInsets.only(bottom: 12),
                                    padding:
                                        const EdgeInsets.symmetric(vertical: 6),
                                    decoration: BoxDecoration(
                                      color: AppTheme.surface,
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(
                                          color: AppTheme.line),
                                    ),
                                    child: Column(
                                      children: groupSubjects.map((subj) {
                                        final isVisible =
                                            !hiddenSet.contains(subj.trim().toLowerCase());
                                        return Material(
                                          color: Colors.transparent,
                                          child: CheckboxListTile(
                                            dense: true,
                                            value: isVisible,
                                            activeColor: AppTheme.accentFill,
                                            checkColor: AppTheme.accentFg,
                                            title: Text(
                                              subj,
                                              style: TextStyle(
                                                color: isVisible
                                                    ? AppTheme.text
                                                    : AppTheme.text3,
                                                fontSize: 13,
                                                fontWeight: isVisible
                                                    ? FontWeight.w600
                                                    : FontWeight.normal,
                                                decoration: isVisible
                                                    ? null
                                                    : TextDecoration
                                                        .lineThrough,
                                              ),
                                            ),
                                            subtitle: Text(
                                              isVisible
                                                  ? tr(
                                                      'Відображається у розкладі',
                                                      'Shown in schedule')
                                                  : tr('Приховано', 'Hidden'),
                                              style: TextStyle(
                                                color: isVisible
                                                    ? AppTheme.success
                                                    : AppTheme.text3,
                                                fontSize: 12,
                                              ),
                                            ),
                                            onChanged: (val) => toggleSubject(
                                                subj, val ?? true),
                                          ),
                                        );
                                      }).toList(),
                                    ),
                                  );
                                }),
                                const SizedBox(height: 6),
                              ],
                              if (mandatorySubjects.isNotEmpty) ...[
                                Text(
                                  tr('Основні дисципліни групи',
                                      'CORE GROUP SUBJECTS'),
                                  style: TextStyle(
                                    color: AppTheme.text3,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: 0,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Container(
                                  decoration: BoxDecoration(
                                    color: AppTheme.surface,
                                    borderRadius: BorderRadius.circular(14),
                                    border:
                                        Border.all(color: AppTheme.line),
                                  ),
                                  child: Column(
                                    children: mandatorySubjects.map((subj) {
                                      final isVisible =
                                          !hiddenSet.contains(subj.trim().toLowerCase());
                                      return Material(
                                        color: Colors.transparent,
                                        child: CheckboxListTile(
                                          dense: true,
                                          value: isVisible,
                                          activeColor: AppTheme.accentFill,
                                          checkColor: AppTheme.accentFg,
                                          title: Text(
                                            subj,
                                            style: TextStyle(
                                              color: isVisible
                                                  ? AppTheme.text
                                                  : AppTheme.text3,
                                              fontSize: 13,
                                              fontWeight: isVisible
                                                  ? FontWeight.w500
                                                  : FontWeight.normal,
                                              decoration: isVisible
                                                  ? null
                                                  : TextDecoration.lineThrough,
                                            ),
                                          ),
                                          onChanged: (val) =>
                                              toggleSubject(subj, val ?? true),
                                        ),
                                      );
                                    }).toList(),
                                  ),
                                ),
                              ],
                            ],
                          ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  /// Shown name of a stored exam type (stored in Ukrainian as data).
  static String _examTypeLabel(String type) => switch (type) {
        'Екзамен' => tr('Екзамен', 'Exam'),
        'Залік' => tr('Залік', 'Credit test'),
        'Консультація' => tr('Консультація', 'Consultation'),
        _ => type,
      };

  String _localizeLessonType(String raw) {
    final t = raw.trim().toLowerCase();
    if (t.startsWith('лек')) return tr('Лекція', 'Lecture');
    if (t.startsWith('прак')) return tr('Практика', 'Practice');
    if (t.startsWith('лаб')) return tr('Лабораторна', 'Lab');
    if (t.startsWith('конс')) return tr('Консультація', 'Consultation');
    if (t.startsWith('онс')) return tr('ОНС', 'Independent');
    return raw;
  }

  Future<void> _handleZoomClick(KpiLesson lesson) async {
    if (lesson.zoomUrl != null && lesson.zoomUrl!.isNotEmpty) {
      String raw = lesson.zoomUrl!.trim();
      if (!raw.startsWith('http://') && !raw.startsWith('https://')) {
        raw = 'https://$raw';
      }
      final uri = Uri.tryParse(raw);
      if (uri != null && await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
        return;
      }
    }
    _showSetZoomDialog(lesson);
  }

  void _showSetZoomDialog(KpiLesson lesson) {
    final controller = TextEditingController(text: lesson.zoomUrl ?? '');
    int saveScope = 0; // DEFAULT IS 0: strictly this single lesson!
    // A second tap on Save while it runs must not pop the screen below.
    var saving = false;
    final startTime =
        lesson.time.length >= 5 ? lesson.time.substring(0, 5) : lesson.time;

    showAppDialog(
      barrierColor: AppTheme.scrim,
      context: context,
      animationStyle: AppTheme.dialogAnimation,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final exactKey = KpiScheduleService.buildExactLessonKey(
            week: lesson.week,
            day: lesson.day,
            time: lesson.time,
            name: lesson.name,
          );
          final exactShortKey = KpiScheduleService.buildExactLessonKey(
            week: lesson.week,
            day: lesson.day,
            time: startTime,
            name: lesson.name,
          );
          final idKey = KpiScheduleService.buildLessonIdKey(lesson.id);
          final specificDayTypeKey = KpiScheduleService.buildLessonKey(
            week: lesson.week,
            day: lesson.day,
            type: lesson.type,
            name: lesson.name,
          );
          final weekTypeKey = KpiScheduleService.buildWeekTypeKey(
            week: lesson.week,
            type: lesson.type,
            name: lesson.name,
          );
          final typeKey = KpiScheduleService.buildTypeKey(
            type: lesson.type,
            name: lesson.name,
          );
          final cleanName = lesson.name.trim();

          return AlertDialog(
            backgroundColor: AppTheme.elev,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  lesson.name,
                  style: TextStyle(
                    color: AppTheme.text,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '$startTime • ${_localizeLessonType(lesson.type)} • ${lesson.day} • ${lesson.week} ${tr('тиждень', 'week')}',
                  style: TextStyle(color: AppTheme.primaryAccent, fontSize: 12),
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr('Посилання на конференцію (Zoom / Meet):',
                        'Conference link (Zoom / Meet):'),
                    style:
                        TextStyle(color: AppTheme.text2, fontSize: 12),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: controller,
                    style: TextStyle(color: AppTheme.text, fontSize: 13),
                    decoration: InputDecoration(
                      hintText: 'https://zoom.us/j/... / meet.google.com/...',
                      hintStyle:
                          TextStyle(color: AppTheme.text3, fontSize: 12),
                      filled: true,
                      fillColor: AppTheme.field,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    tr('Зберегти посилання:', 'Save link scope:'),
                    style: TextStyle(
                      color: AppTheme.text3,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  ...[
                    (
                      0,
                      tr('Тільки для цієї пари ($startTime, ${lesson.day}, ${lesson.week}-й тижд)',
                          'Only this class ($startTime, ${lesson.day}, ${lesson.week}w)'),
                      tr('Діятиме виключно для цієї пари. Інші пари в цей день посилання НЕ отримають',
                          'Applies strictly to this single class. Other lessons on this day will NOT get the link'),
                    ),
                    (
                      1,
                      tr('Для всіх ${lesson.type} на ${lesson.week}-му тижні',
                          'All ${lesson.type} on week ${lesson.week}'),
                      tr('Для всіх пар цього типу на цьому тижні',
                          'For all classes of this type on this week'),
                    ),
                    (
                      2,
                      tr('Для всіх ${lesson.type} (обидва тижні)',
                          'All ${lesson.type} (both weeks)'),
                      tr('Для всіх пар цього типу на 1-му та 2-му тижнях',
                          'For all classes of this type on both weeks'),
                    ),
                    (
                      3,
                      tr('Загальне для дисципліни "${lesson.name}" (усі тижні і типи)',
                          'General for "${lesson.name}" (all weeks & types)'),
                      tr('Для абсолютно всіх пар цього предмету',
                          'For all classes of this subject across schedule'),
                    ),
                  ].map((item) {
                    final isSel = saveScope == item.$1;
                    return InkWell(
                      onTap: () => setDialogState(() => saveScope = item.$1),
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            vertical: 6, horizontal: 4),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: StudyOsSvgIcons.icon(
                                isSel
                                    ? StudyOsSvgIcons.radioCheckedSvg
                                    : StudyOsSvgIcons.radioUncheckedSvg,
                                size: 18,
                                color: isSel
                                    ? AppTheme.primaryAccent
                                    : AppTheme.text3,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.$2,
                                    style: TextStyle(
                                      color: isSel
                                          ? AppTheme.text
                                          : AppTheme.text2,
                                      fontSize: 12,
                                      fontWeight: isSel
                                          ? FontWeight.w600
                                          : FontWeight.normal,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    item.$3,
                                    style: TextStyle(
                                      color: isSel
                                          ? AppTheme.primaryAccent
                                              .withValues(alpha: 0.8)
                                          : AppTheme.text3,
                                      fontSize: 11.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(AppStrings.cancel,
                    style: TextStyle(color: AppTheme.text3)),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.accentFill,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: () async {
                  if (saving) return;
                  saving = true;
                  final url = controller.text.trim();
                  final nav = Navigator.of(ctx);

                  try {
                    // All changes go in one batch (one write, one reload), in
                    // the same order as before: a later entry wins.
                    final existing = await _scheduleService.getZoomLinks();
                    final updates = <String, String>{};
                    void put(String k, String v) {
                      updates.remove(k); // keeps the order of the last write
                      updates[k] = v;
                    }

                    if (saveScope == 0) {
                      // Strict Single-Lesson scope: save ONLY exactKey to avoid duplicate entries in settings!
                      if (url.isEmpty) {
                        // Explicit removal for this exact lesson
                        final hasBroad = existing.containsKey(cleanName) ||
                            existing.containsKey(typeKey) ||
                            existing.containsKey(weekTypeKey) ||
                            existing.containsKey(specificDayTypeKey);
                        put(exactKey, hasBroad ? '__NONE__' : '');
                        // Clean up any legacy redundant keys
                        put(exactShortKey, '');
                        put(idKey, '');
                        put(lesson.id, '');
                      } else {
                        put(exactKey, url);
                        // Clean up any legacy redundant keys
                        put(exactShortKey, '');
                        put(idKey, '');
                        put(lesson.id, '');
                        // Broader links stay: the narrower key wins here, and
                        // other lessons keep theirs.
                      }
                    } else if (saveScope == 1) {
                      put(weekTypeKey, url);
                    } else if (saveScope == 2) {
                      put(typeKey, url);
                    } else {
                      put(cleanName, url);
                    }
                    await _scheduleService.saveZoomLinkBatch(updates);

                    if (mounted) {
                      nav.pop();
                      unawaited(_loadSchedule());
                      AppToast.showSuccess(
                        context,
                        url.isEmpty
                            ? tr('Посилання видалено', 'Link removed')
                            : tr('Посилання збережено для розкладу',
                                'Link saved for schedule'),
                      );
                    }
                  } catch (_) {
                    // Not saved: Save must work again.
                    saving = false;
                    if (ctx.mounted) {
                      AppToast.showError(
                        ctx,
                        tr('Не вдалося зберегти посилання',
                            'Could not save the link'),
                      );
                    }
                  }
                },
                child: Text(AppStrings.save,
                    style: TextStyle(color: AppTheme.accentFg)),
              ),
            ],
          );
        },
      ),
    ).whenComplete(() => disposeAfterClose([controller]));
  }

  @override
  Widget build(BuildContext context) {
    final weekLessons = _getWeekLessons();
    final dayLessons = weekLessons[_selectedDayIndex];
    final overlappingTimes = _overlappingTimesInDay(dayLessons);
    final now = DateTime.now();
    final groupCode = SettingsService().cachedSettings.groupCode;
    final dayLabels = AppStrings.kpiDaysUpper;
    final weekDates = _computeWeekDates();
    final desk = dfIsDesktop(context);

    Widget animated(Widget child) => FadeTransition(
          opacity: _fadeAnimation,
          child: SlideTransition(position: _slideAnimation, child: child),
        );

    Widget dayChip(int index) => Expanded(
          child: DfDayChip(
            top: dayLabels[index].toLowerCase(),
            main: '${weekDates[index]}',
            height: 56,
            selected: index == _selectedDayIndex,
            dot: weekLessons[index].isNotEmpty,
            onTap: () => _switchDay(index),
          ),
        );

    Widget lessons() {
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
      if (groupCode.isEmpty && dayLessons.isEmpty) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DfEmpty(
              svg: StudyOsSvgIcons.graduationCapSvg,
              title: tr('Групу ще не обрано', 'No study group selected yet'),
              text: tr(
                'Оберіть навчальну групу в налаштуваннях один раз, і додаток запамʼятає її.',
                'Select your study group in Settings once, and the app will remember it.',
              ),
            ),
            const SizedBox(height: 10),
            DfButton(
              label: tr(
                  'Обрати групу в налаштуваннях', 'Select Group in Settings'),
              svg: StudyOsSvgIcons.settingsGearSvg,
              kind: DfButtonKind.secondary,
              onTap: () => widget.onOpenSettings('kpi_group'),
            ),
          ],
        );
      }
      if (dayLessons.isEmpty) {
        return DfEmpty(
          svg: StudyOsSvgIcons.calendarSvg,
          title: AppStrings.noClassesToday,
          text: AppStrings.freeDayOrSelfStudy,
        );
      }
      return RepaintBoundary(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, lesson) in dayLessons.indexed) ...[
              if (i > 0) const SizedBox(height: 10),
              _buildLessonCard(
                lesson,
                // "Now" is the real current week, not the week being viewed:
                // week 1 viewed during week 2 has no current lesson.
                _scheduleService.isLessonActive(lesson, now, _currentKpiWeek),
                KpiScheduleService.getPairNumber(lesson.time),
                isOverlapping: overlappingTimes.contains(_hhmm5(lesson.time)),
              ),
            ],
          ],
        ),
      );
    }

    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: RefreshIndicator(
        onRefresh: () => _loadSchedule(forceRefresh: true),
        color: AppTheme.primaryAccent,
        backgroundColor: AppTheme.elev,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(desk ? 32 : 16, 0, desk ? 32 : 16, 130),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_selectedWeek == 3) ...[
                    DfEnter(
                        index: 3,
                        child: animated(_buildSessionView(groupCode))),
                    const SizedBox(height: 14),
                    DfButton(
                      label: tr('Додати іспит', 'Add exam'),
                      svg: StudyOsSvgIcons.plusSvg,
                      kind: DfButtonKind.secondary,
                      expand: true,
                      onTap: showAddExamDialog,
                    ),
                  ] else ...[
                    DfEnter(
                        index: 3,
                        child: DfCard(
                          padding: const EdgeInsets.all(5),
                          child: Row(
                            children: [
                              for (var i = 0; i < dayLabels.length; i++)
                                dayChip(i),
                            ],
                          ),
                        )),
                    const SizedBox(height: 12),
                    AnimatedSize(
                      duration: AppMotion.of(context, AppMotion.base),
                      curve: AppMotion.easeOut,
                      alignment: Alignment.topCenter,
                      child: overlappingTimes.isNotEmpty
                          ? Padding(
                              padding: const EdgeInsets.only(bottom: 14),
                              child: DfBanner(
                                color: AppTheme.primaryAccent,
                                svg: StudyOsSvgIcons.filterSlidersSvg,
                                text: tr(
                                  'На один час стоять кілька вибіркових дисциплін. Залиште лише свої.',
                                  'Several elective courses share one slot. Keep only yours.',
                                ),
                                action: DfButton(
                                  label: tr('Обрати', 'Select'),
                                  small: true,
                                  onTap: showSubjectSelectorSheet,
                                ),
                              ),
                            )
                          : const SizedBox(width: double.infinity),
                    ),
                    DfEnter(index: 4, child: animated(lessons())),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _handleExamZoomClick(KpiExam exam) async {
    if (exam.zoomUrl != null && exam.zoomUrl!.isNotEmpty) {
      String raw = exam.zoomUrl!.trim();
      if (!raw.startsWith('http://') && !raw.startsWith('https://')) {
        raw = 'https://$raw';
      }
      final uri = Uri.tryParse(raw);
      if (uri != null && await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
        return;
      }
    }
    _showSetExamZoomDialog(exam);
  }

  void _showSetExamZoomDialog(KpiExam exam) {
    final controller = TextEditingController(text: exam.zoomUrl ?? '');
    showAppDialog(
      barrierColor: AppTheme.scrim,
      context: context,
      animationStyle: AppTheme.dialogAnimation,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.elev,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          exam.subject,
          style: TextStyle(
              color: AppTheme.text, fontSize: 16, fontWeight: FontWeight.w600),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr('Посилання на конференцію (Zoom / Meet):',
                  'Conference link (Zoom / Meet):'),
              style: TextStyle(color: AppTheme.text2, fontSize: 12),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: controller,
              style: TextStyle(color: AppTheme.text, fontSize: 13),
              decoration: InputDecoration(
                hintText: 'https://zoom.us/j/... / meet.google.com/...',
                hintStyle: TextStyle(color: AppTheme.text3, fontSize: 12),
                filled: true,
                fillColor: AppTheme.field,
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppTheme.rCtl)),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(AppStrings.cancel,
                style: TextStyle(color: AppTheme.text3)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.accentFill,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: () async {
              final url = controller.text.trim();
              Navigator.pop(ctx);
              try {
                await _scheduleService.saveZoomLink(exam.subject, url);
                await _loadSchedule();
              } catch (_) {
                // The dialog is closed already: report on the screen.
                if (mounted) {
                  AppToast.showError(
                    context,
                    tr('Не вдалося зберегти посилання',
                        'Could not save the link'),
                  );
                }
                return;
              }
              if (mounted) {
                AppToast.showSuccess(
                  context,
                  url.isEmpty
                      ? tr('Посилання видалено', 'Link removed')
                      : tr('Посилання збережено', 'Link saved'),
                );
              }
            },
            child: Text(AppStrings.save,
                style: TextStyle(color: AppTheme.accentFg)),
          ),
        ],
      ),
    ).whenComplete(() => disposeAfterClose([controller]));
  }

  static String _hhmm5(String t) => t.length >= 5 ? t.substring(0, 5) : t;

  /// "name: …" inside an API text value (compiled once).
  static final RegExp _apiNameRe = RegExp(r'name:\s*([^,}]+)');

  void showAddExamDialog() {
    // A second tap on Save while it runs must not add the exam twice.
    var saving = false;
    final subjectCtrl = TextEditingController();
    final lecturerCtrl = TextEditingController();
    final roomCtrl = TextEditingController();
    final timeCtrl = TextEditingController(text: '10:00');
    DateTime selectedDate = LogicalDateHelper.addDays(
        LogicalDateHelper.currentLogicalDate(), 7);
    String selectedType = 'Екзамен';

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
        builder: (ctx, setModalState) => Padding(
          padding: EdgeInsets.only(
            left: 20,
            right: 20,
            top: 0,
            bottom: MediaQuery.viewInsetsOf(ctx).bottom + 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    tr('Додати іспит / залік сесії', 'Add Exam / Credit'),
                    style: TextStyle(
                      color: AppTheme.text,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(ctx),
                    icon: StudyOsSvgIcons.icon(
                      StudyOsSvgIcons.closeSvg,
                      color: AppTheme.text3,
                      size: 18,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: subjectCtrl,
                style: TextStyle(color: AppTheme.text),
                decoration: InputDecoration(
                  labelText: tr('Назва дисципліни', 'Subject name'),
                  labelStyle:
                      TextStyle(color: AppTheme.text3, fontSize: 12),
                  filled: true,
                  fillColor: AppTheme.field,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: ['Екзамен', 'Залік', 'Консультація'].map((type) {
                  final isSel = selectedType == type;
                  return Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: InkWell(
                        onTap: () => setModalState(() => selectedType = type),
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: isSel
                                ? AppTheme.primaryAccent
                                : AppTheme.field,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            _examTypeLabel(type),
                            style: TextStyle(
                              color: isSel
                                  ? AppTheme.accentFg
                                  : AppTheme.text2,
                              fontSize: 12,
                              fontWeight:
                                  isSel ? FontWeight.w600 : FontWeight.normal,
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: () async {
                        final picked = await showDatePicker(
                          context: ctx,
                          initialDate: selectedDate,
                          firstDate: DateTime(
                              LogicalDateHelper.currentLogicalDate().year - 1),
                          lastDate: DateTime(
                              LogicalDateHelper.currentLogicalDate().year + 2),
                        );
                        if (picked != null) {
                          setModalState(() => selectedDate = picked);
                        }
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 12),
                        decoration: BoxDecoration(
                          color: AppTheme.field,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          children: [
                            StudyOsSvgIcons.icon(
                              StudyOsSvgIcons.calendarSvg,
                              size: 16,
                              color: AppTheme.primaryAccent,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '${pad2(selectedDate.day)}.${pad2(selectedDate.month)}.${selectedDate.year}',
                              style:
                                  TextStyle(color: AppTheme.text, fontSize: 13),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: timeCtrl,
                      style: TextStyle(color: AppTheme.text),
                      decoration: InputDecoration(
                        labelText: tr('Час (HH:mm)', 'Time (HH:mm)'),
                        labelStyle:
                            TextStyle(color: AppTheme.text3, fontSize: 12),
                        filled: true,
                        fillColor: AppTheme.field,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: lecturerCtrl,
                      style: TextStyle(color: AppTheme.text),
                      decoration: InputDecoration(
                        labelText: tr('Викладач', 'Lecturer'),
                        labelStyle:
                            TextStyle(color: AppTheme.text3, fontSize: 12),
                        filled: true,
                        fillColor: AppTheme.field,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: roomCtrl,
                      style: TextStyle(color: AppTheme.text),
                      decoration: InputDecoration(
                        labelText: tr('Аудиторія', 'Room'),
                        labelStyle:
                            TextStyle(color: AppTheme.text3, fontSize: 12),
                        filled: true,
                        fillColor: AppTheme.field,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.accentFill,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  onPressed: () async {
                    final subj = subjectCtrl.text.trim();
                    if (subj.isEmpty || saving) return;
                    // "9:5" -> "09:05"; text that is not a time is refused
                    // (the calendar event and sorting need a real time).
                    final rawTime = timeCtrl.text.trim();
                    final time =
                        rawTime.isEmpty ? '10:00' : normalizeHhmm(rawTime, empty: '');
                    if (parseHhmm(time) == null) {
                      AppToast.showError(ctx,
                          tr('Час у форматі ГГ:ХХ, наприклад 10:00', 'Time as HH:MM, for example 10:00'));
                      return;
                    }
                    saving = true;
                    final exam = KpiExam(
                      id: 'custom_exam_${DateTime.now().millisecondsSinceEpoch}',
                      subject: subj,
                      date: selectedDate,
                      time: time,
                      lecturerName: lecturerCtrl.text.trim().isEmpty
                          ? null
                          : lecturerCtrl.text.trim(),
                      room: roomCtrl.text.trim().isEmpty
                          ? null
                          : roomCtrl.text.trim(),
                      type: selectedType,
                    );
                    try {
                      await _scheduleService.addCustomExam(exam);
                    } catch (e) {
                      // Not saved: the button must work again.
                      saving = false;
                      if (ctx.mounted) {
                        AppToast.showError(
                            ctx,
                            tr('Не вдалося зберегти іспит',
                                'Could not save the exam'));
                      }
                      return;
                    }
                    if (ctx.mounted) Navigator.pop(ctx);
                    unawaited(_loadSchedule());
                  },
                  child: Text(
                    tr('Зберегти в розклад сесії', 'Save to Exam Session'),
                    style: TextStyle(
                        color: AppTheme.text, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ).whenComplete(() => disposeAfterClose([subjectCtrl, lecturerCtrl, roomCtrl, timeCtrl]));
  }

  Widget _buildSessionView(String groupCode) {
    if (_exams.isEmpty) {
      return DfEmpty(
        svg: StudyOsSvgIcons.graduationCapSvg,
        title: tr('Сесія ще не призначена', 'No exam session yet'),
        text: tr(
          'Коли університет опублікує розклад сесії для $groupCode, він зʼявиться тут. Іспити можна додати і вручну.',
          'When the university publishes the exam schedule for $groupCode, it will appear here. You can also add exams manually.',
        ),
      );
    }

    final sortedExams = List<KpiExam>.from(_exams)
      ..sort((a, b) => a.date.compareTo(b.date));
    final now = LogicalDateHelper.currentLogicalDate();
    final today = DateTime(now.year, now.month, now.day);

    String examType(String raw) {
      final t = raw.trim().toLowerCase();
      if (t.contains('конс') || t.contains('consult')) return 'Консультація';
      if (t.contains('залік') || t.contains('assess') || t.contains('credit')) {
        return 'Залік';
      }
      if (t.contains('іспит') || t.contains('екзам') || t.contains('exam')) {
        return 'Екзамен';
      }
      return raw;
    }

    /// The API sometimes sends a map ("{id: ..., name: ...}") instead of a name.
    String? cleanName(String? raw) {
      if (raw == null) return null;
      final v = raw.trim();
      if (v.isEmpty) return null;
      if (v.startsWith('{') || v.contains('id:')) {
        final m = _apiNameRe.firstMatch(v);
        final n = m?.group(1)?.trim();
        return (n == null || n.isEmpty || n == 'null') ? null : n;
      }
      return v;
    }

    Widget examRow(KpiExam exam) {
      // Calendar days (a DST change makes one day 23 h long).
      final diffDays = LogicalDateHelper.daysBetween(today, exam.date);
      final passed = diffDays < 0;
      final type = examType(exam.type).toLowerCase();
      final typeColor = type.contains('іспит') || type.contains('екзамен')
          ? AppTheme.danger
          : type.contains('конс')
              ? AppTheme.info
              : AppTheme.warning;
      final hasZoom = exam.zoomUrl != null && exam.zoomUrl!.isNotEmpty;
      final meta = [
        if (exam.time != null && exam.time!.isNotEmpty) exam.time!,
        if (cleanName(exam.lecturerName) != null) cleanName(exam.lecturerName)!,
        if (cleanName(exam.room) != null)
          '${tr('Ауд.', 'Room')} ${cleanName(exam.room)!}',
      ].join(' · ');

      return DfRow(
        key: ValueKey('exam_${exam.id}'),
        top: true,
        leading: SizedBox(
          width: 46,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${exam.date.day}',
                  style: dfNum(
                      size: 14.5,
                      height: 1.3,
                      color: passed ? AppTheme.text3 : AppTheme.text)),
              Text(AppStrings.shortMonth(exam.date.month),
                  style: TextStyle(
                      fontSize: 12.5, height: 1.3, color: AppTheme.text3)),
            ],
          ),
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DfRowText(title: exam.subject, done: passed, subtitle: meta),
            const SizedBox(height: 6),
            Wrap(
              spacing: 10,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                DfTag(_examTypeLabel(examType(exam.type)), color: typeColor),
                DfLink(
                  hasZoom
                      ? tr('Відкрити Zoom', 'Open Zoom')
                      : tr('Додати Zoom', 'Add Zoom'),
                  svg: hasZoom
                      ? StudyOsSvgIcons.videoCameraSvg
                      : StudyOsSvgIcons.linkSvg,
                  onTap: () => _handleExamZoomClick(exam),
                ),
              ],
            ),
          ],
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  passed
                      ? '—'
                      : (diffDays == 0 ? tr('Сьогодні', 'Today') : '$diffDays'),
                  style: dfNum(
                    size: 14,
                    color: diffDays == 0
                        ? AppTheme.success
                        : diffDays == 1
                            ? AppTheme.warning
                            : AppTheme.text,
                  ),
                ),
                if (!passed && diffDays > 0)
                  Text(tr(ukDaysWord(diffDays), diffDays == 1 ? 'day' : 'days'),
                      style: TextStyle(fontSize: 12.5, color: AppTheme.text3)),
                if (passed)
                  Text(tr('завершено', 'passed'),
                      style: TextStyle(fontSize: 12.5, color: AppTheme.text3)),
              ],
            ),
            if (exam.id.startsWith('custom_exam_'))
              DfIconButton(
                svg: StudyOsSvgIcons.trashSvg,
                small: true,
                tooltip: tr('Видалити', 'Delete'),
                onTap: () async {
                  final confirmed = await AppConfirmDialog.show(
                    context,
                    title: tr('Ви точно хочете видалити?',
                        'Are you sure you want to delete?'),
                    message: exam.subject,
                  );
                  if (confirmed != true || !mounted) return;
                  try {
                    await _scheduleService.deleteCustomExam(exam.id);
                    await _loadSchedule();
                  } catch (e) {
                    debugPrint('[EXAM DELETE] $e');
                    if (mounted) {
                      AppToast.showError(
                          context,
                          tr('Не вдалося видалити іспит',
                              'Could not delete the exam'));
                    }
                  }
                },
              ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DfLabel(
          tr('Іспити та заліки', 'Exams & credits'),
          count: sortedExams.length,
          trailing: DfLink(
            tr('У календар', 'To calendar'),
            svg: StudyOsSvgIcons.calendarSvg,
            onTap: () async {
              final count = await GoogleCalendarService()
                  .syncAllExams(exams: sortedExams);
              if (!mounted) return;
              if (count > 0) {
                AppToast.showSuccess(
                  context,
                  tr(
                      'Синхронізовано з календарем: $count '
                          '${ukPlural(count, 'іспит', 'іспити', 'іспитів')}',
                      'Synced $count ${enPlural(count, 'exam', 'exams')} to calendar'),
                );
              } else {
                // Nothing was written: no phone calendar here (Windows,
                // web) or no calendar permission.
                AppToast.showError(
                  context,
                  tr('Іспити не додано в календар. Потрібен календар телефону і дозвіл на доступ до нього.',
                      'No exams were added. A phone calendar and access to it are needed.'),
                );
              }
            },
          ),
        ),
        const SizedBox(height: 8),
        DfGroup(children: [for (final e in sortedExams) examRow(e)]),
      ],
    );
  }

  Widget _buildLessonCard(KpiLesson lesson, bool isActive, int slotNumber,
      {bool isOverlapping = false}) {
    final startTime =
        lesson.time.length >= 5 ? lesson.time.substring(0, 5) : lesson.time;
    final endTime = lesson.endTime.length >= 5
        ? lesson.endTime.substring(0, 5)
        : lesson.endTime;
    final hasZoom = lesson.zoomUrl != null && lesson.zoomUrl!.isNotEmpty;
    final showLink = UiPrefsService().lessonLinkVisible(lesson.id, lesson.type);
    final lt = lesson.type.toLowerCase();
    final isLecture = lt.contains('лек') || lt.contains('lect');
    final isLab = lt.contains('лаб') || lt.contains('lab');
    final typeColor = isLecture
        ? AppTheme.info
        : (isLab ? AppTheme.warning : AppTheme.violet);
    final typeLabel = isLecture
        ? tr('Лекція', 'Lecture')
        : (isLab ? tr('Лабораторна', 'Lab') : tr('Практика', 'Practice'));
    final from = parseHhmm(startTime), to = parseHhmm(endTime);
    final now = DateTime.now();
    final nowMin = now.hour * 60 + now.minute;
    // Over today: the card goes quiet, its link stays.
    final past = !isActive &&
        to != null &&
        _selectedWeek == _currentKpiWeek &&
        _selectedDayIndex == _shownDay.weekday - 1 &&
        to <= nowMin;
    final pair = '$slotNumber ${tr('пара', 'class')}';
    // Personalization → KPI classes: teacher and room can be hidden.
    final ui = UiPrefsService();
    final meta = [
      // The room goes first: a long teacher name must not push it out.
      if (ui.showRoom && lesson.location?.isNotEmpty == true)
        // "онлайн" is a place too, but not a room.
        RegExp(r'\d').hasMatch(lesson.location!)
            ? '${tr('ауд.', 'room')} ${lesson.location}'
            : lesson.location!,
      if (ui.teacherText(lesson.lecturer).isNotEmpty)
        ui.teacherText(lesson.lecturer),
      pair,
    ].join(' · ');

    // Every class has its link; the one that goes on now is filled.
    final zoomBg = isActive ? AppTheme.accentFill : AppTheme.surface2;
    final zoomFg = isActive ? AppTheme.accentFg : AppTheme.primaryAccent;
    final zoom = DfPressable(
      onTap: () => _handleZoomClick(lesson),
      onLongPress: () => _showSetZoomDialog(lesson),
      minTouch: 48,
      borderRadius: BorderRadius.circular(12),
      tooltip: hasZoom
          ? tr('Відкрити Zoom', 'Open Zoom')
          : tr('Додати Zoom', 'Add Zoom'),
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 13),
        decoration: BoxDecoration(
          color: hasZoom ? zoomBg : Colors.transparent,
          border: hasZoom ? null : Border.all(color: AppTheme.lineStrong),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            StudyOsSvgIcons.icon(
              hasZoom ? StudyOsSvgIcons.linkSvg : StudyOsSvgIcons.plusSvg,
              size: 16,
              color: hasZoom ? zoomFg : AppTheme.text2,
            ),
            const SizedBox(width: 6),
            Text(
              'Zoom',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: hasZoom ? zoomFg : AppTheme.text2,
              ),
            ),
          ],
        ),
      ),
    );
    final textColor = past ? AppTheme.text2 : AppTheme.text;

    return DfPressable(
      key: ValueKey('lesson_${lesson.id}_${lesson.time}_${lesson.name}'),
      // The card opens the link editor (also in Settings → Zoom links).
      onTap: showLink ? () => _showSetZoomDialog(lesson) : null,
      scale: 0.99,
      child: DfCard(
        color: isActive ? AppTheme.surface2 : null,
        borderColor: isActive ? AppTheme.lineStrong : null,
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 46,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(startTime,
                          style: dfNum(
                              size: 15, height: 1.35, color: textColor)),
                      Text(endTime,
                          style: dfNum(
                              size: 13,
                              height: 1.35,
                              weight: FontWeight.w400,
                              color: AppTheme.text2)),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        typeLabel,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.4,
                          fontWeight: FontWeight.w600,
                          color: past ? AppTheme.text2 : typeColor,
                        ),
                      ),
                      Text(
                        lesson.name,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 17,
                          height: 1.3,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.25,
                          color: textColor,
                        ),
                      ),
                      if (isOverlapping)
                DfLink(
                  tr('Приховати', 'Hide'),
                  svg: StudyOsSvgIcons.eyeOffSvg,
                  color: AppTheme.text2,
                  onTap: () async {
                    final currentSettings = SettingsService().cachedSettings;
                    final targetKey = lesson.name.trim().toLowerCase();
                    final updatedHidden = currentSettings.hiddenSubjects
                        .map((s) => s.trim())
                        .where((s) => s.toLowerCase() != targetKey)
                        .toList()
                      ..add(lesson.name.trim());
                    try {
                      await SettingsService().saveSettings(currentSettings
                          .copyWith(hiddenSubjects: updatedHidden));
                    } catch (e) {
                      debugPrint('[HIDE SUBJECT] $e');
                      if (mounted) {
                        AppToast.showError(
                            context,
                            tr('Не вдалося приховати предмет',
                                'Could not hide the subject'));
                      }
                      return;
                    }
                    if (mounted) {
                      AppToast.showSuccess(
                          context,
                          tr('Предмет приховано з розкладу',
                              'Subject hidden from schedule'));
                    }
                  },
                ),
                    ],
                  ),
                ),
                if (showLink) ...[const SizedBox(width: 10), zoom],
                if (lesson.id.startsWith('custom_'))
                  DfIconButton(
              svg: StudyOsSvgIcons.trashSvg,
              small: true,
              tooltip: tr('Видалити', 'Delete'),
              onTap: () async {
                final confirmed = await AppConfirmDialog.show(
                  context,
                  title: tr('Ви точно хочете видалити?',
                      'Are you sure you want to delete?'),
                  message: lesson.name,
                );
                if (confirmed != true || !mounted) return;
                try {
                  await _scheduleService.deleteCustomLesson(lesson.id);
                  await _loadSchedule();
                } catch (e) {
                  debugPrint('[LESSON DELETE] $e');
                  if (mounted) {
                    AppToast.showError(
                        context,
                        tr('Не вдалося видалити пару',
                            'Could not delete the class'));
                  }
                }
              },
            ),
              ],
            ),
            // Under the link too, so a long teacher name fits.
            if (meta.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 56, top: 3),
                child: Text(
                  meta,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.35,
                    color: AppTheme.text2,
                  ),
                ),
              ),
            if (isActive && from != null && to != null && to > from)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: DfLiveLine(
                  value: (nowMin - from) / (to - from),
                  left: AppStrings.formatDuration(
                      (to - nowMin) ~/ 60, (to - nowMin) % 60),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
