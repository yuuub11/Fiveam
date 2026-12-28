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
import '../../core/localization/app_strings.dart';
import '../../core/utils/error_log.dart';

/// Visible name of a notification channel. Android shows it in the app's
/// notification settings: four channels named just "Fiveam" could not be
/// told apart there.
String fiveamChannelName(bool sound, bool vibrate) => switch ((sound, vibrate)) {
      (true, true) => tr('Нагадування: звук і вібрація',
          'Reminders: sound and vibration'),
      (true, false) => tr('Нагадування: лише звук', 'Reminders: sound only'),
      (false, true) =>
        tr('Нагадування: лише вібрація', 'Reminders: vibration only'),
      (false, false) => tr('Нагадування: беззвучно', 'Reminders: silent'),
    };

/// Notification look for alarm [id]: sound and vibration follow the switches
/// of its kind (Settings → Notifications). Reads prefs directly, so it also
/// works in the Android background isolate.
Future<NotificationDetails> fiveamNotificationDetails(
  int id, {
  SharedPreferences? prefs,
}) async {
  var sound = true;
  var vibrate = true;
  try {
    final p = prefs ?? await SharedPreferences.getInstance();
    final kind = p.getString('alarm_kind_$id');
    if (kind != null) {
      sound = p.getBool('${UiPrefsService.soundPrefix}$kind') ?? true;
      vibrate = p.getBool('${UiPrefsService.vibratePrefix}$kind') ?? true;
    }
    // The global "Вібрація" switch in Settings also applies.
    vibrate = vibrate && (p.getBool('notification_vibrate') ?? true);
  } catch (e) {
    ErrorLog.note('ALARM SOUND PREFS', e);
  }
  // Android fixes sound/vibration per channel: one channel per combination.
  final channel = 'fiveam_s${sound ? 1 : 0}v${vibrate ? 1 : 0}';
  return NotificationDetails(
    android: AndroidNotificationDetails(
      channel,
      fiveamChannelName(sound, vibrate),
      channelDescription: tr('Нагадування Fiveam', 'Fiveam reminders'),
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

/// True inside the user's quiet hours (no notifications then).
Future<bool> fiveamQuietNow([DateTime? at, SharedPreferences? prefs]) async {
  try {
    final p = prefs ?? await SharedPreferences.getInstance();
    // Quiet hours are off until the user turns them on.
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

/// Plans one plain (inexact) reminder. allowWhileIdle: without it a phone
/// asleep at night (Doze) holds the reminder back for hours. It needs no
/// exact-alarm permission.
/// Clock time of a reminder: it stays the same in another time zone.
String alarmWallKey(Object id) => 'alarm_wall_$id';

String _wall(DateTime at) => at.toLocal().toIso8601String();

/// Moves every saved reminder to its clock time in the zone of the phone now.
/// One whose time is already over here is dropped, a daily one goes to the
/// next day.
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
          await cancel(id);
          continue;
        }
        next = nextHabitReminder(wall, now,
            p.getInt('alarm_hm_$id') ?? wall.hour * 60 + wall.minute,
            days: _alarmDays(p, id));
      }
      if (!await plan(next, id)) continue;
      await p.setInt(key, next.millisecondsSinceEpoch);
      await p.setString(alarmWallKey(id), _wall(next));
    } catch (e) {
      ErrorLog.note('TIME ZONE ALARM', e);
    }
  }
}

/// main() does not run in a background isolate: the same log rules here.
void _startBackground() {
  if (!kDebugMode) debugPrint = (String? message, {int? wrapWidth}) {};
  unawaited(ErrorLog.loadInBackground());
  PlatformDispatcher.instance.onError = (error, stack) {
    ErrorLog.record(error, stack, tag: 'BACKGROUND');
    return true;
  };
}

/// Runs in the background after a time zone change (TimeZoneReceiver.kt).
@pragma('vm:entry-point')
Future<void> timeZoneCallback() async {
  _startBackground();
  final p = await SharedPreferences.getInstance();
  await p.reload();
  await moveAlarmsToZone(p,
      now: DateTime.now(), plan: planAndroidAlarm, cancel: _dropAlarm);
}

/// Removes a reminder with its saved data.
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
      'alarm_at_$id',
      'alarm_hm_$id',
      'alarm_days_$id',
      'alarm_kind_$id',
      alarmWallKey(id),
    ];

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
      alarmClock: false, // a notification, not a full-screen alarm
    );

/// Top-level callback for AndroidAlarmManager background execution. The
/// pragma keeps it reachable by name from the background isolate in
/// release (AOT) builds.
@pragma('vm:entry-point')
// A Future (not void): the plugin keeps the background job alive until it
// completes, so the notification and the next habit day are planned before
// Android may stop the process.
Future<void> alarmCallback(int id) async {
  _startBackground();
  final FlutterLocalNotificationsPlugin notificationsPlugin =
      FlutterLocalNotificationsPlugin();
  // This background isolate has its own plugin instance: set it up.
  try {
    await notificationsPlugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ),
    );
  } catch (e) {
    ErrorLog.note('ALARM CALLBACK INIT', e);
  }

  // Retrieve title and body saved for this notification
  String notificationTitle = 'Fiveam';
  String? notificationBody;
  var hasMeta = false;
  SharedPreferences? prefs;

  try {
    prefs = await SharedPreferences.getInstance();
    // A reused background isolate keeps an old copy of the prefs: read the
    // newest titles, quiet hours and switches from disk.
    await prefs.reload();
    final customTitle = prefs.getString('alarm_title_$id');
    final customBody = prefs.getString('alarm_body_$id');
    final notifLang = prefs.getString('notification_language') ?? 'uk';
    hasMeta = (prefs.getInt('alarm_at_$id') != null) ||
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

  // Habit reminders repeat, but AlarmManager rings once: plan the next
  // one before anything else (also when quiet hours skip this one).
  var isHabit = false;
  try {
    final p = prefs ?? await SharedPreferences.getInstance();
    isHabit = p.getBool('alarm_is_habit_$id') ?? false;
    if (isHabit) {
      // Next day at the planned clock time (the alarm itself can come late
      // in Doze; calendar days keep the time on daylight-saving days).
      final now = DateTime.now();
      final at = p.getInt('alarm_at_$id');
      final base = at != null ? DateTime.fromMillisecondsSinceEpoch(at) : now;
      final next = nextHabitReminder(
          base, now, p.getInt('alarm_hm_$id') ?? base.hour * 60 + base.minute,
          days: _alarmDays(p, id));
      await p.setInt('alarm_at_$id', next.millisecondsSinceEpoch);
      await p.setString(alarmWallKey(id), _wall(next));
      // A lost link breaks the daily chain until the app is opened again,
      // so try a few times. A plain (inexact) alarm: the app asks for no
      // exact-alarm permission, a few minutes late is fine for a reminder.
      var planned = false;
      for (var attempt = 0; attempt < 3 && !planned; attempt++) {
        if (attempt > 0) await Future.delayed(Duration(seconds: 2 * attempt));
        try {
          planned = await planAndroidAlarm(next, id);
        } catch (e) {
          ErrorLog.note('HABIT REMINDER RESCHEDULE', e);
        }
      }
    }
  } catch (e) {
    ErrorLog.note('HABIT REMINDER RESCHEDULE', e);
  }

  try {
    if (!isHabit && !hasMeta) return;
    if (await fiveamQuietNow(null, prefs)) return;
    // This kind of notification was switched off after the alarm was set.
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
    // One-shot alarms never fire again: drop their metadata keys and cancel
    // the persistent plugin entry so Android never hits its 500-alarm limit.
    if (!isHabit) {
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
  }
}

/// Text of a habit reminder (a whole sentence in both languages).
String habitReminderBody(String lang) =>
    lang == 'en' ? 'Time for this habit' : 'Час для звички';

/// Text of a deadline reminder shown at [at] for a task due at [due]:
/// "today", "tomorrow" or "soon" by calendar day.
String deadlineReminderBody(DateTime due, DateTime at, String lang) {
  // UTC dates: a daylight-saving day has 23 or 25 hours.
  final days = DateTime.utc(due.year, due.month, due.day)
      .difference(DateTime.utc(at.year, at.month, at.day))
      .inDays;
  final en = lang == 'en';
  if (days <= 0) return en ? 'Due today' : 'Дедлайн сьогодні';
  if (days == 1) return en ? 'Due tomorrow' : 'Дедлайн завтра';
  return en ? 'Due soon' : 'Скоро дедлайн';
}

/// Weekdays of a saved habit reminder (1 = Mon); empty means every day.
List<int> _alarmDays(SharedPreferences p, int id) => [
      for (final d in p.getStringList('alarm_days_$id') ?? const <String>[])
        if (int.tryParse(d) case final n? when n >= 1 && n <= 7) n,
    ];

/// Calendar weekdays on which a habit planned for [days] rings at
/// [hour]:[minute]: before the day start it is the next calendar day.
/// Empty for every day.
List<int> reminderWeekdays(List<int> days, int hour, int minute) {
  final set = {for (final d in days) if (d >= 1 && d <= 7) d};
  if (set.isEmpty || set.length == 7) return const [];
  if (!LogicalDateHelper.isBeforeDayStart(hour, minute)) {
    return set.toList()..sort();
  }
  return [for (final d in set) d % 7 + 1]..sort();
}

/// The next reminder after [base] and [now], at [clockMinutes] after
/// midnight, on one of [days] (empty: any day). The set time is kept apart,
/// so a daylight-saving jump moves only one day.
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

class AlarmService {
  static final AlarmService _instance = AlarmService._internal();
  factory AlarmService() => _instance;
  AlarmService._internal();

  final FlutterLocalNotificationsPlugin _notificationsPlugin =
      FlutterLocalNotificationsPlugin();
  final Map<int, Timer> _activeTimers = {};

  /// Ids handed to AlarmManager in this run. The saved data alone is no
  /// proof: a force stop or a phone restore drops the alarms, not the data.
  final Set<int> _plannedThisRun = {};

  /// Per-id mutation queue so concurrent schedule/cancel calls cannot race.
  final Map<int, Future<void>> _idLocks = {};

  Future<void> _serial(int alarmId, Future<void> Function() action) {
    final prev = _idLocks[alarmId] ?? Future.value();
    final next = prev.catchError((_) {}).then((_) => action());
    _idLocks[alarmId] = next;
    return next.whenComplete(() {
      if (identical(_idLocks[alarmId], next)) _idLocks.remove(alarmId);
    });
  }

  /// True once [initialize] has finished (Android / Windows only). Other code
  /// checks it before scheduling, so web and tests never touch the plugins.
  static bool isReady = false;

  Future<void> initialize() async {
    if (kIsWeb) return;
    // 1. Android Alarm Manager setup
    if (!kIsWeb && Platform.isAndroid) {
      try {
        await AndroidAlarmManager.initialize();
        // For TimeZoneReceiver.kt: it runs this function without the app.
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

    // 2. Local Notifications setup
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

    // The plugin has a Windows part since v19, but the app never set it up
    // (no Windows settings), and initialize() throws without them. Windows
    // keeps its earlier behavior: no system notifications from this plugin.
    if (Platform.isWindows) {
      isReady = true;
      unawaited(pruneExpiredAlarmPrefs());
      return;
    }
    await _notificationsPlugin.initialize(
      settings: initSettings,
      // A tap opens the tab of the reminder (main.dart listens to openTab).
      onDidReceiveNotificationResponse: (NotificationResponse response) {
        final tab = tabForPayload(response.payload);
        if (tab != null) openTab.value = tab;
      },
    );
    // The app was started by a tap on a notification.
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

  /// Removes expired one-shot `alarm_*` metadata keys (> 24h past scheduled
  /// time) and old `kpi_deadline_shown_*` stamps (> 7 days past due date)
  /// so SharedPreferences stays small over 5+ years of daily use.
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
          if (prefs.getBool('alarm_is_habit_$idStr') ?? false) {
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
          if (prefs.getBool('alarm_is_habit_$idStr') ?? false) break;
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

  /// Creates the four channels, or renames them after a language change
  /// (creating a channel again with the same id updates its name).
  Future<void> refreshChannelNames() async {
    if (!isReady) return;
    try {
      await _createChannels();
    } catch (e) {
      ErrorLog.note('NOTIFICATION CHANNELS', e);
    }
  }

  Future<void> _createChannels() async {
    // 3. Create notifications channel and request permissions on Android
    if (!kIsWeb && Platform.isAndroid) {
      final androidPlugin =
          _notificationsPlugin.resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>();
      // Every channel used by fiveamNotificationDetails must exist: Android
      // silently drops a notification posted to an unknown channel.
      await Future.wait([
        for (final sound in [true, false])
          for (final vibrate in [true, false])
            androidPlugin?.createNotificationChannel(
                  AndroidNotificationChannel(
                    'fiveam_s${sound ? 1 : 0}v${vibrate ? 1 : 0}',
                    fiveamChannelName(sound, vibrate),
                    description: tr('Нагадування Fiveam', 'Fiveam reminders'),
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

  /// Asks for the notification permission (Android 13+), after the first
  /// frame: a system dialog must not hold the app start.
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

  /// Android: false when the user turned the app's notifications off, so
  /// no reminder can show. True on other platforms and on an error.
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

  /// Asks for notifications again. After two "no" answers Android shows
  /// no dialog any more, so then the app's notification settings open.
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

  /// The tab a tapped reminder asks for: 0 Plan, 1 KPI, 2 Habits. The
  /// main screen listens and switches to it.
  static final ValueNotifier<int?> openTab = ValueNotifier(null);

  /// The tab for a notification payload (`notification_payload_<id>`).
  static int? tabForPayload(String? payload) {
    const prefix = 'notification_payload_';
    if (payload == null || !payload.startsWith(prefix)) return null;
    final id = int.tryParse(payload.substring(prefix.length));
    return id == null ? null : tabForAlarmId(id);
  }

  /// Habit reminders open Habits, KPI homework deadlines open KPI, the
  /// rest (plan items, plan deadlines, goals) opens the Plan.
  static int tabForAlarmId(int id) {
    if (id >= habitIdBase && id < habitIdBase + deadlineIdSpan) return 2;
    if (id >= kpiTaskDeadlineIdBase &&
        id < kpiTaskDeadlineIdBase + deadlineIdSpan) {
      return 1;
    }
    return 0;
  }

  /// Schedules a notification for habits, daily plans, or deadlines
  Future<void> scheduleAlarm({
    required int alarmId,
    required String title,
    required DateTime scheduledTime,
    String? body,
    bool isHabit = false,
    NotifyKind? kind,
    // A habit's set clock time (minutes after midnight), see
    // nextHabitReminder.
    int? clockMinutes,
    List<int> habitDays = const [],
  }) async {
    // Web and Windows show no system notifications in this version
    // (showImmediateNotification returns there): no saved alarm data and
    // no live timers that would ring into nothing (also avoids 32-bit Web timer overflow).
    if (kIsWeb || Platform.isWindows) return;
    await _serial(alarmId, () => _scheduleAlarmUnlocked(
          alarmId: alarmId,
          title: title,
          scheduledTime: scheduledTime,
          body: body,
          isHabit: isHabit,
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
    NotifyKind? kind,
    int? clockMinutes,
    List<int> habitDays = const [],
  }) async {
    // The user turned this kind of notification off in Settings.
    final k = kind ?? (isHabit ? NotifyKind.habits : null);
    // Every "skip" also drops the old reminder with this id: an item moved
    // to a past time must not still ring at its old time.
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
    // Only habit reminders come without a text (see scheduleHabitReminder).
    final defaultBody = habitReminderBody(notifLang);
    final resolvedBody = body ?? defaultBody;

    final targetMs = scheduledTime.millisecondsSinceEpoch;

    // Save notification title and metadata (short-circuit if unchanged).
    try {
      final prefs = await SharedPreferences.getInstance();
      final existingAt = prefs.getInt('alarm_at_$alarmId');
      final existingTitle = prefs.getString('alarm_title_$alarmId');
      final existingBody = prefs.getString('alarm_body_$alarmId');
      if (_plannedThisRun.contains(alarmId) &&
          existingAt == targetMs &&
          existingTitle == title &&
          existingBody == resolvedBody &&
          listEquals(_alarmDays(prefs, alarmId), habitDays)) {
        return;
      }

      // Enforce <450 nearest-first alarm cap (Android AlarmManager limit is 500).
      if (existingAt == null) {
        final alarmEntries = <MapEntry<int, int>>[];
        for (final key in prefs.getKeys()) {
          if (!key.startsWith('alarm_at_')) continue;
          final id = int.tryParse(key.substring('alarm_at_'.length));
          final at = prefs.getInt(key);
          if (id != null && at != null) {
            alarmEntries.add(MapEntry(id, at));
          }
        }
        if (alarmEntries.length >= 450) {
          alarmEntries.sort((a, b) => a.value.compareTo(b.value));
          final furthest = alarmEntries.last;
          if (targetMs >= furthest.value) {
            return;
          }
          await cancelAlarm(furthest.key);
        }
      }

      await prefs.setString('alarm_title_$alarmId', title);
      await prefs.setString('alarm_body_$alarmId', resolvedBody);
      await prefs.setBool('alarm_is_habit_$alarmId', isHabit);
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
      // A plain (inexact) alarm: it shows a normal notification when the
      // app is closed, a few minutes late at most. No exact-alarm
      // permission is needed.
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
      // It failed: the alarm set earlier under this id would still ring
      // at its old time. Cancel it; the in-memory timer below takes over.
      if (!scheduledNatively) {
        try {
          await AndroidAlarmManager.cancel(alarmId);
        } catch (e) {
          ErrorLog.note('CANCEL ALARM', e);
        }
      }
    }

    // In-memory timer: the only way on desktop, and a fallback on Android
    // when AlarmManager failed (both at once would ring twice).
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
        // Habit reminders repeat: plan the next one.
        if (isHabit) {
          await scheduleAlarm(
            alarmId: alarmId,
            title: title,
            body: body,
            // The next planned day at the set clock time (DST-safe).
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
        }
      });
    }
  }

  /// Direct notification display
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

  /// Test notification from Settings. Shows on Android only: Windows has no
  /// system notifications in this version (Settings tells the user).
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

  /// Schedules a notification for KPI homework when 1 day is left before the deadline
  /// Id ranges: see stable_hash.dart (wide ranges, so two reminders rarely
  /// get the same id and replace each other).
  static const int planDeadlineIdBase = 1100000000;
  static const int kpiTaskDeadlineIdBase = 1400000000;
  static const int habitIdBase = 1700000000;
  static const int deadlineIdSpan = 300000000;

  /// Alarm id of a habit reminder ([habitHash] = stableHash32 of its id).
  static int habitAlarmId(int habitHash) =>
      habitIdBase + habitHash.abs() % deadlineIdSpan;

  /// 10:00 of the calendar day before the due day.
  static DateTime deadlineReminderTime(DateTime due) =>
      DateTime(due.year, due.month, due.day - 1, 10);

  /// Due today or tomorrow, not over. Calendar days: tomorrow at 23:59 can be
  /// more than 30 hours away.
  static bool deadlineIsNear(DateTime due, DateTime now) =>
      due.isAfter(now) && LogicalDateHelper.daysBetween(now, due) <= 1;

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
    // The planned reminder comes the day before; a late one says when.
    final deadlineBody =
        deadlineReminderBody(dueDate, scheduledTime, notifLang);
    final reminderTitle = taskTitle.trim();

    // The user turned KPI deadline reminders off: no late notification either.
    if (!UiPrefsService().notifies(NotifyKind.kpiDeadlines)) {
      await cancelAlarm(reminderId);
      return;
    }

    if (kIsWeb || Platform.isWindows) return;
    if (scheduledTime.isBefore(DateTime.now())) {
      // If 10:00 AM passed today, check if due tomorrow and notify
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
      // The due date moved out of the window, or was already shown: an older
      // reminder must not still ring at the old time.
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

  /// Cancel an existing alarm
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
    // Callers do not await this: a plugin error must not escape.
    try {
      if (Platform.isAndroid) await AndroidAlarmManager.cancel(alarmId);
      if (!Platform.isWindows) await _notificationsPlugin.cancel(id: alarmId);
    } catch (e) {
      ErrorLog.note('CANCEL ALARM', e);
    }
  }

  /// Full reset: cancels every alarm this app planned (the ids kept in
  /// prefs as `alarm_at_<id>`, running timers, goal reminders). Call it
  /// before the prefs are cleared: it needs those keys.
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

  /// Schedules the habit reminder on its planned [days] (1 = Mon; empty:
  /// every day), with just the habit title.
  Future<void> scheduleHabitReminder({
    required int habitId,
    required String habitTitle,
    required int hour,
    required int minute,
    List<int> days = const [],
  }) async {
    final now = DateTime.now();
    final on = reminderWeekdays(days, hour, minute);
    var scheduled = DateTime(now.year, now.month, now.day, hour, minute);
    if (scheduled.isBefore(now) ||
        (on.isNotEmpty && !on.contains(scheduled.weekday))) {
      scheduled =
          nextHabitReminder(scheduled, now, hour * 60 + minute, days: on);
    }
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

  /// Cancels scheduled reminder for a habit
  Future<void> cancelHabitReminder(int habitId) async {
    await cancelAlarm(habitAlarmId(habitId));
  }

  // Fixed ids, outside every hashed range (stable_hash.dart).
  static const int _monthlyGoalAlarmId = 890001;
  static const int _weeklyGoalAlarmId = 890002;

  /// Next reminder times after [now]: weekly goal every Sunday 07:30,
  /// monthly goal on the 1st at 07:30. Calendar arithmetic (DST-safe).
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

  /// Reminders to set the weekly goal (Sunday 07:30) and the monthly goal
  /// (1st of the month 07:30). Call on app start and after a switch change:
  /// each call plans the next one.
  Future<void> scheduleGoalReminders() async {
    if (kIsWeb) return;
    final at = goalReminderTimes(DateTime.now());
    final week = at.week;
    final first = at.month;

    final en = SettingsService().cachedSettings.resolvedNotificationLanguage == 'en';
    // Two independent alarms (different ids): planned at the same time.
    await Future.wait([
      UiPrefsService().notifies(NotifyKind.weeklyGoal)
          ? scheduleAlarm(
              alarmId: _weeklyGoalAlarmId,
              title: en ? 'New week' : 'Новий тиждень',
              body: en ? 'Set your goal for this week' : 'Онови ціль на тиждень',
              scheduledTime: week,
              kind: NotifyKind.weeklyGoal,
            )
          : cancelAlarm(_weeklyGoalAlarmId),
      UiPrefsService().notifies(NotifyKind.monthlyGoal)
          ? scheduleAlarm(
              alarmId: _monthlyGoalAlarmId,
              title: en ? 'New month' : 'Новий місяць',
              body: en ? 'Set your goal for this month' : 'Онови ціль на місяць',
              scheduledTime: first,
              kind: NotifyKind.monthlyGoal,
            )
          : cancelAlarm(_monthlyGoalAlarmId),
    ]);
  }

  /// Notification for a daily-plan item: at its start minus the lead time.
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
    // An item at 01:30 on logical day D happens on calendar day D+1
    // (the logical day starts at 05:00).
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
