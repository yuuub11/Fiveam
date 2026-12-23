import 'package:flutter/widgets.dart' show StringCharacters;
import 'dart:math';
import 'package:flutter/painting.dart' show Color;
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/localization/app_strings.dart';
import '../../core/localization/date_names.dart';
import '../../core/utils/time_format.dart';

/// How a list item is marked as done.
enum CompleteMode { tap, swipe }

/// Lists that can be completed by tap or by swipe.
enum CompleteSection { habits, plan, tasks, kpiTasks }

/// Kinds of notifications the user can turn off one by one.
enum NotifyKind { plan, habits, kpiDeadlines, weeklyGoal, monthlyGoal }

/// Analytics cards the user can reorder or hide.
const analyticsCardIds = [
  'hero', 'months', 'habits', 'metrics', 'heatmap', 'weekdays', 'plan', //
];

/// Personal UI choices kept on this device (not synced).
class UiPrefsService extends ChangeNotifier {
  static final UiPrefsService _instance = UiPrefsService._internal();
  factory UiPrefsService() => _instance;
  UiPrefsService._internal();

  static const _presetKey = 'ui_complete_preset_v1'; // tap | swipe | custom
  static const _customPrefix = 'ui_complete_mode_v1_';
  static const _weeklyGoalKey = 'ui_show_weekly_goal_v1';
  static const _monthlyGoalKey = 'ui_show_monthly_goal_v1';
  static const _notifyPrefix = 'ui_notify_v1_';
  // Read by the background notification callback too: keep names stable.
  static const soundPrefix = 'ui_sound_v1_';
  static const vibratePrefix = 'ui_vibrate_v1_';
  static const quietOnKey = 'ui_quiet_on_v1';
  static const quietFromKey = 'ui_quiet_from_v1';
  static const quietToKey = 'ui_quiet_to_v1';
  static const _tabOrderKey = 'ui_tab_order_v1';
  static const _hiddenTabsKey = 'ui_hidden_tabs_v1';
  static const _tabAccentPrefix = 'ui_tab_accent_v1_';
  static const _weekSundayKey = 'ui_week_sunday_v1';
  static const _dateNumericKey = 'ui_date_numeric_v1';
  static const _dayGoalKey = 'ui_day_goal_pct_v1';
  static const _fieldDefaultsV2Key = 'ui_field_defaults_v2';
  static const _durationKey = 'ui_default_duration_v1';
  static const _taskSortKey = 'ui_task_sort_v1';
  static const _cardsOrderKey = 'ui_analytics_order_v1';
  static const _cardsHiddenKey = 'ui_analytics_hidden_v1';
  static const _showStreaksKey = 'ui_show_streaks_v1';
  static const _streakMinKey = 'ui_streak_min_v1';
  static const _habitTintKey = 'ui_habit_tint_v1';
  static const _animationsKey = 'ui_animations_v1';
  static const _lessonLinksKey = 'ui_lesson_links_v1';
  static const _hiddenFieldsKey = 'ui_form_hidden_fields_v1';
  static const _calInPlanKey = 'ui_calendar_in_plan_v1';
  static const _calAllDayKey = 'ui_calendar_all_day_in_plan_v1';
  static const _showTeacherKey = 'ui_show_teacher_v1';
  static const _hiddenTeachersKey = 'ui_hidden_teachers_v1';
  static const _showRoomKey = 'ui_show_room_v1';
  static const _itemColorsKey = 'ui_item_colors_v1';

  /// Own colours of habits and plan items. On at first; when off,
  /// everything uses the theme accent. The calendar screen always shows
  /// event colours.
  bool itemColors = true;

  Future<void> setItemColors(bool v) =>
      _set(() => itemColors = v, (p) => p.setBool(_itemColorsKey, v));

  /// A colour from [palette] that [used] does not have yet (random among
  /// them); any palette colour when all are taken.
  static Color pickFreeColor(List<Color> palette, Iterable<Color> used,
      [Random? rnd]) {
    final r = rnd ?? Random();
    final taken = used.map((c) => c.toARGB32()).toSet();
    final free = palette.where((c) => !taken.contains(c.toARGB32())).toList();
    final pool = free.isEmpty ? palette : free;
    return pool[r.nextInt(pool.length)];
  }

  /// Events of the connected calendar shown in the day plan.
  bool calendarInPlan = true;
  bool calendarAllDayInPlan = true;

  /// Teacher name and room of a class (app schedule and widget).
  bool showTeacher = true;
  bool showRoom = true;

  Future<void> setCalendarInPlan(bool v) => _set(
      () => calendarInPlan = v, (p) => p.setBool(_calInPlanKey, v));
  Future<void> setCalendarAllDayInPlan(bool v) => _set(
      () => calendarAllDayInPlan = v, (p) => p.setBool(_calAllDayKey, v));
  Future<void> setShowTeacher(bool v) =>
      _set(() => showTeacher = v, (p) => p.setBool(_showTeacherKey, v));
  Future<void> setShowRoom(bool v) =>
      _set(() => showRoom = v, (p) => p.setBool(_showRoomKey, v));

  /// Teacher names the user hid (Personalization → KPI → Class view). The
  /// pairs stay in the schedule; only these names are not shown.
  Set<String> hiddenTeachers = {};

  bool teacherShown(String name) => !hiddenTeachers.contains(name.trim());

  Future<void> setTeacherShown(String name, bool shown) => _set(() {
        final n = name.trim();
        shown ? hiddenTeachers.remove(n) : hiddenTeachers.add(n);
      }, (p) => p.setStringList(_hiddenTeachersKey, hiddenTeachers.toList()));

  /// Teacher text of a pair for display: '' when names are off; hidden
  /// names removed from subgroup pairs ("A / B").
  String teacherText(String? lecturer) {
    if (!showTeacher) return '';
    return [
      for (final n in (lecturer ?? '').split(' / '))
        if (n.trim().isNotEmpty && teacherShown(n)) n.trim()
    ].join(' / ');
  }

  /// Optional fields of the add forms (Personalization → Add forms).
  /// Title and time are always there.
  static const formFields = <String, List<String>>{
    'plan': [
      'end', 'repeat', 'category', 'description', 'guests', 'location',
      'reminders', 'color',
    ],
    'calendar': [
      'allday', 'end', 'repeat', 'description', 'guests', 'location',
      'reminders', 'color',
    ],
    'voice': ['description', 'duration', 'category', 'deadline'],
    // Edit forms (an existing item). A hidden field keeps its value: it is
    // not cleared and not sent to Google Calendar as empty.
    'plan_edit': [
      'end', 'repeat', 'category', 'description', 'guests', 'location',
      'reminders', 'color',
    ],
    'calendar_edit': [
      'allday', 'end', 'repeat', 'description', 'guests', 'location',
      'reminders', 'color',
    ],
  };

  /// "form:field" entries the user switched off.
  Set<String> _hiddenFields = {};

  bool fieldOn(String form, String field) =>
      !_hiddenFields.contains('$form:$field');

  Future<void> setFieldOn(String form, String field, bool on) {
    final key = '$form:$field';
    if (!(formFields[form]?.contains(field) ?? false)) return Future.value();
    return _set(() {
      on ? _hiddenFields.remove(key) : _hiddenFields.add(key);
    }, (p) => p.setStringList(_hiddenFieldsKey, _hiddenFields.toList()));
  }
  static const _textScaleKey = 'ui_text_scale_v1';
  static const _doneSoundKey = 'ui_done_sound_v1';
  static const _swipeHapticKey = 'ui_swipe_haptic_v1';
  static const _gridColorKey = 'ui_grid_color_v1';
  static const _navLabelsKey = 'ui_nav_labels_v1';
  static const _kpiNameKey = 'ui_kpi_tab_name_v1';
  static const _planViewKey = 'ui_plan_view_v1';
  /// Per-device: cloud sync skips it.
  static const appIconKey = 'ui_app_icon_v1';

  SharedPreferences? _prefs;
  String preset = 'swipe';
  final Map<CompleteSection, CompleteMode> _custom = {
    for (final s in CompleteSection.values) s: CompleteMode.swipe,
  };
  bool showWeeklyGoal = true;
  bool showMonthlyGoal = true;
  final Map<NotifyKind, bool> _notify = {
    for (final k in NotifyKind.values) k: true
  };
  final Map<NotifyKind, bool> _sound = {
    for (final k in NotifyKind.values) k: true
  };
  final Map<NotifyKind, bool> _vibrate = {
    for (final k in NotifyKind.values) k: true
  };

  bool quietOn = false; // off by default; the window is 23:00-07:00
  int quietFrom = 23 * 60; // minutes after midnight
  int quietTo = 7 * 60;

  /// Tab indexes in shell order: 0 Plan, 1 KPI, 2 Habits, 3 Deep Work, 4 Analytics.
  List<int> tabOrder = [0, 1, 2, 3, 4];
  Set<int> hiddenTabs = {};
  final Map<int, String> _tabAccent = {};

  bool weekStartsSunday = false;
  bool numericDates = false;
  int dayGoalPercent = 80;
  int defaultDuration = 60;
  String taskSort = 'deadline'; // deadline | priority | created
  List<String> analyticsOrder = [...analyticsCardIds];
  Set<String> analyticsHidden = {};
  bool showStreaks = true;
  int streakMin = 0; // 0 = always (also 0-day streaks)
  bool habitTint = true; // swipe mode: habit card takes the habit colour
  String animations = 'full'; // full | reduced | off
  /// Which class links show, and where (app only or app + widget):
  /// all_everywhere | all_app | lecture_everywhere | lecture_app | off.
  /// "lecture" = lectures and the user's own (custom) classes.
  String lessonLinks = 'all_everywhere';
  static const lessonLinkModes = [
    'all_everywhere',
    'all_app',
    'lecture_everywhere',
    'lecture_app',
    'off',
  ];
  /// Text sizes of the slider, small to large.
  static const textSizes = [0.9, 0.95, 1.0, 1.05, 1.1, 1.15, 1.2];
  double textScale = 1.0; // one of [textSizes]
  String doneSound = 'off'; // off | click | bell
  String swipeHaptic = 'off'; // off | light | strong
  String gridColor = 'habit'; // habit | accent
  String navLabels = 'full'; // full | icons
  String kpiTabName = ''; // empty = "КПІ"
  String planView = 'list'; // list | hours
  String appIcon = 'dark'; // dark | light | accent

  Future<void> init() async {
    final p = _prefs = await SharedPreferences.getInstance();
    // Typed reads that never throw: a value of another type (an import or
    // a cloud copy from another version) counts as missing, not a crash at
    // every start.
    final sp = _TypedPrefs(p);
    preset = sp.getString(_presetKey) ?? 'swipe';
    for (final s in CompleteSection.values) {
      // Back to the default first: after a reset (prefs cleared) an old
      // per-section mode must not stay in memory.
      final v = sp.getString('$_customPrefix${s.name}');
      _custom[s] = v == 'tap' ? CompleteMode.tap : CompleteMode.swipe;
    }
    showWeeklyGoal = sp.getBool(_weeklyGoalKey) ?? true;
    showMonthlyGoal = sp.getBool(_monthlyGoalKey) ?? true;
    for (final k in NotifyKind.values) {
      _notify[k] = sp.getBool('$_notifyPrefix${k.name}') ?? true;
      _sound[k] = sp.getBool('$soundPrefix${k.name}') ?? true;
      _vibrate[k] = sp.getBool('$vibratePrefix${k.name}') ?? true;
    }
    quietOn = sp.getBool(quietOnKey) ?? false;
    quietFrom = (sp.getInt(quietFromKey) ?? 23 * 60).clamp(0, 1439);
    quietTo = (sp.getInt(quietToKey) ?? 7 * 60).clamp(0, 1439);
    final order = sp
        .getStringList(_tabOrderKey)
        ?.map(int.tryParse)
        .whereType<int>()
        .toList();
    tabOrder = (order != null &&
            order.toSet().length == 5 &&
            order.every((i) => i >= 0 && i < 5))
        ? order
        : [0, 1, 2, 3, 4];
    hiddenTabs = (sp.getStringList(_hiddenTabsKey) ?? const [])
        .map(int.tryParse)
        .whereType<int>()
        .where((i) => i > 0 && i < 5) // Plan (0) is always shown
        .toSet();
    _tabAccent.clear();
    for (var i = 0; i < 5; i++) {
      final a = sp.getString('$_tabAccentPrefix$i');
      if (a != null && a.isNotEmpty) _tabAccent[i] = a;
    }
    weekStartsSunday = sp.getBool(_weekSundayKey) ?? false;
    numericDates = sp.getBool(_dateNumericKey) ?? false;
    dayGoalPercent = (sp.getInt(_dayGoalKey) ?? 80).clamp(10, 100);
    defaultDuration = (sp.getInt(_durationKey) ?? 60).clamp(5, 480);
    taskSort = sp.getString(_taskSortKey) ?? 'deadline';
    final cards = sp.getStringList(_cardsOrderKey);
    analyticsOrder =
        (cards != null && cards.toSet().containsAll(analyticsCardIds))
            ? cards.where(analyticsCardIds.contains).toList()
            : [...analyticsCardIds];
    analyticsHidden = (sp.getStringList(_cardsHiddenKey) ?? const [])
        .where(analyticsCardIds.contains)
        .toSet();
    showStreaks = sp.getBool(_showStreaksKey) ?? true;
    habitTint = sp.getBool(_habitTintKey) ?? true;
    streakMin = (sp.getInt(_streakMinKey) ?? 0).clamp(0, 365);
    animations = sp.getString(_animationsKey) ?? 'full';
    calendarInPlan = sp.getBool(_calInPlanKey) ?? true;
    calendarAllDayInPlan = sp.getBool(_calAllDayKey) ?? true;
    showTeacher = sp.getBool(_showTeacherKey) ?? true;
    showRoom = sp.getBool(_showRoomKey) ?? true;
    hiddenTeachers = (sp.getStringList(_hiddenTeachersKey) ?? const [])
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet();
    itemColors = sp.getBool(_itemColorsKey) ?? true;
    // Off at first: guests with Meet, and location, in the plan and
    // calendar forms, for adding and editing.
    const offAtFirst = [
      'plan:guests', 'plan:location',
      'plan_edit:guests', 'plan_edit:location',
      'calendar:guests', 'calendar:location',
      'calendar_edit:guests', 'calendar_edit:location',
    ];
    final storedFields = sp.getStringList(_hiddenFieldsKey);
    _hiddenFields = (storedFields ?? offAtFirst).toSet();
    // Once: users from before the edit forms existed get the new defaults.
    if (!(sp.getBool(_fieldDefaultsV2Key) ?? false)) {
      if (storedFields != null) {
        _hiddenFields.addAll(offAtFirst.where((f) => f.contains('_edit:') ||
            f.startsWith('calendar:')));
        await p.setStringList(_hiddenFieldsKey, _hiddenFields.toList());
      }
      // Written once, not at every start.
      await p.setBool(_fieldDefaultsV2Key, true);
    }
    final ll = sp.getString(_lessonLinksKey);
    lessonLinks = lessonLinkModes.contains(ll) ? ll! : 'all_everywhere';
    // Read as a number: an import or another platform can store 1 as int,
    // and getDouble would throw on it at every start.
    final rawTs = p.get(_textScaleKey);
    final ts = rawTs is num ? rawTs.toDouble() : 1.0;
    textScale = textSizes.contains(ts) ? ts : 1.0;
    doneSound = sp.getString(_doneSoundKey) ?? 'off';
    swipeHaptic = sp.getString(_swipeHapticKey) ?? 'off';
    gridColor = sp.getString(_gridColorKey) ?? 'habit';
    navLabels = sp.getString(_navLabelsKey) ?? 'full';
    kpiTabName = (sp.getString(_kpiNameKey) ?? '').trim();
    planView = sp.getString(_planViewKey) ?? 'list';
    appIcon = sp.getString(appIconKey) ?? 'dark';
    applyAnimations();
    notifyListeners();
  }

  // ---------------------------------------------------------------- reads

  CompleteMode modeFor(CompleteSection s) => switch (preset) {
        'tap' => CompleteMode.tap,
        'swipe' => CompleteMode.swipe,
        _ => _custom[s]!,
      };

  CompleteMode customMode(CompleteSection s) => _custom[s]!;
  bool swipes(CompleteSection s) => modeFor(s) == CompleteMode.swipe;
  bool notifies(NotifyKind k) => _notify[k] ?? true;
  bool sound(NotifyKind k) => _sound[k] ?? true;
  bool vibrate(NotifyKind k) => _vibrate[k] ?? true;
  String? tabAccent(int tab) => _tabAccent[tab];

  /// Tabs shown in the navigation, in the user's order.
  List<int> get visibleTabs =>
      tabOrder.where((i) => i == 0 || !hiddenTabs.contains(i)).toList();

  /// Weekday indexes (0 = Monday) in calendar column order.
  List<int> get weekOrder => weekStartsSunday
      ? const [6, 0, 1, 2, 3, 4, 5]
      : const [0, 1, 2, 3, 4, 5, 6];

  /// Empty cells before day 1 in a month grid that starts on [first].
  int weekLead(DateTime first) =>
      weekStartsSunday ? first.weekday % 7 : first.weekday - 1;

  /// Analytics cards to show, in the user's order.
  List<String> get visibleCards =>
      analyticsOrder.where((c) => !analyticsHidden.contains(c)).toList();

  /// Is [minuteOfDay] inside the quiet hours (window may cross midnight)?
  static bool inQuietWindow(int minuteOfDay, int from, int to) {
    if (from == to) return false;
    return from < to
        ? minuteOfDay >= from && minuteOfDay < to
        : minuteOfDay >= from || minuteOfDay < to;
  }

  bool isQuiet(DateTime t) =>
      quietOn && inQuietWindow(t.hour * 60 + t.minute, quietFrom, quietTo);

  /// Global speed of every animation (Flutter time dilation).
  void applyAnimations() {
    timeDilation = switch (animations) {
      'reduced' => 0.55,
      'off' => 0.05,
      _ => 1.0,
    };
  }

  // ---------------------------------------------------------------- writes

  Future<void> _set(void Function() change,
      Future<void> Function(SharedPreferences p) save) async {
    change();
    // A change made before init() finished must still be saved.
    final p = _prefs ??= await SharedPreferences.getInstance();
    await save(p);
    notifyListeners();
  }

  Future<void> setPreset(String v) =>
      _set(() => preset = v, (p) => p.setString(_presetKey, v));
  Future<void> setCustomMode(CompleteSection s, CompleteMode m) => _set(
      () => _custom[s] = m,
      (p) => p.setString('$_customPrefix${s.name}', m.name));
  Future<void> setShowWeeklyGoal(bool v) =>
      _set(() => showWeeklyGoal = v, (p) => p.setBool(_weeklyGoalKey, v));
  Future<void> setShowMonthlyGoal(bool v) =>
      _set(() => showMonthlyGoal = v, (p) => p.setBool(_monthlyGoalKey, v));
  Future<void> setNotify(NotifyKind k, bool v) => _set(
      () => _notify[k] = v, (p) => p.setBool('$_notifyPrefix${k.name}', v));
  Future<void> setSound(NotifyKind k, bool v) =>
      _set(() => _sound[k] = v, (p) => p.setBool('$soundPrefix${k.name}', v));
  Future<void> setVibrate(NotifyKind k, bool v) => _set(
      () => _vibrate[k] = v, (p) => p.setBool('$vibratePrefix${k.name}', v));
  Future<void> setQuiet({bool? on, int? from, int? to}) => _set(() {
        quietOn = on ?? quietOn;
        // Minutes of the day: 0..1439.
        quietFrom = (from ?? quietFrom).clamp(0, 1439);
        quietTo = (to ?? quietTo).clamp(0, 1439);
      }, (p) => Future.wait([
            p.setBool(quietOnKey, quietOn),
            p.setInt(quietFromKey, quietFrom),
            p.setInt(quietToKey, quietTo),
          ]));
  Future<void> setTabOrder(List<int> order) => _set(() => tabOrder = [...order],
      (p) => p.setStringList(_tabOrderKey, order.map((e) => '$e').toList()));
  Future<void> setTabHidden(int tab, bool hidden) => _set(() {
        if (tab == 0) return; // Plan stays
        hidden ? hiddenTabs.add(tab) : hiddenTabs.remove(tab);
      },
          (p) => p.setStringList(
              _hiddenTabsKey, hiddenTabs.map((e) => '$e').toList()));
  Future<void> setTabAccent(int tab, String? accentId) => _set(() {
        accentId == null ? _tabAccent.remove(tab) : _tabAccent[tab] = accentId;
      },
          (p) => accentId == null
              ? p.remove('$_tabAccentPrefix$tab')
              : p.setString('$_tabAccentPrefix$tab', accentId));
  Future<void> setWeekStartsSunday(bool v) =>
      _set(() => weekStartsSunday = v, (p) => p.setBool(_weekSundayKey, v));
  Future<void> setNumericDates(bool v) =>
      _set(() => numericDates = v, (p) => p.setBool(_dateNumericKey, v));
  Future<void> setDayGoalPercent(int v) => _set(
      () => dayGoalPercent = v.clamp(10, 100),
      (p) => p.setInt(_dayGoalKey, dayGoalPercent));
  Future<void> setDefaultDuration(int v) => _set(
      () => defaultDuration = v.clamp(5, 480),
      (p) => p.setInt(_durationKey, defaultDuration));
  Future<void> setTaskSort(String v) =>
      _set(() => taskSort = v, (p) => p.setString(_taskSortKey, v));
  Future<void> setAnalyticsOrder(List<String> order) => _set(
      () => analyticsOrder = [...order],
      (p) => p.setStringList(_cardsOrderKey, order));
  Future<void> setAnalyticsHidden(String card, bool hidden) => _set(
      () => hidden ? analyticsHidden.add(card) : analyticsHidden.remove(card),
      (p) => p.setStringList(_cardsHiddenKey, analyticsHidden.toList()));
  Future<void> setHabitTint(bool v) =>
      _set(() => habitTint = v, (p) => p.setBool(_habitTintKey, v));

  Future<void> setShowStreaks(bool v) =>
      _set(() => showStreaks = v, (p) => p.setBool(_showStreaksKey, v));
  Future<void> setStreakMin(int v) => _set(() => streakMin = v.clamp(0, 365),
      (p) => p.setInt(_streakMinKey, streakMin));
  Future<void> setAnimations(String v) => _set(() {
        animations = v;
        applyAnimations();
      }, (p) => p.setString(_animationsKey, v));
  Future<void> setLessonLinks(String v) {
    if (!lessonLinkModes.contains(v)) return Future.value();
    return _set(() => lessonLinks = v, (p) => p.setString(_lessonLinksKey, v));
  }

  /// Whether the link of a class is shown [inWidget] or in the app.
  bool lessonLinkVisible(String lessonId, String type,
      {bool inWidget = false}) {
    if (lessonLinks == 'off') return false;
    if (inWidget && lessonLinks.endsWith('_app')) return false;
    if (lessonLinks.startsWith('lecture')) {
      return lessonId.startsWith('custom_') ||
          type.toLowerCase().contains('лек') ||
          type.toLowerCase().contains('lec');
    }
    return true;
  }
  Future<void> setTextScale(double v) {
    // Only the sizes the screen offers (as init() reads them).
    if (!textSizes.contains(v)) return Future.value();
    return _set(() => textScale = v, (p) => p.setDouble(_textScaleKey, v));
  }
  Future<void> setDoneSound(String v) =>
      _set(() => doneSound = v, (p) => p.setString(_doneSoundKey, v));
  Future<void> setSwipeHaptic(String v) =>
      _set(() => swipeHaptic = v, (p) => p.setString(_swipeHapticKey, v));
  Future<void> setGridColor(String v) =>
      _set(() => gridColor = v, (p) => p.setString(_gridColorKey, v));
  Future<void> setNavLabels(String v) =>
      _set(() => navLabels = v, (p) => p.setString(_navLabelsKey, v));
  Future<void> setKpiTabName(String v) {
    // 14 characters as the user sees them: an emoji is not cut in half.
    final t = v.trim();
    final name = t.characters.length > 14 ? t.characters.take(14).toString() : t;
    return _set(() => kpiTabName = name, (p) => p.setString(_kpiNameKey, name));
  }

  Future<void> setPlanView(String v) =>
      _set(() => planView = v, (p) => p.setString(_planViewKey, v));
  Future<void> setAppIcon(String v) =>
      _set(() => appIcon = v, (p) => p.setString(appIconKey, v));

  // ---------------------------------------------------------------- export

  /// Every personal choice as JSON (to copy to another device).
  String exportJson() {
    final p = _prefs;
    if (p == null) return '{}';
    final out = <String, Object?>{};
    // The app icon is per device (cloud sync skips it too).
    for (final k in p
        .getKeys()
        .where((k) => k.startsWith('ui_') && k != appIconKey)) {
      out[k] = p.get(k);
    }
    return const JsonEncoder.withIndent('  ')
        .convert({'fiveam_settings': 1, 'values': out});
  }

  /// Applies JSON from [exportJson]. Returns the number of values or -1.
  Future<int> importJson(String raw) async {
    final p = _prefs;
    if (p == null || raw.length > 262144) return -1;
    try {
      final data = jsonDecode(raw);
      if (data is! Map ||
          data['fiveam_settings'] != 1 ||
          data['values'] is! Map) {
        return -1;
      }
      var n = 0;
      final writes = <Future<bool>>[];
      for (final e in (data['values'] as Map).entries) {
        final k = e.key.toString();
        var v = e.value;
        if (!k.startsWith('ui_') || k == appIconKey) continue;
        // A value of another type than the stored one would make init()
        // throw at every start: skip it (a whole number may fill a double).
        final cur = p.get(k);
        if (k == _textScaleKey && v is num) v = v.toDouble();
        if (cur is double && v is int) v = v.toDouble();
        if (cur != null && cur.runtimeType != v.runtimeType &&
            !(cur is List && v is List)) {
          continue;
        }
        if (v is bool) {
          if (cur != v) writes.add(p.setBool(k, v));
        } else if (v is int) {
          if (cur != v) writes.add(p.setInt(k, v));
        } else if (v is double) {
          if (cur != v) writes.add(p.setDouble(k, v));
        } else if (v is String) {
          if (cur != v) writes.add(p.setString(k, v));
        } else if (v is List) {
          final nextList = v.map((x) => '$x').toList();
          if (cur is! List || !listEquals(cur.cast<String>(), nextList)) {
            writes.add(p.setStringList(k, nextList));
          }
        } else {
          continue;
        }
        n++;
      }
      // A setting missing in the source was reset there: reset it here too.
      // The app icon and the migration flag belong to this device.
      final incoming = (data['values'] as Map).map((k, v) => MapEntry('$k', v));
      for (final k in p.getKeys().toList()) {
        if (!k.startsWith('ui_') || k == appIconKey || k == _fieldDefaultsV2Key) {
          continue;
        }
        if (!incoming.containsKey(k) || incoming[k] == null) {
          writes.add(p.remove(k));
        }
      }
      if (writes.isNotEmpty) await Future.wait(writes);
      await init();
      return n;
    } catch (_) {
      return -1;
    }
  }
}

/// "12 лист." or "12.11", by the user's date format.
String formatShortDate(DateTime d, {bool? numeric}) {
  if (numeric ?? UiPrefsService().numericDates) {
    return '${pad2(d.day)}.${pad2(d.month)}';
  }
  const uk = DateNames.ukMonthsAbbr;
  const en = DateNames.enMonthsShort;
  return tr('${d.day} ${uk[d.month - 1]}', '${en[d.month - 1]} ${d.day}');
}

/// Reads of SharedPreferences that give null for a value of another type.
class _TypedPrefs {
  const _TypedPrefs(this.p);
  final SharedPreferences p;
  bool? getBool(String k) => p.get(k) is bool ? p.get(k) as bool : null;
  int? getInt(String k) => p.get(k) is int ? p.get(k) as int : null;
  String? getString(String k) => p.get(k) is String ? p.get(k) as String : null;
  List<String>? getStringList(String k) {
    final v = p.get(k);
    return v is List ? v.map((e) => '$e').toList() : null;
  }
}
