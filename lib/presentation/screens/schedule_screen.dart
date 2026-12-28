import 'dart:async';
import '../widgets/df_ui.dart';
import '../widgets/extra_class_sheet.dart';
import '../widgets/party_face.dart';
import '../widgets/date_picker_sheet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/localization/app_strings.dart';
import '../../core/localization/date_names.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/logical_date_helper.dart';
import '../../domain/models/planner_entities.dart';
import '../../data/services/ui_prefs_service.dart';
import '../../data/services/kpi_schedule_service.dart';
import '../../data/services/settings_service.dart';
import '../widgets/app_toast.dart';
import '../widgets/app_confirm_dialog.dart';
import '../widgets/cupertino_wheel_time_picker.dart';
import '../widgets/link_sheet.dart';
import '../widgets/study_os_svg_icons.dart';
import '../../data/services/google_calendar_service.dart';
import '../../data/services/android_widget_service.dart';
import '../../core/utils/time_format.dart';
import '../../core/utils/error_log.dart';
import '../../core/utils/text_fold.dart';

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
    }).catchError((Object e) => ErrorLog.note('KPI WEEK', e));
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
    final allSubjects = allSubjectsSet.toList()..sort(compareUk);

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

    showDfSheet<void>(
      context,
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

          Widget row(String subj) {
            final visible = !hiddenSet.contains(subj.trim().toLowerCase());
            return DfRow(
              onTap: () => toggleSubject(subj, !visible),
              body: DfRowText(
                title: subj,
                titleSize: 15,
                titleWeight: FontWeight.w500,
                subtitle: visible ? null : tr('Приховано', 'Hidden'),
              ),
              trailing: DfSwitch(
                value: visible,
                onChanged: (v) => toggleSubject(subj, v),
              ),
            );
          }

          return DfSheetBody(
            title: tr('Мої предмети', 'My subjects'),
            subtitle: tr(
              'Вимкніть ті, на які не ходите',
              'Turn off the ones you do not take',
            ),
            showClose: true,
            children: [
              if (allSubjects.isEmpty)
                DfText(
                  tr(
                    'Предметів у розкладі ще немає',
                    'No subjects in schedule yet',
                  ),
                ),
              if (electiveGroups.isNotEmpty) ...[
                DfLabel(
                  tr('Вибіркові в один час', 'Electives at the same time'),
                ),
                DfText(
                  tr(
                    'КПІ ставить вибіркові предмети всієї групи на один час. Залиште той, який обрали ви.',
                    'KPI puts all electives of the group at the same time. Keep the one you take.',
                  ),
                ),
                for (final g in electiveGroups.values)
                  DfGroup(
                    color: AppTheme.surface,
                    children: [for (final subj in g) row(subj)],
                  ),
              ],
              if (mandatorySubjects.isNotEmpty) ...[
                DfLabel(tr('Основні предмети', 'Core subjects')),
                DfGroup(
                  color: AppTheme.surface,
                  children: [for (final subj in mandatorySubjects) row(subj)],
                ),
              ],
              if (hiddenSet.isNotEmpty)
                DfButton(
                  expand: true,
                  kind: DfButtonKind.secondary,
                  label: tr('Показати всі', 'Show all'),
                  onTap: () async {
                    await SettingsService().saveSettings(
                      currentSettings.copyWith(hiddenSubjects: const []),
                    );
                    if (!ctx.mounted) return;
                    setSheetState(() {});
                  },
                ),
            ],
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

  /// The class type in its color: lecture blue, practice red, lab amber.
  Widget _typeTag(String raw) {
    // The full word does not fit next to the room on a 360 px phone.
    final narrow = MediaQuery.sizeOf(context).width < 380;
    final t = raw.trim().toLowerCase();
    final (label, color) = t.startsWith('лек') || t.startsWith('lect')
        ? (tr('Лекція', 'Lecture'), AppTheme.info)
        : t.startsWith('лаб') || t.startsWith('lab')
        ? (narrow ? tr('Лаб.', 'Lab') : tr('Лабораторна', 'Lab'), AppTheme.warning)
        : t.startsWith('конс')
        ? (tr('Консультація', 'Consultation'), AppTheme.violet)
        : t.startsWith('фак')
        ? (tr('Факультатив', 'Elective'), AppTheme.violet)
        : (tr('Практика', 'Practice'), AppTheme.danger);
    return DfTag(label, color: color);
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

  /// "Lectures" etc. for the choice of classes in the link editor.
  String _lessonTypePlural(String raw) {
    final t = raw.trim().toLowerCase();
    if (t.startsWith('лек')) return tr('Усі лекції', 'All lectures');
    if (t.startsWith('прак')) return tr('Усі практики', 'All practicals');
    if (t.startsWith('лаб')) return tr('Усі лабораторні', 'All labs');
    return tr('Усі пари цього типу', 'All classes of this type');
  }

  String _lessonDay(KpiLesson lesson) {
    final i = DateNames.ukWeekdays.indexOf(lesson.day);
    return i < 0 ? lesson.day : AppStrings.weekdaysShort[i];
  }

  void _showSetZoomDialog(KpiLesson lesson) {
    final startTime = _hhmm5(lesson.time);
    final when = '${_lessonDay(lesson)}, $startTime';
    final week = tr('${lesson.week} тиждень', 'week ${lesson.week}');
    final all = _lessonTypePlural(lesson.type);
    showLinkSheet(
      context,
      title: lesson.name,
      info: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _typeTag(lesson.type),
              const SizedBox(width: 10),
              Expanded(child: DfText('$when · $week')),
            ],
          ),
          if (lesson.lecturer?.trim().isNotEmpty == true) ...[
            const SizedBox(height: 8),
            DfText(lesson.lecturer!.trim()),
          ],
        ],
      ),
      link: lesson.zoomUrl ?? '',
      scopes: [
        (0, tr('Тільки ця пара', 'Only this class'), '$when · $week'),
        (1, all, tr('Лише $week', 'Only $week')),
        (2, all, tr('1 і 2 тиждень', 'Weeks 1 and 2')),
        (
          3,
          tr('Увесь предмет', 'The whole subject'),
          tr('Усі типи пар, обидва тижні', 'All class types, both weeks'),
        ),
      ],
      onSave: (url, scope) => _saveLessonLink(lesson, url, scope),
      onDelete: lesson.id.startsWith('custom_')
          ? () => _deleteCustomLesson(lesson)
          : null,
    );
  }

  /// Asks, then deletes a class the user added. True when it is deleted.
  Future<bool> _deleteCustomLesson(KpiLesson lesson) async {
    final confirmed = await AppConfirmDialog.show(
      context,
      title: tr('Видалити пару?', 'Delete the class?'),
      message: lesson.name,
    );
    if (confirmed != true || !mounted) return false;
    try {
      await _scheduleService.deleteCustomLesson(lesson.id);
      await _loadSchedule();
      return true;
    } catch (e) {
      ErrorLog.note('LESSON DELETE', e);
      if (mounted) {
        AppToast.showError(context,
            tr('Не вдалося видалити пару', 'Could not delete the class'));
      }
      return false;
    }
  }

  /// Saves [url] for [lesson] (0), its type this week (1), its type (2) or
  /// the whole subject (3). All changes go in one batch.
  Future<void> _saveLessonLink(KpiLesson lesson, String url, int scope) async {
    final name = lesson.name.trim();
    final typeKey = KpiScheduleService.buildTypeKey(
      type: lesson.type,
      name: lesson.name,
    );
    final weekTypeKey = KpiScheduleService.buildWeekTypeKey(
      week: lesson.week,
      type: lesson.type,
      name: lesson.name,
    );
    final updates = <String, String>{};
    if (scope == 0) {
      String exact(String time) => KpiScheduleService.buildExactLessonKey(
        week: lesson.week,
        day: lesson.day,
        time: time,
        name: lesson.name,
      );
      // Old duplicate keys go away. A broader link stays: the exact key wins.
      updates[exact(_hhmm5(lesson.time))] = '';
      updates[KpiScheduleService.buildLessonIdKey(lesson.id)] = '';
      updates[lesson.id] = '';
      var value = url;
      if (url.isEmpty) {
        final existing = await _scheduleService.getZoomLinks();
        final left = {...existing}
          ..remove(exact(lesson.time))
          ..removeWhere((k, _) => updates.containsKey(k));
        // A broader link, or the own link of an added class, must not come back.
        if (lesson.id.startsWith('custom_') ||
            KpiScheduleService.resolveZoomLink(
                  left,
                  week: lesson.week,
                  day: lesson.day,
                  time: lesson.time,
                  type: lesson.type,
                  name: lesson.name,
                ) !=
                null) {
          value = '__NONE__';
        }
      }
      // The last write wins, also when both keys are the same.
      updates.remove(exact(lesson.time));
      updates[exact(lesson.time)] = value;
    } else {
      updates[scope == 1 ? weekTypeKey : (scope == 2 ? typeKey : name)] = url;
    }
    await _scheduleService.saveZoomLinkBatch(updates);
    if (mounted) unawaited(_loadSchedule());
  }

  @override
  Widget build(BuildContext context) {
    final weekLessons = _getWeekLessons();
    final dayLessons = weekLessons[_selectedDayIndex];
    final overlappingTimes = _overlappingTimesInDay(dayLessons);
    final now = LogicalDateHelper.clock();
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
            // Electives at one time are one class slot: one dot.
            dots: {for (final l in weekLessons[index]) _hhmm5(l.time)}.length,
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
                'Оберіть групу один раз, і додаток запамʼятає її',
                'Choose your group once, and the app will remember it',
              ),
            ),
            const SizedBox(height: 10),
            DfButton(
              label: tr('Обрати групу', 'Choose group'),
              onTap: () => widget.onOpenSettings('kpi_group'),
            ),
            const SizedBox(height: 8),
            DfButton(
              label: tr('Додаткова пара', 'Extra class'),
              kind: DfButtonKind.secondary,
              onTap: () => showExtraClassSheet(context),
            ),
          ],
        );
      }
      if (dayLessons.isEmpty &&
          _scheduleService.scheduleMissing(_loadedGroupId)) {
        return _kpiFailed(
          tr('Розклад не завантажився', 'The schedule did not load'),
        );
      }
      if (dayLessons.isEmpty) {
        return DfEmpty(
          art: const PartyFace(),
          title: AppStrings.noClassesToday,
          text: AppStrings.freeDayJoke,
        );
      }
      Widget card(KpiLesson lesson) {
        // "Now" is the real current week, not the week being viewed:
        // week 1 viewed during week 2 has no current lesson.
        final active = _scheduleService.isLessonActive(
          lesson,
          now,
          _currentKpiWeek,
        );
        return _buildLessonCard(
          lesson,
          active,
          KpiScheduleService.getPairNumber(lesson.time),
          isOverlapping: overlappingTimes.contains(_hhmm5(lesson.time)),
        );
      }

      return RepaintBoundary(
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, lesson) in dayLessons.indexed) ...[
                if (i > 0) const SizedBox(height: 10),
                card(lesson),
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
          padding: EdgeInsets.fromLTRB(desk ? 0 : 16, 0, desk ? 0 : 16, 130),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!_isLoading)
                    ?_copyNotice(
                        empty: _selectedWeek == 3
                            ? _exams.isEmpty
                            : dayLessons.isEmpty),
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
                        child: Row(
                          children: [
                            for (var i = 0; i < dayLabels.length; i++)
                              dayChip(i),
                          ],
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

  void _showSetExamZoomDialog(KpiExam exam) => showLinkSheet(
    context,
    title: exam.subject,
    link: exam.zoomUrl ?? '',
    onSave: (url, _) async {
      await _scheduleService.saveZoomLink(exam.subject, url);
      if (mounted) unawaited(_loadSchedule());
    },
  );

  static String _hhmm5(String t) => t.length >= 5 ? t.substring(0, 5) : t;

  /// "name: …" inside an API text value (compiled once).
  static final RegExp _apiNameRe = RegExp(r'name:\s*([^,}]+)');

  void showAddExamDialog() {
    // Own exams are stored per group: without one there is nowhere to save.
    if (SettingsService().cachedSettings.groupId.trim().isEmpty) {
      AppToast.showError(
        context,
        tr('Спершу оберіть групу КПІ в налаштуваннях',
            'Choose your KPI group in Settings first'),
      );
      return;
    }
    // A second tap on Save while it runs must not add the exam twice.
    var saving = false;
    final subjectCtrl = TextEditingController();
    final lecturerCtrl = TextEditingController();
    final roomCtrl = TextEditingController();
    var time = const TimeOfDay(hour: 10, minute: 0);
    final shake = GlobalKey<DfShakeState>();
    DateTime selectedDate = LogicalDateHelper.addDays(
        LogicalDateHelper.currentCalendarDate(), 7);
    String selectedType = 'Екзамен';

    showDfSheet<void>(
      context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => DfSheetBody(
          title: tr('Новий іспит або залік', 'New exam or credit'),
          showClose: true,
          children: [
            DfShake(
              key: shake,
              controller: subjectCtrl,
              hint: tr('Додайте назву', 'Add a name'),
              child: DfField(
                controller: subjectCtrl,
                label: tr('Предмет', 'Subject'),
                hint: tr('Назва дисципліни', 'Subject name'),
              ),
            ),
            DfSegmented<String>.small(
              value: selectedType,
              onChanged: (v) => setModalState(() => selectedType = v),
              items: [
                for (final t in ['Екзамен', 'Залік', 'Консультація'])
                  DfSeg(t, _examTypeLabel(t)),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: DfPick(
                    label: tr('Дата', 'Date'),
                    svg: StudyOsSvgIcons.calendarSvg,
                    value:
                        '${pad2(selectedDate.day)}.${pad2(selectedDate.month)}.${selectedDate.year}',
                    onTap: () async {
                      final year = LogicalDateHelper.currentCalendarDate().year;
                      final picked = await pickDateSheet(
                        ctx,
                        initialDate: selectedDate,
                        firstDate: DateTime(year - 1),
                        lastDate: DateTime(year + 2),
                      );
                      if (picked != null && ctx.mounted) {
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
                    value: hhmm(time.hour, time.minute),
                    onTap: () async {
                      final picked = await CupertinoWheelTimePicker.show(
                        ctx,
                        initialTime: time,
                      );
                      if (picked != null && ctx.mounted) {
                        setModalState(() => time = picked);
                      }
                    },
                  ),
                ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: DfField(
                    controller: lecturerCtrl,
                    label: tr('Викладач', 'Lecturer'),
                    hint: tr('Необовʼязково', 'Optional'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DfField(
                    controller: roomCtrl,
                    label: tr('Аудиторія', 'Room'),
                    hint: tr('Необовʼязково', 'Optional'),
                  ),
                ),
              ],
            ),
            DfButton(
              expand: true,
              label: AppStrings.save,
              onTap: () async {
                final subj = subjectCtrl.text.trim();
                if (subj.isEmpty) {
                  shake.currentState?.shake();
                  return;
                }
                if (saving) return;
                saving = true;
                final exam = KpiExam(
                  id: 'custom_exam_${DateTime.now().millisecondsSinceEpoch}',
                  subject: subj,
                  date: selectedDate,
                  time: hhmm(time.hour, time.minute),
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
                      tr(
                        'Не вдалося зберегти іспит',
                        'Could not save the exam',
                      ),
                    );
                  }
                  return;
                }
                if (ctx.mounted) Navigator.pop(ctx);
                unawaited(_loadSchedule());
              },
            ),
          ],
        ),
      ),
    ).whenComplete(
      () => disposeAfterClose([subjectCtrl, lecturerCtrl, roomCtrl]),
    );
  }

  void _openKpiSite() => unawaited(launchUrl(
        Uri.https('schedule.kpi.ua', _selectedWeek == 3 ? '/sessions' : '/',
            {'groupId': _loadedGroupId}),
        mode: LaunchMode.externalApplication,
      ));

  Widget? _copyNotice({required bool empty}) {
    final exams = _selectedWeek == 3;
    final missing = exams
        ? _scheduleService.examsMissing(_loadedGroupId)
        : _scheduleService.scheduleMissing(_loadedGroupId);
    final copy = missing
        ? null
        : exams
            ? _scheduleService.shownExamsCopy(_loadedGroupId)
            : _scheduleService.shownCopy(_loadedGroupId);
    if (copy == null && (!missing || empty)) return null;
    final day = copy?.day;
    final from = day == null
        ? ''
        : tr(' від ${day.day} ${DateNames.ukMonthsGen[day.month - 1]}',
            ' of ${day.day} ${DateNames.enMonths[day.month - 1]}');
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: DfBanner(
        text: copy == null
            ? tr(
                '${kpiFailureReason()}. Тут лише те, що ви додали самі.',
                '${kpiFailureReason()}. Only what you added yourself is here.',
              )
            : tr(
                '${kpiFailureReason()}. Показано ${copy.builtIn ? 'вбудовану' : 'збережену'} копію$from, вона могла застаріти.',
                '${kpiFailureReason()}. This is a ${copy.builtIn ? 'built-in' : 'saved'} copy$from; it may be out of date.',
              ),
        action: DfButton(
          label: tr('Сайт КПІ', 'KPI site'),
          small: true,
          kind: DfButtonKind.secondary,
          onTap: _openKpiSite,
        ),
      ),
    );
  }

  /// Empty because KPI did not answer, not because there are no classes.
  Widget _kpiFailed(String title) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DfEmpty(
            svg: StudyOsSvgIcons.graduationCapSvg,
            title: title,
            text: _scheduleService.refusedByKpi
                ? tr(
                    '${kpiFailureReason()}. Розклад можна подивитися на сайті КПІ, а пари й іспити додати вручну.',
                    '${kpiFailureReason()}. See the schedule on the KPI website; you can add classes and exams by hand.',
                  )
                : tr(
                    '${kpiFailureReason()}. Спробуйте пізніше.',
                    '${kpiFailureReason()}. Try again later.',
                  ),
          ),
          const SizedBox(height: 10),
          DfButton(
            label: tr('Відкрити сайт КПІ', 'Open the KPI website'),
            onTap: _openKpiSite,
          ),
          const SizedBox(height: 8),
          DfButton(
            label: tr('Спробувати ще раз', 'Try again'),
            kind: DfButtonKind.secondary,
            onTap: () => unawaited(_loadSchedule(forceRefresh: true)),
          ),
        ],
      );

  Widget _buildSessionView(String groupCode) {
    if (_exams.isEmpty &&
        _scheduleService.examsMissing(_loadedGroupId)) {
      return _kpiFailed(tr('Іспити не завантажилися', 'The exams did not load'));
    }
    if (_exams.isEmpty) {
      return DfEmpty(
        svg: StudyOsSvgIcons.graduationCapSvg,
        title: tr('Сесія ще не призначена', 'No exam session yet'),
        text: groupCode.isEmpty
            ? tr(
                'Оберіть групу, і розклад сесії зʼявиться тут. Іспити можна додати і вручну.',
                'Choose your group, and the exam schedule will appear here. You can also add exams manually.',
              )
            : tr(
                'Коли університет опублікує розклад сесії для $groupCode, він зʼявиться тут. Іспити можна додати і вручну.',
                'When the university publishes the exam schedule for $groupCode, it will appear here. You can also add exams manually.',
              ),
      );
    }

    final sortedExams = List<KpiExam>.from(_exams)
      ..sort(KpiScheduleService.compareExams);
    final now = LogicalDateHelper.currentCalendarDate();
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
          width: dfScaled(context, 46),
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
                    ErrorLog.note('EXAM DELETE', e);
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
              final count = await GoogleCalendarService().syncAllExams(
                  exams: sortedExams,
                  leadMinutes:
                      SettingsService().cachedSettings.alarmLeadMinutes);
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
                // Nothing was written: no calendar connected or no access.
                AppToast.showError(
                  context,
                  tr('Іспити не додано. Підключіть календар у налаштуваннях і дайте доступ до нього.',
                      'No exams were added. Connect a calendar in Settings and allow access to it.'),
                );
              }
            },
          ),
        ),
        const SizedBox(height: 8),
        for (final (i, e) in sortedExams.indexed) ...[
          if (i > 0) const SizedBox(height: 8),
          DfCard(child: examRow(e)),
        ],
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
    final from = parseHhmm(startTime), to = parseHhmm(endTime);
    final now = LogicalDateHelper.clock();
    final nowMin = now.hour * 60 + now.minute;
    final pair = tr('$slotNumber пара', 'Class $slotNumber');
    // Personalization → KPI classes: teacher and room can be hidden.
    final ui = UiPrefsService();
    // "онлайн" is a place too, not a room. A phone shows the number only.
    final place = !ui.showRoom || lesson.location?.isNotEmpty != true
        ? ''
        : RegExp(r'\d').hasMatch(lesson.location!)
        ? (dfIsDesktop(context)
              ? '${tr('ауд.', 'room')} ${lesson.location}'
              : lesson.location!.trim())
        : lesson.location!;
    // A phone has room for short names only; the link editor shows them all.
    final teacher = dfIsDesktop(context)
        ? ui.teacherText(lesson.lecturer)
        : KpiScheduleService.shortTeachers(ui.teacherText(lesson.lecturer));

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
    return DfPressable(
      key: ValueKey('lesson_${lesson.id}_${lesson.time}_${lesson.name}'),
      // The card opens the link editor (also in Settings → Zoom links).
      onTap: showLink ? () => _showSetZoomDialog(lesson) : null,
      scale: 0.99,
      child: DfCard(
        color: isActive ? AppTheme.surface2 : null,
        borderColor: isActive ? AppTheme.lineStrong : null,
        padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 58),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(startTime, style: dfNum(size: 16, height: 1.35)),
                      Text(
                        endTime,
                        style: dfNum(
                          size: 14,
                          height: 1.35,
                          weight: FontWeight.w400,
                          color: AppTheme.text2,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        pair,
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.4,
                          color: AppTheme.text3,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(flex: 2, child: _typeTag(lesson.type)),
                          if (place.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            Flexible(child: _cardText(place)),
                          ],
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        lesson.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 17,
                          height: 1.3,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.25,
                          color: AppTheme.text,
                        ),
                      ),
                      if (teacher.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        _cardText(teacher),
                      ],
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
                      ErrorLog.note('HIDE SUBJECT', e);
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
                // Without the link button the card opens nothing: delete here.
                if (!showLink && lesson.id.startsWith('custom_'))
                  DfIconButton(
                    svg: StudyOsSvgIcons.trashSvg,
                    small: true,
                    tooltip: tr('Видалити', 'Delete'),
                    onTap: () => _deleteCustomLesson(lesson),
                  ),
              ],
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

  /// One line of secondary text on a class card.
  Widget _cardText(String text) => Text(
    text,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(fontSize: 14, height: 1.35, color: AppTheme.text2),
  );
}
