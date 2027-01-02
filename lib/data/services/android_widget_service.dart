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

class AndroidWidgetService {
  static final AndroidWidgetService _instance =
      AndroidWidgetService._internal();
  factory AndroidWidgetService() => _instance;
  AndroidWidgetService._internal();

  static const MethodChannel _channel =
      MethodChannel('com.dailytracker/widget');

  static const int daysAhead = 14;

  @visibleForTesting
  static bool androidForTest = false;

  static bool get _android =>
      !kIsWeb && (Platform.isAndroid || androidForTest);

  static String formatUkrainianDate(DateTime date) =>
      '${date.day} ${DateNames.ukMonthsGen[date.month - 1]}';

  static String _dayName(DateTime d) => DateNames.weekdayLong(d.weekday);

  static String _dateText(DateTime d) => AppStrings.isEn
      ? '${d.day} ${DateNames.enMonths[d.month - 1]}'
      : formatUkrainianDate(d);

  static String _hm(String t) => t.length >= 5 ? t.substring(0, 5) : t;

  static int weekNumberFor(DateTime day, DateTime today, int todayWeek) {
    final weeks = LogicalDateHelper.daysBetween(
            LogicalDateHelper.mondayOf(today), LogicalDateHelper.mondayOf(day)) ~/
        7;
    final odd = weeks.isOdd;
    if (!odd) return todayWeek;
    return todayWeek == 1 ? 2 : 1;
  }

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

  void requestUpdate() {
    if (!_android) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 800), () {
      unawaited(updateScheduleWidget());
    });
  }

  Future<void> clearWidgetData() async {
    if (!_android) return;
    _debounce?.cancel();
    _lastSent = null;
    try {
      await _channel.invokeMethod('clearWidgetData');
    } catch (e) {
      ErrorLog.note('WIDGET CLEAR', e);
    }
    if (_running) _again = true;
  }

  void start() {
    if (!_android || _started) return;
    _started = true;
    void later() => requestUpdate();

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
        if (_lastSent == null) later();
      }));
    });
  }

  // ignore: unused_field
  AppLifecycleListener? _life;

  bool _running = false;
  bool _again = false;

  Future<bool> updateScheduleWidget({DateTime? targetDate}) async {
    if (!_android) return false;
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
    if (TasksStorageService().loadFailed) return;
    final today = targetDate ?? LogicalDateHelper.currentCalendarDate();
    final schedule = KpiScheduleService();
    final hasGroup =
        SettingsService().cachedSettings.groupId.trim().isNotEmpty;
    final lessons = await schedule.fetchSchedule();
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
      'planAllDone': tr('Усе зроблено', 'All done'),
      'stale': tr('Відкрийте Fiveam, щоб оновити',
          'Open Fiveam to refresh'),
      'kpiTitle': tr('Розклад', 'Schedule'),
      'planTitle': tr('План дня', 'Day plan'),
      'kpiLecture': tr('ЛЕКЦІЯ', 'LECTURE'),
      'kpiLab': tr('ЛАБОРАТОРНА', 'LAB'),
      'kpiPractice': tr('ПРАКТИКА', 'PRACTICE'),
      'widgetOpenLink': tr('Відкрити посилання', 'Open link'),
      'widgetMarkDone': tr('Позначити виконаним', 'Mark done'),
      'widgetNoApp': tr('Немає додатка для цього посилання',
          'No app can open this link'),
    };
    final sig = [for (final e in args.entries) '${e.key}=${e.value}'].join('\n');
    if (sig == _lastSent) return;
    await _channel.invokeMethod('updateWidgetData', args);
    _lastSent = sig;
  }

  String? _lastSent;

  static int slotColor(String hex) => colorFromHex(hex)?.toARGB32() ?? 0;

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
      final raw = await _channel.invokeMethod<String>('peekPendingDone');
      final list = jsonDecode(raw ?? '[]');
      if (list is! List || list.isEmpty) return;
      _lastSent = null;
      final store = TasksStorageService();
      await store.init();
      if (store.loadFailed) return;
      for (final e in list) {
        if (e is! Map) continue;
        final id = '${e['id']}';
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

  Future<String?> takeLaunchTarget() async {
    if (!_android) return null;
    try {
      return await _channel.invokeMethod<String>('takeLaunchTarget');
    } catch (_) {
      return null;
    }
  }

  void onOpenTarget(void Function(String target)? handler) {
    if (!_android) return;
    if (handler == null) {
      _channel.setMethodCallHandler(null);
      return;
    }
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'openTarget' && call.arguments is String) {
        handler(call.arguments as String);
      }
      return null;
    });
  }
}
