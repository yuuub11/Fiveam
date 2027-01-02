import 'ui_prefs_service.dart';
import 'dart:async';
import 'dart:io';
import 'dart:ui' show PluginUtilities;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:android_alarm_manager_plus/android_alarm_manager_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'settings_service.dart';
import '../../core/utils/logical_date_helper.dart';
import '../../core/utils/error_log.dart';

String fiveamChannelName(bool sound, bool vibrate, String lang) {
  final en = lang == 'en';
  return switch ((sound, vibrate)) {
    (true, true) =>
      en ? 'Reminders: sound and vibration' : 'Нагадування: звук і вібрація',
    (true, false) => en ? 'Reminders: sound only' : 'Нагадування: лише звук',
    (false, true) =>
      en ? 'Reminders: vibration only' : 'Нагадування: лише вібрація',
    (false, false) => en ? 'Reminders: silent' : 'Нагадування: беззвучно',
  };
}

String fiveamChannelDescription(String lang) =>
    lang == 'en' ? 'Fiveam reminders' : 'Нагадування Fiveam';

bool reminderIsLate(DateTime at, DateTime now, String? kind) {
  final tiedToTime =
      kind == NotifyKind.plan.name || kind == NotifyKind.kpiDeadlines.name;
  return now.difference(at) > Duration(hours: tiedToTime ? 2 : 12);
}

Future<NotificationDetails> fiveamNotificationDetails(
  int id, {
  SharedPreferences? prefs,
}) async {
  var sound = true;
  var vibrate = true;
  var lang = 'uk';
  try {
    final p = prefs ?? await SharedPreferences.getInstance();
    lang = p.getString('notification_language') ?? lang;
    final kind = p.getString('alarm_kind_$id');
    if (kind != null) {
      sound = p.getBool('${UiPrefsService.soundPrefix}$kind') ?? true;
      vibrate = p.getBool('${UiPrefsService.vibratePrefix}$kind') ?? true;
    }
    vibrate = vibrate && (p.getBool('notification_vibrate') ?? true);
  } catch (e) {
    ErrorLog.note('ALARM SOUND PREFS', e);
  }
  final channel = 'fiveam_s${sound ? 1 : 0}v${vibrate ? 1 : 0}';
  return NotificationDetails(
    android: AndroidNotificationDetails(
      channel,
      fiveamChannelName(sound, vibrate, lang),
      channelDescription: fiveamChannelDescription(lang),
      importance: Importance.high,
      priority: Priority.high,
      category: AndroidNotificationCategory.reminder,
      visibility: NotificationVisibility.private,
      playSound: sound,
      enableVibration: vibrate,
      autoCancel: true,
      audioAttributesUsage: AudioAttributesUsage.notification,
    ),
  );
}

Future<bool> fiveamQuietNow([DateTime? at, SharedPreferences? prefs]) async {
  try {
    final p = prefs ?? await SharedPreferences.getInstance();
    if (!(p.getBool(UiPrefsService.quietOnKey) ?? false)) return false;
    final t = at ?? DateTime.now();
    return UiPrefsService.inQuietWindow(
      t.hour * 60 + t.minute,
      p.getInt(UiPrefsService.quietFromKey) ?? 23 * 60,
      p.getInt(UiPrefsService.quietToKey) ?? 7 * 60,
    );
  } catch (_) {
    return false;
  }
}

const maxPlannedAlarms = 450;

@visibleForTesting
({bool kept, int? evicted}) reserveAlarmPlace(
    SharedPreferences prefs, int alarmId, int atMs) {
  final result = _planAlarmSlot(prefs, alarmId, atMs);
  if (!result.kept) return result;
  if (result.evicted case final int far) {
    unawaited(prefs.remove('alarm_at_$far'));
  }
  unawaited(prefs.setInt('alarm_at_$alarmId', atMs));
  return result;
}

@visibleForTesting
Future<({bool kept, int? evicted})> reserveAlarmPlaceAsync(
    SharedPreferences prefs, int alarmId, int atMs) async {
  final result = _planAlarmSlot(prefs, alarmId, atMs);
  if (!result.kept) return result;
  if (result.evicted case final int far) {
    await prefs.remove('alarm_at_$far');
  }
  await prefs.setInt('alarm_at_$alarmId', atMs);
  return result;
}

({bool kept, int? evicted}) _planAlarmSlot(
    SharedPreferences prefs, int alarmId, int atMs) {
  var planned = 0;
  int? furthest;
  var furthestAt = 0;
  for (final key in prefs.getKeys()) {
    if (!key.startsWith('alarm_at_')) continue;
    final id = int.tryParse(key.substring('alarm_at_'.length));
    final at = prefs.getInt(key);
    if (id == null || at == null) continue;
    planned++;
    if (furthest == null || at > furthestAt) {
      furthest = id;
      furthestAt = at;
    }
  }
  if (planned < maxPlannedAlarms || furthest == null) {
    return (kept: true, evicted: null);
  }
  if (atMs >= furthestAt) return (kept: false, evicted: null);
  return (kept: true, evicted: furthest);
}

String alarmWallKey(Object id) => 'alarm_wall_$id';

String _wall(DateTime at) => at.toLocal().toIso8601String();

Future<void> moveAlarmsToZone(
  SharedPreferences p, {
  required DateTime now,
  required Future<bool> Function(DateTime at, int id) plan,
  required Future<void> Function(int id) cancel,
}) async {
  for (final key in p.getKeys().toList()) {
    if (!key.startsWith('alarm_at_')) continue;
    final id = int.tryParse(key.substring('alarm_at_'.length));
    final wall = DateTime.tryParse(p.getString(alarmWallKey(id ?? '')) ?? '');
    if (id == null || wall == null) continue;
    if (wall.millisecondsSinceEpoch == p.getInt(key)) continue;
    try {
      var next = wall;
      if (!next.isAfter(now)) {
        if (!(p.getBool('alarm_is_habit_$id') ?? false)) {
          final repeat = p.getString('alarm_repeat_$id');
          if (repeat == 'weekly_goal' || repeat == 'monthly_goal') {
            final times = AlarmService.goalReminderTimes(
                now.add(const Duration(minutes: 2)));
            next = repeat == 'weekly_goal' ? times.week : times.month;
          } else {
            await cancel(id);
            continue;
          }
        } else {
          next = nextHabitReminder(wall, now,
              p.getInt('alarm_hm_$id') ?? wall.hour * 60 + wall.minute,
              days: _alarmDays(p, id));
        }
      }
      if (!await plan(next, id)) continue;
      await p.setInt(key, next.millisecondsSinceEpoch);
      await p.setString(alarmWallKey(id), _wall(next));
    } catch (e) {
      ErrorLog.note('TIME ZONE ALARM', e);
    }
  }
}

void _startBackground() {
  if (!kDebugMode) debugPrint = (String? message, {int? wrapWidth}) {};
  unawaited(ErrorLog.loadInBackground());
  PlatformDispatcher.instance.onError = (error, stack) {
    ErrorLog.record(error, stack, tag: 'BACKGROUND');
    return true;
  };
}

@pragma('vm:entry-point')
Future<void> timeZoneCallback() async {
  _startBackground();
  try {
    final p = await SharedPreferences.getInstance();
    await p.reload();
    await moveAlarmsToZone(p,
        now: DateTime.now(), plan: planAndroidAlarm, cancel: _dropAlarm);
  } finally {
    await ErrorLog.flush();
  }
}

Future<void> _dropAlarm(int id) async {
  await AndroidAlarmManager.cancel(id);
  final p = await SharedPreferences.getInstance();
  for (final k in _alarmKeys(id)) {
    await p.remove(k);
  }
}

List<String> _alarmKeys(Object id) => [
      'alarm_title_$id',
      'alarm_body_$id',
      'alarm_is_habit_$id',
      'alarm_repeat_$id',
      'alarm_at_$id',
      'alarm_hm_$id',
      'alarm_days_$id',
      'alarm_kind_$id',
      alarmWallKey(id),
    ];

bool _isGoalRepeat(String? repeat) =>
    repeat == 'weekly_goal' || repeat == 'monthly_goal';

@visibleForTesting
Future<DateTime?> rescheduleGoalAlarm(
  SharedPreferences p,
  int id, {
  required DateTime now,
  required Future<bool> Function(DateTime at, int id) plan,
}) async {
  final repeat = p.getString('alarm_repeat_$id');
  if (!_isGoalRepeat(repeat)) return null;
  final times =
      AlarmService.goalReminderTimes(now.add(const Duration(minutes: 2)));
  final next = repeat == 'weekly_goal' ? times.week : times.month;
  await p.setInt('alarm_at_$id', next.millisecondsSinceEpoch);
  await p.setString(alarmWallKey(id), _wall(next));
  var planned = false;
  for (var attempt = 0; attempt < 3 && !planned; attempt++) {
    if (attempt > 0) await Future.delayed(Duration(seconds: 2 * attempt));
    try {
      planned = await plan(next, id);
    } catch (e) {
      ErrorLog.note('GOAL REMINDER RESCHEDULE', e);
    }
  }
  return next;
}

@visibleForTesting
Future<bool> planAndroidAlarm(DateTime at, int id) =>
    AndroidAlarmManager.oneShotAt(
      at,
      id,
      alarmCallback,
      exact: false,
      allowWhileIdle: true,
      wakeup: true,
      rescheduleOnReboot: true,
      alarmClock: false,
    );

/// pragma keeps it reachable by name from the background isolate in
@pragma('vm:entry-point')
Future<void> alarmCallback(int id) async {
  _startBackground();
  final FlutterLocalNotificationsPlugin notificationsPlugin =
      FlutterLocalNotificationsPlugin();
  try {
    await notificationsPlugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ),
    );
  } catch (e) {
    ErrorLog.note('ALARM CALLBACK INIT', e);
  }

  String notificationTitle = 'Fiveam';
  String? notificationBody;
  var hasMeta = false;
  var late = false;
  SharedPreferences? prefs;

  try {
    prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final customTitle = prefs.getString('alarm_title_$id');
    final customBody = prefs.getString('alarm_body_$id');
    final notifLang = prefs.getString('notification_language') ?? 'uk';
    final plannedAt = prefs.getInt('alarm_at_$id');
    late = plannedAt != null &&
        reminderIsLate(DateTime.fromMillisecondsSinceEpoch(plannedAt),
            DateTime.now(), prefs.getString('alarm_kind_$id'));
    hasMeta = plannedAt != null ||
        (customTitle != null && customTitle.isNotEmpty);

    if (customTitle != null && customTitle.isNotEmpty) {
      notificationTitle = customTitle;
    }
    if (customBody != null && customBody.isNotEmpty) {
      notificationBody = customBody;
    } else {
      notificationBody = habitReminderBody(notifLang);
    }
  } catch (e) {
    ErrorLog.note('NOTIFICATION CALLBACK: Error reading prefs', e);
  }

  var isHabit = false;
  var isGoalRepeat = false;
  try {
    final p = prefs ?? await SharedPreferences.getInstance();
    isHabit = p.getBool('alarm_is_habit_$id') ?? false;
    final repeat = p.getString('alarm_repeat_$id');
    isGoalRepeat = _isGoalRepeat(repeat);
    if (isHabit) {
      final now = DateTime.now();
      final at = p.getInt('alarm_at_$id');
      final base = at != null ? DateTime.fromMillisecondsSinceEpoch(at) : now;
      final next = nextHabitReminder(
          base, now, p.getInt('alarm_hm_$id') ?? base.hour * 60 + base.minute,
          days: _alarmDays(p, id));
      await p.setInt('alarm_at_$id', next.millisecondsSinceEpoch);
      await p.setString(alarmWallKey(id), _wall(next));
      var planned = false;
      for (var attempt = 0; attempt < 3 && !planned; attempt++) {
        if (attempt > 0) await Future.delayed(Duration(seconds: 2 * attempt));
        try {
          planned = await planAndroidAlarm(next, id);
        } catch (e) {
          ErrorLog.note('HABIT REMINDER RESCHEDULE', e);
        }
      }
    } else if (isGoalRepeat) {
      await rescheduleGoalAlarm(
        p,
        id,
        now: DateTime.now(),
        plan: planAndroidAlarm,
      );
    }
  } catch (e) {
    ErrorLog.note('HABIT REMINDER RESCHEDULE', e);
  }

  final isRepeating = isHabit || isGoalRepeat;
  try {
    if (late || (!isRepeating && !hasMeta)) return;
    if (await fiveamQuietNow(null, prefs)) return;
    try {
      final p = prefs ?? await SharedPreferences.getInstance();
      final kind = p.getString('alarm_kind_$id');
      if (kind != null && p.getBool('ui_notify_v1_$kind') == false) return;
    } catch (e) {
      ErrorLog.note('ALARM KIND PREFS', e);
    }
    final platformDetails = await fiveamNotificationDetails(id, prefs: prefs);

    try {
      await notificationsPlugin.show(
        id: id,
        title: notificationTitle,
        body: notificationBody,
        notificationDetails: platformDetails,
        payload: 'notification_payload_$id',
      );
    } catch (e) {
      ErrorLog.note('ALARM CALLBACK SHOW', e);
    }
  } finally {
    if (!isRepeating) {
      try {
        final p = prefs ?? await SharedPreferences.getInstance();
        await Future.wait([for (final k in _alarmKeys(id)) p.remove(k)]);
      } catch (e) {
        ErrorLog.note('ALARM KEYS CLEANUP', e);
      }
      if (!kIsWeb && Platform.isAndroid) {
        try {
          await AndroidAlarmManager.cancel(id);
        } catch (e) {
          ErrorLog.note('CANCEL ALARM', e);
        }
      }
    }
    await ErrorLog.flush();
  }
}

String habitReminderBody(String lang) =>
    lang == 'en' ? 'Time for this habit' : 'Час для звички';

String deadlineReminderBody(DateTime due, DateTime at, String lang) {
  final today = LogicalDateHelper.getLogicalDate(at);
  final days = LogicalDateHelper.daysBetween(today, due);
  final en = lang == 'en';
  if (days <= 0) return en ? 'Due today' : 'Дедлайн сьогодні';
  if (days == 1) return en ? 'Due tomorrow' : 'Дедлайн завтра';
  return en ? 'Due soon' : 'Скоро дедлайн';
}

List<int> _alarmDays(SharedPreferences p, int id) => [
      for (final d in p.getStringList('alarm_days_$id') ?? const <String>[])
        if (int.tryParse(d) case final n? when n >= 1 && n <= 7) n,
    ];

List<int> reminderWeekdays(List<int> days, int hour, int minute) {
  final set = {for (final d in days) if (d >= 1 && d <= 7) d};
  if (set.isEmpty || set.length == 7) return const [];
  if (!LogicalDateHelper.isBeforeDayStart(hour, minute)) {
    return set.toList()..sort();
  }
  return [for (final d in set) d % 7 + 1]..sort();
}

DateTime nextHabitReminder(DateTime base, DateTime now, int clockMinutes,
    {List<int> days = const []}) {
  final h = clockMinutes ~/ 60, m = clockMinutes % 60;
  var next = DateTime(base.year, base.month, base.day + 1, h, m);
  while (!next.isAfter(now) ||
      (days.isNotEmpty && !days.contains(next.weekday))) {
    next = DateTime(next.year, next.month, next.day + 1, h, m);
  }
  return next;
}

DateTime firstHabitReminder(DateTime now, int clockMinutes,
    {List<int> days = const [], DateTime? from}) {
  final since = from != null && from.isAfter(now) ? from : now;
  final first = DateTime(since.year, since.month, since.day,
      clockMinutes ~/ 60, clockMinutes % 60);
  final fits = !first.isBefore(since) &&
      (days.isEmpty || days.contains(first.weekday));
  return fits
      ? first
      : nextHabitReminder(first, since, clockMinutes, days: days);
}

class AlarmService {
  static final AlarmService _instance = AlarmService._internal();
  factory AlarmService() => _instance;
  AlarmService._internal();

  final FlutterLocalNotificationsPlugin _notificationsPlugin =
      FlutterLocalNotificationsPlugin();
  final Map<int, Timer> _activeTimers = {};

  final Set<int> _plannedThisRun = {};

  final Map<int, Future<void>> _idLocks = {};

  Future<void> _serial(int alarmId, Future<void> Function() action) {
    final prev = _idLocks[alarmId] ?? Future.value();
    final next = prev.then((_) => action(), onError: (_) => action());
    _idLocks[alarmId] = next;
    return next.whenComplete(() {
      if (identical(_idLocks[alarmId], next)) _idLocks.remove(alarmId);
    });
  }

  static bool isReady = false;

  Future<void> initialize() async {
    if (kIsWeb) return;
    if (!kIsWeb && Platform.isAndroid) {
      try {
        await AndroidAlarmManager.initialize();
        final handle = PluginUtilities.getCallbackHandle(timeZoneCallback);
        if (handle != null) {
          final p = await SharedPreferences.getInstance();
          await p.setInt('tz_callback_handle', handle.toRawHandle());
        }
        unawaited(
          const MethodChannel('com.dailytracker/deep_work')
              .invokeMethod<Object?>('pruneStaleAndroidAlarms')
              .catchError((_) => null),
        );
      } catch (e) {
        ErrorLog.note('ALARM MANAGER INIT', e);
      }
    }

    const AndroidInitializationSettings androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');

    const DarwinInitializationSettings darwinSettings =
        DarwinInitializationSettings(
      requestAlertPermission: true,
      requestBadgePermission: true,
      requestSoundPermission: true,
    );

    const LinuxInitializationSettings linuxSettings =
        LinuxInitializationSettings(defaultActionName: 'Open notification');

    const InitializationSettings initSettings = InitializationSettings(
      android: androidSettings,
      iOS: darwinSettings,
      macOS: darwinSettings,
      linux: linuxSettings,
    );

    if (Platform.isWindows) {
      isReady = true;
      unawaited(pruneExpiredAlarmPrefs());
      return;
    }
    await _notificationsPlugin.initialize(
      settings: initSettings,
      onDidReceiveNotificationResponse: (NotificationResponse response) {
        final tab = tabForPayload(response.payload);
        if (tab != null) openTab.value = tab;
      },
    );
    try {
      final launch =
          await _notificationsPlugin.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp ?? false) {
        final tab = tabForPayload(launch!.notificationResponse?.payload);
        if (tab != null) openTab.value = tab;
      }
    } catch (e) {
      ErrorLog.note('NOTIFICATION LAUNCH', e);
    }

    await _createChannels();
    await pruneExpiredAlarmPrefs();
    isReady = true;
  }

  Future<int> pruneExpiredAlarmPrefs({DateTime? now}) async {
    var removed = 0;
    try {
      final prefs = await SharedPreferences.getInstance();
      final ref = now ?? DateTime.now();
      final alarmCutoffMs =
          ref.subtract(const Duration(days: 1)).millisecondsSinceEpoch;
      final kpiCutoff = ref.subtract(const Duration(days: 7));
      final keys = prefs.getKeys().toList();
      final toRemove = <String>{};
      final activeIds = <String>{};
      final expiredIds = <int>{};

      void markExpiredId(String idStr) {
        toRemove.addAll(_alarmKeys(idStr));
        final parsed = int.tryParse(idStr);
        if (parsed != null) expiredIds.add(parsed);
      }

      for (final k in keys) {
        if (k.startsWith('alarm_at_')) {
          final idStr = k.substring('alarm_at_'.length);
          if ((prefs.getBool('alarm_is_habit_$idStr') ?? false) ||
              _isGoalRepeat(prefs.getString('alarm_repeat_$idStr'))) {
            activeIds.add(idStr);
            continue;
          }
          final atMs = prefs.getInt(k);
          if (atMs == null || atMs < alarmCutoffMs) {
            markExpiredId(idStr);
          } else {
            activeIds.add(idStr);
          }
        } else if (k.startsWith('kpi_deadline_shown_')) {
          final raw = prefs.getString(k);
          final due = raw != null ? DateTime.tryParse(raw) : null;
          if (due == null || due.isBefore(kpiCutoff)) {
            toRemove.add(k);
          }
        }
      }

      const orphanPrefixes = [
        'alarm_title_',
        'alarm_body_',
        'alarm_is_habit_',
        'alarm_repeat_',
        'alarm_hm_',
        'alarm_days_',
        'alarm_kind_',
        'alarm_wall_',
      ];
      for (final k in keys) {
        for (final prefix in orphanPrefixes) {
          if (!k.startsWith(prefix)) continue;
          final idStr = k.substring(prefix.length);
          if (activeIds.contains(idStr)) break;
          if ((prefs.getBool('alarm_is_habit_$idStr') ?? false) ||
              _isGoalRepeat(prefs.getString('alarm_repeat_$idStr'))) {
            break;
          }
          markExpiredId(idStr);
          break;
        }
      }

      for (final k in toRemove) {
        if (prefs.containsKey(k)) {
          await prefs.remove(k);
          removed++;
        }
      }
      if (!kIsWeb && Platform.isAndroid && expiredIds.isNotEmpty) {
        for (final id in expiredIds) {
          try {
            await AndroidAlarmManager.cancel(id);
          } catch (e) {
            ErrorLog.note('CANCEL ALARM', e);
          }
        }
      }
    } catch (e) {
      ErrorLog.note('ALARM PRUNE', e);
    }
    return removed;
  }

  Future<void> refreshChannelNames() async {
    if (!isReady) return;
    try {
      await _createChannels();
    } catch (e) {
      ErrorLog.note('NOTIFICATION CHANNELS', e);
    }
  }

  Future<void> _createChannels() async {
    final lang = SettingsService().cachedSettings.resolvedNotificationLanguage;
    if (!kIsWeb && Platform.isAndroid) {
      final androidPlugin =
          _notificationsPlugin.resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>();
      await Future.wait([
        for (final sound in [true, false])
          for (final vibrate in [true, false])
            androidPlugin?.createNotificationChannel(
                  AndroidNotificationChannel(
                    'fiveam_s${sound ? 1 : 0}v${vibrate ? 1 : 0}',
                    fiveamChannelName(sound, vibrate, lang),
                    description: fiveamChannelDescription(lang),
                    importance: Importance.high,
                    playSound: sound,
                    enableVibration: vibrate,
                    audioAttributesUsage: AudioAttributesUsage.notification,
                  ),
                ) ??
                Future<void>.value(),
      ]);
    }
  }

  Future<void> requestPermissions() async {
    if (kIsWeb || !Platform.isAndroid) return;
    final androidPlugin =
        _notificationsPlugin.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
    try {
      await androidPlugin?.requestNotificationsPermission();
    } catch (e) {
      ErrorLog.note('NOTIFICATION PERMISSION', e);
    }
  }

  Future<bool> notificationsAllowed() async {
    if (kIsWeb || !Platform.isAndroid || !isReady) return true;
    try {
      final plugin = _notificationsPlugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      return await plugin?.areNotificationsEnabled() ?? true;
    } catch (_) {
      return true;
    }
  }

  Future<void> askNotificationsAgain() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      final plugin = _notificationsPlugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      final ok = await plugin?.requestNotificationsPermission() ?? true;
      if (ok) return;
      await const MethodChannel('com.dailytracker/deep_work')
          .invokeMethod('openNotificationSettings');
    } catch (e) {
      ErrorLog.note('NOTIFICATION PERMISSION', e);
    }
  }

  static final ValueNotifier<int?> openTab = ValueNotifier(null);

  static int? tabForPayload(String? payload) {
    const prefix = 'notification_payload_';
    if (payload == null || !payload.startsWith(prefix)) return null;
    final id = int.tryParse(payload.substring(prefix.length));
    return id == null ? null : tabForAlarmId(id);
  }

  static int tabForAlarmId(int id) {
    if (id >= habitIdBase && id < habitIdBase + deadlineIdSpan) return 2;
    if (id >= kpiTaskDeadlineIdBase &&
        id < kpiTaskDeadlineIdBase + deadlineIdSpan) {
      return 1;
    }
    return 0;
  }

  Future<void> _reserveChain = Future<void>.value();

  @visibleForTesting
  Future<({bool kept, int? evicted})> reserveAlarmPlaceSerializedForTest(
          SharedPreferences prefs, int alarmId, int atMs) =>
      _reserveSerialized(prefs, alarmId, atMs);

  Future<({bool kept, int? evicted})> _reserveSerialized(
      SharedPreferences prefs, int alarmId, int atMs) {
    final prev = _reserveChain;
    final completer = Completer<({bool kept, int? evicted})>();
    _reserveChain = prev.then((_) async {
      try {
        completer.complete(await reserveAlarmPlaceAsync(prefs, alarmId, atMs));
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  Future<void> scheduleAlarm({
    required int alarmId,
    required String title,
    required DateTime scheduledTime,
    String? body,
    bool isHabit = false,
    String? repeat,
    NotifyKind? kind,
    int? clockMinutes,
    List<int> habitDays = const [],
  }) async {
    if (kIsWeb || Platform.isWindows) return;
    await _serial(alarmId, () => _scheduleAlarmUnlocked(
          alarmId: alarmId,
          title: title,
          scheduledTime: scheduledTime,
          body: body,
          isHabit: isHabit,
          repeat: repeat,
          kind: kind,
          clockMinutes: clockMinutes,
          habitDays: habitDays,
        ));
  }

  Future<void> _scheduleAlarmUnlocked({
    required int alarmId,
    required String title,
    required DateTime scheduledTime,
    String? body,
    bool isHabit = false,
    String? repeat,
    NotifyKind? kind,
    int? clockMinutes,
    List<int> habitDays = const [],
  }) async {
    final k = kind ?? (isHabit ? NotifyKind.habits : null);
    if (k != null && !UiPrefsService().notifies(k)) {
      await _cancelAlarmUnlocked(alarmId);
      return;
    }
    if (UiPrefsService().isQuiet(scheduledTime)) {
      await _cancelAlarmUnlocked(alarmId);
      return;
    }
    if (scheduledTime.isBefore(DateTime.now())) {
      await _cancelAlarmUnlocked(alarmId);
      return;
    }

    final notifLang = SettingsService().cachedSettings.resolvedNotificationLanguage;
    final defaultBody = habitReminderBody(notifLang);
    final resolvedBody = body ?? defaultBody;

    final targetMs = scheduledTime.millisecondsSinceEpoch;

    try {
      final prefs = await SharedPreferences.getInstance();
      final existingAt = prefs.getInt('alarm_at_$alarmId');
      final existingTitle = prefs.getString('alarm_title_$alarmId');
      final existingBody = prefs.getString('alarm_body_$alarmId');
      final existingRepeat = prefs.getString('alarm_repeat_$alarmId');
      if (_plannedThisRun.contains(alarmId) &&
          existingAt == targetMs &&
          existingTitle == title &&
          existingBody == resolvedBody &&
          existingRepeat == repeat &&
          listEquals(_alarmDays(prefs, alarmId), habitDays)) {
        return;
      }

      if (existingAt == null) {
        final place = await _reserveSerialized(prefs, alarmId, targetMs);
        if (!place.kept) return;
        final evicted = place.evicted;
        if (evicted != null) await cancelAlarm(evicted);
      }

      await prefs.setString('alarm_title_$alarmId', title);
      await prefs.setString('alarm_body_$alarmId', resolvedBody);
      await prefs.setBool('alarm_is_habit_$alarmId', isHabit);
      if (repeat != null && repeat.isNotEmpty) {
        await prefs.setString('alarm_repeat_$alarmId', repeat);
      } else {
        await prefs.remove('alarm_repeat_$alarmId');
      }
      await prefs.setInt('alarm_at_$alarmId', targetMs);
      await prefs.setString(alarmWallKey(alarmId), _wall(scheduledTime));
      if (isHabit) {
        await prefs.setInt('alarm_hm_$alarmId',
            clockMinutes ?? scheduledTime.hour * 60 + scheduledTime.minute);
      }
      if (habitDays.isEmpty) {
        await prefs.remove('alarm_days_$alarmId');
      } else {
        await prefs.setStringList(
            'alarm_days_$alarmId', [for (final d in habitDays) '$d']);
      }
      if (k != null) {
        await prefs.setString('alarm_kind_$alarmId', k.name);
      } else {
        await prefs.remove('alarm_kind_$alarmId');
      }
    } catch (e) {
      ErrorLog.note('NOTIFICATION: Error saving title/body to prefs', e);
    }

    var scheduledNatively = false;
    if (!kIsWeb && Platform.isAndroid) {
      try {
        scheduledNatively = await planAndroidAlarm(scheduledTime, alarmId);
      } catch (e) {
        ErrorLog.note('ANDROID ALARM MANAGER', e);
      }
      if (scheduledNatively) {
        _plannedThisRun.add(alarmId);
      } else {
        _plannedThisRun.remove(alarmId);
      }
      if (!scheduledNatively) {
        try {
          await AndroidAlarmManager.cancel(alarmId);
        } catch (e) {
          ErrorLog.note('CANCEL ALARM', e);
        }
      }
    }

    _activeTimers[alarmId]?.cancel();
    _activeTimers.remove(alarmId);
    final delay = scheduledTime.difference(DateTime.now());
    if (!scheduledNatively && delay > Duration.zero) {
      _activeTimers[alarmId] = Timer(delay, () async {
        _activeTimers.remove(alarmId);
        try {
          await showImmediateNotification(
            alarmId: alarmId,
            title: title,
            body: resolvedBody,
          );
        } catch (e) {
          ErrorLog.note('TIMER NOTIFICATION', e);
        }
        if (isHabit) {
          await scheduleAlarm(
            alarmId: alarmId,
            title: title,
            body: body,
            scheduledTime: nextHabitReminder(
                scheduledTime,
                DateTime.now(),
                clockMinutes ??
                    scheduledTime.hour * 60 + scheduledTime.minute,
                days: habitDays),
            isHabit: true,
            kind: kind,
            clockMinutes: clockMinutes,
            habitDays: habitDays,
          );
        } else if (_isGoalRepeat(repeat)) {
          final times = goalReminderTimes(
              DateTime.now().add(const Duration(minutes: 2)));
          await scheduleAlarm(
            alarmId: alarmId,
            title: title,
            body: body,
            scheduledTime:
                repeat == 'weekly_goal' ? times.week : times.month,
            repeat: repeat,
            kind: kind,
          );
        }
      });
    }
  }

  Future<void> showImmediateNotification({
    required int alarmId,
    required String title,
    String? body,
  }) async {
    if (await fiveamQuietNow()) return;
    final platformDetails = await fiveamNotificationDetails(alarmId);

    try {
      if (kIsWeb || Platform.isWindows) return;
      await _notificationsPlugin.show(
        id: alarmId,
        title: title,
        body: body,
        notificationDetails: platformDetails,
        payload: 'notification_payload_$alarmId',
      );
    } catch (e) {
      ErrorLog.note('SHOW IMMEDIATE NOTIFICATION', e);
    }
  }

  Future<void> triggerDesktopAlarm(String taskTitle) async {
    try {
      final notifLang = SettingsService().cachedSettings.resolvedNotificationLanguage;
      final body =
          notifLang == 'en' ? 'Test notification' : 'Тестове сповіщення';
      await showImmediateNotification(
        alarmId: 999999,
        title: taskTitle,
        body: body,
      );
    } catch (e) {
      ErrorLog.note('DESKTOP NOTIFICATION', e);
    }
  }

  static const int planDeadlineIdBase = 1100000000;
  static const int kpiTaskDeadlineIdBase = 1400000000;
  static const int habitIdBase = 1700000000;
  static const int deadlineIdSpan = 300000000;

  static int habitAlarmId(int habitHash) =>
      habitIdBase + habitHash.abs() % deadlineIdSpan;

  static DateTime deadlineReminderTime(DateTime due) =>
      DateTime(due.year, due.month, due.day - 1, 10);

  static bool deadlineIsNear(DateTime due, DateTime now) {
    final today = LogicalDateHelper.getLogicalDate(now);
    return due.isAfter(now) && LogicalDateHelper.daysBetween(today, due) <= 1;
  }

  Future<void> scheduleKpiDeadlineReminder({
    required int taskId,
    required String subjectName,
    required String taskTitle,
    required DateTime dueDate,
    int idBase = planDeadlineIdBase,
  }) async {
    if (kIsWeb || Platform.isWindows) return;
    final scheduledTime = deadlineReminderTime(dueDate);
    final reminderId = idBase + (taskId.abs() % deadlineIdSpan);
    final notifLang = SettingsService().cachedSettings.resolvedNotificationLanguage;
    final deadlineBody =
        deadlineReminderBody(dueDate, scheduledTime, notifLang);
    final reminderTitle = taskTitle.trim();

    if (!UiPrefsService().notifies(NotifyKind.kpiDeadlines)) {
      await cancelAlarm(reminderId);
      return;
    }

    if (kIsWeb || Platform.isWindows) return;
    if (scheduledTime.isBefore(DateTime.now())) {
      if (deadlineIsNear(dueDate, DateTime.now())) {
        await _serial(reminderId, () async {
          final prefs = await SharedPreferences.getInstance();
          final shownKey = 'kpi_deadline_shown_$reminderId';
          final stamp = dueDate.toIso8601String();
          if (prefs.getString(shownKey) != stamp && !await fiveamQuietNow()) {
            await prefs.setString(shownKey, stamp);
            await _cancelAlarmUnlocked(reminderId);
            await prefs.setString(
                'alarm_kind_$reminderId', NotifyKind.kpiDeadlines.name);
            try {
              await showImmediateNotification(
                alarmId: reminderId,
                title: reminderTitle,
                body: deadlineReminderBody(dueDate, DateTime.now(), notifLang),
              );
            } finally {
              await prefs.remove('alarm_kind_$reminderId');
            }
            return;
          }
          await _cancelAlarmUnlocked(reminderId);
        });
        return;
      }
      await cancelAlarm(reminderId);
      return;
    }

    await scheduleAlarm(
      alarmId: reminderId,
      title: reminderTitle,
      body: deadlineBody,
      scheduledTime: scheduledTime,
      isHabit: false,
      kind: NotifyKind.kpiDeadlines,
    );
  }

  Future<void> cancelIfPlanned(int alarmId) async {
    if (kIsWeb) return;
    final prefs = await SharedPreferences.getInstance();
    if (!_idLocks.containsKey(alarmId) &&
        !_activeTimers.containsKey(alarmId) &&
        !_plannedThisRun.contains(alarmId) &&
        !_alarmKeys(alarmId).any(prefs.containsKey)) {
      return;
    }
    await cancelAlarm(alarmId);
  }

  Future<void> cancelAlarm(int alarmId) async {
    if (kIsWeb) return;
    await _serial(alarmId, () => _cancelAlarmUnlocked(alarmId));
  }

  Future<void> _cancelAlarmUnlocked(int alarmId) async {
    _plannedThisRun.remove(alarmId);
    _activeTimers[alarmId]?.cancel();
    _activeTimers.remove(alarmId);
    try {
      final prefs = await SharedPreferences.getInstance();
      await Future.wait(
          [for (final k in _alarmKeys(alarmId)) prefs.remove(k)]);
    } catch (e) {
      ErrorLog.note('ALARM KEYS CLEANUP', e);
    }
    try {
      if (Platform.isAndroid) await AndroidAlarmManager.cancel(alarmId);
      if (!Platform.isWindows) await _notificationsPlugin.cancel(id: alarmId);
    } catch (e) {
      ErrorLog.note('CANCEL ALARM', e);
    }
  }

  Future<void> cancelAllScheduledAlarms() async {
    if (kIsWeb) return;
    final ids = <int>{..._activeTimers.keys, _weeklyGoalAlarmId, _monthlyGoalAlarmId};
    try {
      final p = await SharedPreferences.getInstance();
      for (final k in p.getKeys()) {
        if (!k.startsWith('alarm_at_')) continue;
        final id = int.tryParse(k.substring('alarm_at_'.length));
        if (id != null) ids.add(id);
      }
    } catch (e) {
      ErrorLog.note('ALARM LIST', e);
    }
    await Future.wait([for (final id in ids) cancelAlarm(id)]);
  }

  Future<void> scheduleHabitReminder({
    required int habitId,
    required String habitTitle,
    required int hour,
    required int minute,
    List<int> days = const [],
    DateTime? from,
  }) async {
    final on = reminderWeekdays(days, hour, minute);
    final scheduled = firstHabitReminder(
        DateTime.now(), hour * 60 + minute, days: on, from: from);
    final alarmId = habitAlarmId(habitId);
    await scheduleAlarm(
      alarmId: alarmId,
      title: habitTitle,
      scheduledTime: scheduled,
      isHabit: true,
      clockMinutes: hour * 60 + minute,
      habitDays: on,
    );
  }

  Future<void> cancelHabitReminder(int habitId,
      {bool onlyIfPlanned = false}) {
    final id = habitAlarmId(habitId);
    return onlyIfPlanned ? cancelIfPlanned(id) : cancelAlarm(id);
  }

  static const int _monthlyGoalAlarmId = 890001;
  static const int _weeklyGoalAlarmId = 890002;

  static ({DateTime week, DateTime month}) goalReminderTimes(DateTime now) {
    var week = DateTime(now.year, now.month,
        now.day + (DateTime.sunday - now.weekday) % 7, 7, 30);
    if (!week.isAfter(now)) {
      week = DateTime(week.year, week.month, week.day + 7, 7, 30);
    }
    var month = DateTime(now.year, now.month, 1, 7, 30);
    if (!month.isAfter(now)) month = DateTime(now.year, now.month + 1, 1, 7, 30);
    return (week: week, month: month);
  }

  Future<void> scheduleGoalReminders() async {
    if (kIsWeb) return;
    final at = goalReminderTimes(DateTime.now());
    final week = at.week;
    final first = at.month;

    final en = SettingsService().cachedSettings.resolvedNotificationLanguage == 'en';
    await Future.wait([
      UiPrefsService().notifies(NotifyKind.weeklyGoal)
          ? scheduleAlarm(
              alarmId: _weeklyGoalAlarmId,
              title: en ? 'New week' : 'Новий тиждень',
              body: en ? 'Set your goal for this week' : 'Онови ціль на тиждень',
              scheduledTime: week,
              repeat: 'weekly_goal',
              kind: NotifyKind.weeklyGoal,
            )
          : cancelAlarm(_weeklyGoalAlarmId),
      UiPrefsService().notifies(NotifyKind.monthlyGoal)
          ? scheduleAlarm(
              alarmId: _monthlyGoalAlarmId,
              title: en ? 'New month' : 'Новий місяць',
              body: en ? 'Set your goal for this month' : 'Онови ціль на місяць',
              scheduledTime: first,
              repeat: 'monthly_goal',
              kind: NotifyKind.monthlyGoal,
            )
          : cancelAlarm(_monthlyGoalAlarmId),
    ]);
  }

  Future<void> scheduleSlotReminder({
    required int alarmId,
    required String title,
    required String logicalDate,
    required String startTime,
    required int leadMinutes,
  }) async {
    final d = DateTime.tryParse(logicalDate);
    final parts = startTime.split(':');
    final h = int.tryParse(parts.first);
    final m = int.tryParse(parts.length > 1 ? parts[1] : '0');
    if (d == null || h == null || m == null) return;
    final beforeDayStart = LogicalDateHelper.isBeforeDayStart(h, m);
    final start =
        DateTime(d.year, d.month, d.day + (beforeDayStart ? 1 : 0), h, m);
    final en = SettingsService().cachedSettings.resolvedNotificationLanguage == 'en';
    await scheduleAlarm(
      alarmId: alarmId,
      title: title,
      body: leadMinutes <= 0
          ? (en ? 'Starts now' : 'Починається зараз')
          : (en ? 'In $leadMinutes min' : 'Через $leadMinutes хв'),
      scheduledTime: start.subtract(Duration(minutes: leadMinutes)),
      kind: NotifyKind.plan,
    );
  }
}
