import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import '../../core/localization/app_strings.dart';
import '../../core/utils/color_hex.dart';
import '../../core/utils/logical_date_helper.dart';
import '../../domain/models/planner_entities.dart';
import 'kpi_schedule_service.dart';
import 'settings_service.dart';
import 'tasks_storage_service.dart';
import 'ui_prefs_service.dart';
import '../../core/localization/date_names.dart';
import '../../core/utils/error_log.dart';

/// Feeds the two Android widgets: "KPI schedule" and "Day plan". The app sends
/// 14 days ahead; the widget picks the current day itself.
class AndroidWidgetService {
  static final AndroidWidgetService _instance =
      AndroidWidgetService._internal();
  factory AndroidWidgetService() => _instance;
  AndroidWidgetService._internal();

  static const MethodChannel _channel =
      MethodChannel('com.dailytracker/widget');

  static const int daysAhead = 14;

  static bool get _android => !kIsWeb && Platform.isAndroid;

  /// Formats Ukrainian month name in genitive case (e.g. 12 жовтня)
  static String formatUkrainianDate(DateTime date) =>
      '${date.day} ${DateNames.ukMonthsGen[date.month - 1]}';

  static String _dayName(DateTime d) => DateNames.weekdayLong(d.weekday);

  static String _dateText(DateTime d) => AppStrings.isEn
      ? '${d.day} ${DateNames.enMonths[d.month - 1]}'
      : formatUkrainianDate(d);

  static String _hm(String t) => t.length >= 5 ? t.substring(0, 5) : t;

  /// Week number (1 or 2) of [day], counted from today's week so it agrees
  /// with the schedule screen.
  static int weekNumberFor(DateTime day, DateTime today, int todayWeek) {
    final weeks = LogicalDateHelper.daysBetween(
            LogicalDateHelper.mondayOf(today), LogicalDateHelper.mondayOf(day)) ~/
        7;
    final odd = weeks.isOdd;
    if (!odd) return todayWeek;
    return todayWeek == 1 ? 2 : 1;
  }

  /// Classes of [day] for the widget, sorted by time. Links follow
  /// Personalization → Class links. A pair with a `dates` list happens
  /// only on those days (schedule.kpi.ua rule).
  static List<Map<String, String>> kpiItemsFor(
      List<KpiLesson> lessons, DateTime day, int week) {
    if (day.weekday == DateTime.sunday) return const [];
    final target = DateNames.kpiDayKey(day.weekday).toUpperCase();
    final dayKey = LogicalDateHelper.formatKey(day);
    final list = lessons
        .where((l) =>
            l.week == week &&
            KpiScheduleService.normalizeDayName(l.day).toUpperCase() ==
                target &&
            (l.dates.isEmpty || l.dates.contains(dayKey)))
        .toList()
      ..sort((a, b) => a.time.compareTo(b.time));
    final ui = UiPrefsService();
    return [
      for (final l in list)
        {
          'start': _hm(l.time),
          'end': _hm(l.endTime),
          'title': l.name,
          'type': l.type,
          'teacher': ui.teacherText(l.lecturer),
          'room': ui.showRoom ? (l.location ?? '').trim() : '',
          'url': (l.zoomUrl != null &&
                  l.zoomUrl!.trim().isNotEmpty &&
                  ui.lessonLinkVisible(l.id, l.type, inWidget: true))
              ? l.zoomUrl!.trim()
              : '',
        },
    ];
  }

  Timer? _debounce;
  bool _started = false;

  /// Updates the widgets soon. Calls within 0.8 s become one update (each
  /// update reads the schedule and writes both widgets).
  void requestUpdate() {
    if (!_android) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 800), () {
      unawaited(updateScheduleWidget());
    });
  }

  /// Keeps both widgets in step with the app data (Android only).
  void start() {
    if (!_android || _started) return;
    _started = true;
    void later() => requestUpdate();

    // Done marks made in the widget first, so the redraw keeps them.
    unawaited(applyWidgetDone().whenComplete(() {
      if (!_started) return;
      TasksStorageService().addListener(later);
      KpiScheduleService().addListener(later);
      SettingsService().addListener(later);
      UiPrefsService().addListener(later);
      later();
    }));
    _life = AppLifecycleListener(onResume: () {
      unawaited(applyWidgetDone().whenComplete(() {
        // A widget placed while the app was open has no data yet.
        if (_lastSent == null) later();
      }));
    });
  }

  // Held so the listener lives as long as the service.
  // ignore: unused_field
  AppLifecycleListener? _life;

  bool _running = false;
  bool _again = false;

  /// Sends the data of both widgets. Safe to call often: calls that come
  /// while one runs are merged into one more run.
  Future<bool> updateScheduleWidget({DateTime? targetDate}) async {
    if (!_android) return false;
    // Taps made in the widget go into the plan first, or this update would
    // show them undone.
    await _applyDoneRun;
    return _update(targetDate);
  }

  Future<bool> _update([DateTime? targetDate]) async {
    if (_running) {
      _again = true;
      return true;
    }
    _running = true;
    try {
      do {
        _again = false;
        await _send(targetDate);
      } while (_again);
      return true;
    } catch (e) {
      ErrorLog.note('AndroidWidgetService Error', e);
      return false;
    } finally {
      _running = false;
    }
  }

  Future<void> _send(DateTime? targetDate) async {
    final has = await _channel.invokeMethod<bool>('hasWidgets') ?? true;
    if (!has) return;
    // An unread plan would empty the widget.
    if (TasksStorageService().loadFailed) return;
    // Classes follow the calendar day (they change at 00:00).
    final today = targetDate ?? LogicalDateHelper.currentCalendarDate();
    final schedule = KpiScheduleService();
    final hasGroup =
        SettingsService().cachedSettings.groupId.trim().isNotEmpty;
    final lessons = await schedule.fetchSchedule();
    // Hydrate/refresh week parity so the cold-start widget uses the real week.
    final todayWeek = targetDate == null
        ? await schedule.fetchCurrentWeekNumber()
        : schedule.getCurrentWeekNumber(today);

    final kpiDays = <String, Object>{};
    for (var i = 0; i < daysAhead; i++) {
      final d = DateTime(today.year, today.month, today.day + i);
      kpiDays[LogicalDateHelper.formatKey(d)] = {
        'dayName': _dayName(d),
        'dateText': _dateText(d),
        'items': kpiItemsFor(lessons, d, weekNumberFor(d, today, todayWeek)),
      };
    }

    // The plan follows the logical day (it changes at the day start hour).
    final logicalToday = LogicalDateHelper.currentLogicalDate();
    final store = TasksStorageService();
    final planDays = <String, Object>{};
    for (var i = 0; i < daysAhead; i++) {
      final d = DateTime(
          logicalToday.year, logicalToday.month, logicalToday.day + i);
      final key = LogicalDateHelper.formatKey(d);
      final daySlots = [...store.slotsForDate(key)]
        ..sort((a, b) => LogicalDateHelper.compareTimes(a.startTime, b.startTime));
      planDays[key] = {
        'dayName': _dayName(d),
        'dateText': _dateText(d),
        'items': [
          for (final s in daySlots)
            {
              'start': s.startTime,
              'end': s.endTime,
              'title': s.title,
              'teacher': s.category,
              'room': '',
              'url': '',
              'done': s.isDone ? '1' : '',
              'id': s.id,
              // Own colour (ARGB) when Personalization → Colours is on.
              'color': UiPrefsService().itemColors ? slotColor(s.colorHex) : 0,
            },
        ],
      };
    }

    final args = <String, Object>{
      'kpiJson': jsonEncode(kpiDays),
      'planJson': jsonEncode(planDays),
      'dayStartMinutes': LogicalDateHelper.dayStartHour * 60 +
          LogicalDateHelper.dayStartMinute,
      'kpiEmpty': hasGroup
          ? tr('Сьогодні пар немає', 'No classes today')
          : tr('Оберіть групу в Fiveam', 'Choose your group in Fiveam'),
      'planEmpty': tr('На сьогодні планів немає', 'Nothing planned today'),
      'stale': tr('Відкрийте Fiveam, щоб оновити',
          'Open Fiveam to refresh'),
      'kpiTitle': tr('Розклад', 'Schedule'),
      'planTitle': tr('План дня', 'Day plan'),
      'kpiLecture': tr('ЛЕКЦІЯ', 'LECTURE'),
      'kpiLab': tr('ЛАБОРАТОРНА', 'LAB'),
      'kpiPractice': tr('ПРАКТИКА', 'PRACTICE'),
      'widgetOpenLink': tr('Відкрити посилання', 'Open link'),
      'widgetMarkDone': tr('Позначити виконаним', 'Mark done'),
      'widgetMarkUndone': tr('Зняти позначку', 'Mark not done'),
      'widgetNoApp': tr('Немає додатка для цього посилання',
          'No app can open this link'),
    };
    // The same data as last time: the widget already shows it. Most
    // listener calls (a synced setting, a prefs change) change nothing here.
    final sig = [for (final e in args.entries) '${e.key}=${e.value}'].join('\n');
    if (sig == _lastSent) return;
    await _channel.invokeMethod('updateWidgetData', args);
    _lastSent = sig;
  }

  /// What the last successful update sent (null after a start).
  String? _lastSent;

  /// ARGB of a slot colour "#RRGGBB" (as the plan screen reads it).
  /// Same parser as the rest of the app; 0 when [hex] is not a colour.
  static int slotColor(String hex) => colorFromHex(hex)?.toARGB32() ?? 0;

  /// Applies the marks made in the widget to the app data. One run at a time:
  /// two would apply the same taps twice and clear newer ones.
  Future<void>? _applyDoneRun;

  Future<void> applyWidgetDone() {
    final prev = _applyDoneRun ?? Future<void>.value();
    final next = prev.then((_) => _applyWidgetDoneOnce());
    _applyDoneRun = next;
    return next.whenComplete(() {
      if (identical(_applyDoneRun, next)) _applyDoneRun = null;
    });
  }

  Future<void> _applyWidgetDoneOnce() async {
    if (!_android) return;
    try {
      // Read first, clear only after the taps are saved: a crash or a
      // killed process in between keeps them for the next start.
      final raw = await _channel.invokeMethod<String>('peekPendingDone');
      final list = jsonDecode(raw ?? '[]');
      if (list is! List || list.isEmpty) return;
      // The widget changed its own copy of the plan: the next update must
      // be sent even if the app's data looks the same as last time.
      _lastSent = null;
      final store = TasksStorageService();
      await store.init(); // the slots must be loaded before they change
      // The plan did not load: no slot is found, and clearing the taps
      // below would lose them. They wait for the next start.
      if (store.loadFailed) return;
      for (final e in list) {
        if (e is! Map) continue;
        final id = '${e['id']}';
        // One copy of the list per tap: the getter copies the whole plan.
        final slots = store.allSlots;
        final i = slots.indexWhere((s) => s.id == id);
        if (i < 0) continue;
        final done = e['done'] == true;
        if (slots[i].isDone != done) {
          await store.toggleScheduleSlot(id);
        }
      }
      await _channel.invokeMethod('clearPendingDone', {'count': list.length});
      await _update();
    } catch (e) {
      ErrorLog.note('WIDGET DONE', e);
    }
  }

  /// A widget tap that opened the app: 'kpi' or 'plan', once.
  Future<String?> takeLaunchTarget() async {
    if (!_android) return null;
    try {
      return await _channel.invokeMethod<String>('takeLaunchTarget');
    } catch (_) {
      return null;
    }
  }

  /// Widget taps while the app is already open.
  void onOpenTarget(void Function(String target) handler) {
    if (!_android) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'openTarget' && call.arguments is String) {
        handler(call.arguments as String);
      }
      return null;
    });
  }
}
