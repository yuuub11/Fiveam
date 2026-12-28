import 'dart:math' as math;
import 'domain/models/google_calendar_event_item.dart';
import 'dart:async';
import 'dart:ui' show AppExitResponse;
import 'data/services/android_widget_service.dart';
import 'data/services/ui_prefs_service.dart';
import 'data/services/app_icon_service.dart';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
// window_manager 0.7 legacy API (finds the app window also while it is
// hidden or inactive); a no-op stand-in on web. See app_window.dart.
// ignore_for_file: deprecated_member_use
import 'core/platform/app_window.dart';
import 'core/theme/app_text_scaler.dart';
import 'core/platform/html_lang.dart';
import 'core/utils/pending_saves.dart';
import 'core/utils/window_fit.dart';

import 'core/config/app_config.dart';
import 'core/localization/app_strings.dart';
import 'core/theme/app_theme.dart';

import 'domain/models/planner_entities.dart';
import 'data/services/alarm_service.dart';
import 'data/services/deep_work_service.dart';
import 'data/services/showcase_data_seeder.dart';
import 'data/services/sync_service.dart';
import 'data/services/cloud_kv_service.dart';
import 'data/services/update_service.dart';
import 'data/services/auto_backup_service.dart';
import 'data/services/voice_recordings.dart';
import 'data/services/settings_service.dart';
import 'data/services/subject_tasks_service.dart';
import 'data/services/kpi_schedule_service.dart';

import 'presentation/widgets/fiveam_logo.dart';
import 'presentation/screens/welcome_screen.dart';
import 'presentation/screens/sign_in_gate.dart';
import 'data/services/feedback_service.dart';
import 'presentation/widgets/feedback_panel.dart';
import 'presentation/widgets/update_dialog.dart';
import 'presentation/widgets/df_ui.dart';
import 'presentation/screens/daily_tasks_screen.dart';
import 'presentation/screens/kpi_hub_screen.dart';
import 'presentation/screens/habits_screen.dart';
import 'presentation/screens/deep_work_screen.dart';
import 'presentation/screens/settings_screen.dart';
import 'presentation/screens/statistics_screen.dart';
import 'presentation/widgets/voice_command_sheet.dart';
import 'presentation/widgets/category_picker.dart';
import 'data/services/external_calendar_service.dart';
import 'data/services/parsed_voice_item.dart';
import 'data/services/google_calendar_service.dart';
import 'presentation/widgets/study_os_svg_icons.dart';
import 'presentation/widgets/app_toast.dart';
import 'data/db/record_store.dart';
import 'data/services/habits_storage_service.dart';
import 'data/services/tasks_storage_service.dart';
import 'core/utils/logical_date_helper.dart';
import 'core/utils/time_format.dart';
import 'core/utils/color_hex.dart';
import 'core/utils/server_clock.dart';
import 'core/utils/error_log.dart';
import 'data/services/corrupt_copy.dart';

/// Done when the alarm service has started (or failed to). It starts in
/// the background, after the first frame is on its way.
Future<void> _alarmsStarted = Future<void>.value();

/// When the start restored an automatic backup after a damaged database.
DateTime? _restoredBackupAt;

/// Starts [job] without waiting; its error goes to the log with [name].
void background(String name, Future<Object?> job) => unawaited(
    job.then<void>((_) {}, onError: (Object e, StackTrace st) {
      ErrorLog.note(name, e, st);
    }));

/// The font is no package: its license is added to the license page by hand.
Stream<LicenseEntry> fontLicense() async* {
  yield LicenseEntryWithLineBreaks(
      ['Geist'], await rootBundle.loadString('assets/fonts/OFL.txt'));
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(fontLicense);
  SyncService.register();
  // Release builds write nothing to the system log: logs held voice
  // transcripts, AI replies and API responses that other tools (adb,
  // crash reporters) can read.
  if (!kDebugMode) debugPrint = (String? message, {int? wrapWidth}) {};

  // Errors are kept (type and place only, see ErrorLog), also in release
  // builds where debugPrint writes nothing. A bug report adds them.
  unawaited(ErrorLog.load());
  final flutterDefault = FlutterError.onError;
  FlutterError.onError = (FlutterErrorDetails details) {
    ErrorLog.record(details.exception, details.stack);
    if (kDebugMode) flutterDefault?.call(details);
  };
  PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
    ErrorLog.record(error, stack);
    debugPrint('[UNCAUGHT] $error');
    return true;
  };
  // Debug: Flutter's red error box, so a broken widget is seen while
  // building. Release: a small grey note in its place, not an empty gap
  // that hides the problem.
  if (!kDebugMode) {
    ErrorWidget.builder = (FlutterErrorDetails details) => Container(
          padding: const EdgeInsets.all(8),
          alignment: Alignment.center,
          child: Text(
            tr('Не вдалося показати цей блок', 'This part could not be shown'),
            textDirection: TextDirection.ltr,
            style: const TextStyle(fontSize: 12, color: Color(0xFF8A8A8A)),
          ),
        );
  }

  // Start Supabase local client init and independent stores in parallel with
  // SettingsService so SQLite open + prefs reads overlap with Keystore/DPAPI.
  final supabaseReady = _initSupabase();
  Future<void> guarded(String name, Future<void> job) =>
      job.catchError((Object e) => ErrorLog.note('STORAGE INIT $name', e));

  final independentStores = Future.wait([
    () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        // On the web the sign-in screen is the first one.
        if (!kIsWeb || !AppConfig.hasSupabaseConfig) {
          await WelcomeGate.prepare(prefs);
        }
        if (!prefs.containsKey(SettingsService.cleanSlateKey)) {
          await prefs.setBool(SettingsService.cleanSlateKey, true);
        }
      } catch (e) {
        ErrorLog.note('CLEAN SLATE INIT', e);
      }
    }(),
    guarded('kpi tasks', SubjectTasksService().init()),
    guarded('kpi schedule', KpiScheduleService().init()),
    guarded('ui prefs', UiPrefsService().init()),
    guarded('category icons', ItemCategories.loadIcons()),
    guarded('server clock', ServerClock.load()),
    guarded('update block', UpdateService().loadBlock()),
  ]);

  // Load settings first so dayStartHour, groupCode, theme, and language are ready
  // for window setup and Habits/Tasks logical-day init.
  try {
    await SettingsService().getSettings();
  } catch (e) {
    ErrorLog.note('SETTINGS INIT', e);
  }

  // The Windows window does not use the stores: it starts here and finishes
  // beside the store reads below, using the loaded settings.
  final windowReady = _setUpWindow();

  try {
    await Future.wait([
      independentStores,
      guarded('habits', HabitsStorageService().init()),
      guarded('tasks', TasksStorageService().init()),
    ]);
    // The database file was damaged and an empty one took its place (the
    // damaged file is kept aside): the newest automatic backup goes back
    // before the category cleanup so user categories are preserved.
    if (RecordStore.damagedDatabaseReplaced.value) {
      try {
        _restoredBackupAt = await AutoBackupService().restoreNewest();
      } catch (e) {
        ErrorLog.note('AUTO BACKUP RESTORE', e);
      }
    }
    // Only on full lists: after a failed read the lists are empty, and the
    // one-time cleanup would remove categories that are still in use.
    if (!HabitsStorageService().loadFailed &&
        !TasksStorageService().loadFailed) {
      await ItemCategories.removePresetLeftovers(
        inUseBuilder: () => {
          for (final h in HabitsStorageService().allHabits) h.category,
          for (final s in TasksStorageService().allSlots) s.category,
          for (final t in TasksStorageService().allTasks) t.category,
        },
      );
    }
    // Demo data (group МА-62, sample items) is for screenshots in debug
    // builds only; a real new user starts with an empty app.
    if (kDebugMode) await ShowcaseDataSeeder.seedIfEmpty();
  } catch (e) {
    ErrorLog.note('STORAGE INIT', e);
  }

  // Android: the launcher is the source of truth for the icon (the saved
  // choice can differ after a reinstall or a cleared cache). Runs while
  // the alarms start below.
  final iconCheck = (!kIsWeb && Platform.isAndroid)
      ? AppIconService().current().then((real) async {
          if (real != null && real != UiPrefsService().appIcon) {
            await UiPrefsService().setAppIcon(real);
          }
        }).catchError((Object e) => ErrorLog.note('APP ICON', e))
      : Future<void>.value();


  // Alarms, the icon check and the Supabase client do not depend on each
  // other: they start together. Each has its own catch, so one failure does
  // not stop the others.
  Future<void> initAlarms() async {
    if (kIsWeb) return;
    try {
      final alarmService = AlarmService();
      await alarmService.initialize();
      // Plans the next weekly / monthly goal reminder.
      unawaited(alarmService.scheduleGoalReminders().catchError(
          (Object e) => ErrorLog.note('GOAL REMINDERS', e)));
      // Once: alarms move to stable, then wide ids, in this order. In the
      // background: the first frame does not wait.
      unawaited(() async {
        await _moveAlarmsToStableIds();
        await _moveKpiTaskDeadlineIds();
        await _moveAlarmsToWideIds();
        // Deadlines and plan items: planned at every start (tasks may have
        // come from another device, and the 14-day horizon moved on while
        // the app was closed).
        await SubjectTasksService().resyncAlarms();
        TasksStorageService().resyncAlarms();
        HabitsStorageService().resyncReminders();
      }().catchError((Object e, StackTrace st) {
        ErrorLog.record(e, st);
        debugPrint('[ALARM MIGRATION ERROR] $e');
      }));
    } catch (e) {
      ErrorLog.note('ALARM INIT', e);
    }
  }

  // The first frame waits only for the Supabase client (a local read). Alarms
  // start in the background.
  _alarmsStarted = initAlarms();
  unawaited(iconCheck);
  await windowReady;
  // Windows: the window/taskbar icon follows Personalization → App icon
  // (the default dark one is built into the exe). The window must exist.
  if (!kIsWeb && Platform.isWindows && UiPrefsService().appIcon != 'dark') {
    background('APP ICON', AppIconService().apply(UiPrefsService().appIcon));
  }
  await supabaseReady;

  runApp(const DailyTrackerApp());

  // Permission dialogs after the first frame and after the alarm service.
  if (!kIsWeb) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      background('PERMISSIONS',
          _alarmsStarted
              .then((_) => WelcomeGate.finished())
              .then((_) => AlarmService().requestPermissions()));
    });
  }

  // Cloud sync and the calendar load after the first frame: the app does
  // not wait for the network to start.
  if (kIsWeb) {
    Timer? extReloadDebounce;
    RecordStore.externalChanges.addListener(() {
      extReloadDebounce?.cancel();
      extReloadDebounce = Timer(const Duration(milliseconds: 150), () {
        background('RELOAD', TasksStorageService().reloadFromStorage());
        background('RELOAD', HabitsStorageService().reloadFromStorage());
        background('RELOAD', SubjectTasksService().init());
        CloudKvService.deepWorkChanged.value++;
      });
    });
  }
  if (AppConfig.hasSupabaseConfig) {
    unawaited(SyncService()
        .initialize(
          supabaseUrl: AppConfig.supabaseUrl,
          anonKey: AppConfig.supabaseAnonKey,
        )
        .catchError((Object e) {
      ErrorLog.note('SYNC INIT', e);
      return false;
    }));
  }
  if (ExternalCalendarService().source != CalendarSource.none) {
    background(
        'CALENDAR MONTH',
        ExternalCalendarService()
            .ensureMonth(LogicalDateHelper.currentLogicalDate()));
  }
  // Habit events whose Google delete failed last time.
  background('CALENDAR TAGS', GoogleCalendarService().retryPendingTagDeletes());
  background('CALENDAR OUTBOX', TasksStorageService().flushCalendarOutbox());
  // A weekly automatic backup + deferred SQLite compaction, after start settles.
  background('MAINTENANCE', Future<void>.delayed(const Duration(seconds: 20), () async {
    await RecordStore.runDeferredMaintenance();
    await AutoBackupService().maybeBackup();
    await SyncService.pruneAccountBackup();
    await pruneCorruptCopies();
  }));
}

/// Desktop (Windows) window: size, title, and show when ready. Runs before
/// runApp; it does not touch the stores, so main() runs it beside them.
Future<void> _setUpWindow() async {
  // Desktop (Windows) Window initialization
  if (!kIsWeb && Platform.isWindows) {
    // Like every other start step: a window-plugin error must not stop the
    // app before runApp (the window still shows on the first frame).
    try {
      await windowManager.ensureInitialized();
      final groupCode = SettingsService().cachedSettings.groupCode;
      // A small or zoomed screen (1366x768 at 125%) has less room than
      // 1100x780: the window then starts smaller, so it is not cut.
      final displays = WidgetsBinding.instance.platformDispatcher.displays;
      final screen = displays.isEmpty
          ? Size.zero
          : displays.first.size / displays.first.devicePixelRatio;
      final startSize = fitWindowSize(const Size(1100, 780), screen);
      final windowOptions = WindowOptions(
        size: startSize,
        // Narrow windows get the phone layout (snapped to a screen side).
        minimumSize: fitMinimumSize(const Size(380, 600), startSize),
        center: true,
        backgroundColor: Colors.transparent,
        skipTaskbar: false,
        title: groupCode.isEmpty ? 'Fiveam' : 'Fiveam ($groupCode)',
      );
      unawaited(windowManager.waitUntilReadyToShow(windowOptions, () async {
        await windowManager.show();
        await windowManager.focus();
      }));
    } catch (e) {
      ErrorLog.note('WINDOW INIT', e);
    }
  }
}

/// The Supabase client (local session only) before the first frame, so
/// sign-in state is known at once. Server checks run in the background.
Future<void> _initSupabase() async {
  if (!AppConfig.hasSupabaseConfig) return;
  try {
    await SyncService.initSupabaseClient(
        AppConfig.supabaseUrl, AppConfig.supabaseAnonKey);
  } catch (e) {
    ErrorLog.note('SUPABASE INIT', e);
  }
}

/// One-time move of habit reminders and KPI deadline alarms from ids made
/// with String.hashCode (not promised to stay the same between versions)
/// to stable ids. Runs after the stores and the alarm service are ready.
Future<void> _moveAlarmsToStableIds() async {
  const flag = 'alarm_ids_stable_v1';
  final p = await SharedPreferences.getInstance();
  if (p.getBool(flag) ?? false) return;
  if (!AlarmService.isReady) return;
  final alarms = AlarmService();
  final habits = HabitsStorageService();
  final tasks = TasksStorageService();
  for (final h in habits.allHabits) {
    await alarms.cancelHabitReminder(h.id.hashCode);
  }
  for (final t in tasks.allTasks) {
    await alarms.cancelAlarm(800000 + (t.id.hashCode.abs() % 90000));
  }
  habits.resyncReminders();
  tasks.resyncAlarms();
  await p.setBool(flag, true);
}

/// Once: KPI deadline reminders move to their own id range. Plan reminders are
/// planned again: one may have had the same id.
Future<void> _moveKpiTaskDeadlineIds() async {
  const flag = 'kpi_task_deadline_ids_v2';
  final p = await SharedPreferences.getInstance();
  if (p.getBool(flag) ?? false) return;
  if (!AlarmService.isReady) return;
  final alarms = AlarmService();
  for (final t in SubjectTasksService().allTasks) {
    await alarms
        .cancelAlarm(SubjectTasksService.legacyDeadlineReminderId(t.id));
  }
  TasksStorageService().resyncAlarms();
  await p.setBool(flag, true);
}

/// One-time: every alarm moves to the wide id ranges (stable_hash.dart).
/// The old alarms are cancelled by the ids saved with them (alarm_at_*),
/// then every reminder is planned again with its new id.
Future<void> _moveAlarmsToWideIds() async {
  const flag = 'alarm_ids_wide_v3';
  final p = await SharedPreferences.getInstance();
  if (p.getBool(flag) ?? false) return;
  if (!AlarmService.isReady) return;
  await AlarmService().cancelAllScheduledAlarms();
  TasksStorageService().resyncAlarms();
  HabitsStorageService().resyncReminders();
  await SubjectTasksService().resyncAlarms();
  await AlarmService().scheduleGoalReminders();
  await p.setBool(flag, true);
}

class DailyTrackerApp extends StatefulWidget {
  const DailyTrackerApp({super.key});

  @override
  State<DailyTrackerApp> createState() => _DailyTrackerAppState();
}

class _DailyTrackerAppState extends State<DailyTrackerApp>
    with WidgetsBindingObserver {
  String _themeSig = '';
  String _langSig = '';
  final GlobalKey<DfThemeFadeState> _themeFade = GlobalKey<DfThemeFadeState>();

  @override
  void initState() {
    super.initState();
    _themeSig = '${AppTheme.resolvedPaletteId}/${AppTheme.effectiveAccentId}';
    _paletteSig = AppTheme.resolvedPaletteId;
    _langSig = SettingsService().cachedSettings.language;
    setHtmlLang(_langSig);
    unawaited(_rememberLaunchTheme());
    // Recordings a crash left in the temp folder.
    unawaited(VoiceRecordings.cleanOld());
    WidgetsBinding.instance.addObserver(this);
    SettingsService().addListener(_onSettingsUpdate);
    AppTheme.accentOverride.addListener(_onSettingsUpdate);
    // The app can stay open past the day start (05:00): habit "done today"
    // and streaks must move to the new day without a restart.
    _startDayTimer();
    RecordStore.saveFailures.addListener(_onSaveFailure);
    SettingsService.secretsNotKept.addListener(_onSecretsNotKept);
    SyncService().cloudLimit.addListener(_onCloudLimit);
    if (RecordStore.damagedDatabaseReplaced.value) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _tellDamagedDb());
    }
    if (RecordStore.saveFailures.value > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _onSaveFailure());
    }
    if (SettingsService.secretsNotKept.value) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _onSecretsNotKept());
    }
  }

  /// The database was damaged at start: say what came back.
  void _tellDamagedDb() {
    final ctx = AppToast.rootScaffoldMessengerKey.currentContext;
    if (ctx == null) return;
    final at = _restoredBackupAt;
    if (at != null) {
      final day = LogicalDateHelper.formatKey(at.toLocal());
      AppToast.show(
          ctx,
          tr('Файл даних на пристрої був пошкоджений. Дані відновлено з автоматичної копії від $day.',
              'The data file on this device was damaged. Your data is restored from the automatic backup of $day.'));
    } else {
      AppToast.showError(
          ctx,
          tr('Файл даних на пристрої був пошкоджений, а автоматичної копії немає. Якщо ви ввійшли в акаунт, дані повернуться з хмари.',
              'The data file on this device was damaged and there is no automatic backup. If you are signed in, your data comes back from the cloud.'));
    }
  }

  /// The cloud stopped taking data from this account: say it once per
  /// reason (the data stays on the device).
  String? _toldCloudLimit;

  void _onCloudLimit() {
    final why = SyncService().cloudLimit.value;
    if (why == null || why == _toldCloudLimit) return;
    _toldCloudLimit = why;
    final ctx = AppToast.rootScaffoldMessengerKey.currentContext;
    if (ctx == null) return;
    AppToast.showError(
      ctx,
      switch (why) {
        'blocked' => tr(
            'Хмара для цього акаунта недоступна. Дані лишаються на пристрої.',
            'The cloud is not available for this account. Data stays on this device.'),
        'full' => tr(
            'Хмару заповнено. Нові зміни лишаються на пристрої.',
            'The cloud is full. New changes stay on this device.'),
        'day' => tr(
            'Забагато нових даних за сьогодні. Решта піде в хмару завтра.',
            'Too much new data today. The rest goes to the cloud tomorrow.'),
        _ => tr(
            'Хмара тимчасово не приймає нові дані. Вони лишаються на пристрої.',
            'The cloud does not take new data for now. It stays on this device.'),
      },
    );
  }

  /// Android 13+: the next start screen takes the palette's dark or light
  /// color (null with "auto": it follows the system, as the app does).
  /// Windows: the title bar follows the palette.
  Future<void> _rememberLaunchTheme() async {
    if (!kIsWeb && Platform.isWindows) {
      try {
        await const MethodChannel('com.dailytracker/window')
            .invokeMethod('setFrame', {
          'dark': AppTheme.isDark,
          'caption': AppTheme.bg.toARGB32() & 0xFFFFFF,
          'text': AppTheme.text.toARGB32() & 0xFFFFFF,
        });
      } catch (e) {
        ErrorLog.note('TITLE BAR', e);
      }
      return;
    }
    if (kIsWeb || !Platform.isAndroid) return;
    final dark = AppTheme.paletteId == 'auto' ? null : AppTheme.isDark;
    try {
      await const MethodChannel('com.dailytracker/deep_work')
          .invokeMethod('setLaunchDark', {'dark': dark});
    } catch (e) {
      ErrorLog.note('LAUNCH THEME', e);
    }
  }

  /// A warning before the first frame has no place yet: it waits for it.
  void _afterFrame(VoidCallback tell) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ready = AppToast.rootScaffoldMessengerKey.currentContext != null;
        if (mounted && ready) tell();
      });

  DateTime? _lastSaveWarning;

  /// A list could not be saved (full disk, storage error): tell the user,
  /// at most once a minute, instead of losing the change without a word.
  /// The key store failed: sign-in and API keys live only until a restart.
  void _onSecretsNotKept() {
    if (!SettingsService.secretsNotKept.value) return;
    final ctx = AppToast.rootScaffoldMessengerKey.currentContext;
    if (ctx == null) return _afterFrame(_onSecretsNotKept);
    AppToast.showError(
        ctx,
        tr('Сховище ключів не працює. Вхід і API ключі не збережуться після перезапуску.',
            'The key store does not work. Sign-in and API keys will not be kept after a restart.'));
  }

  void _onSaveFailure() {
    final now = DateTime.now();
    final last = _lastSaveWarning;
    if (last != null && now.difference(last) < const Duration(minutes: 1)) {
      return;
    }
    final ctx = AppToast.rootScaffoldMessengerKey.currentContext;
    if (ctx == null) return _afterFrame(_onSaveFailure);
    _lastSaveWarning = now;
    AppToast.showError(
        ctx,
        tr('Не вдалося зберегти зміни на пристрої. Перевірте вільне місце.',
            'Could not save changes on this device. Check the free space.'));
  }

  /// The logical day of the last check: a new day (05:00) also clears the
  /// tasks done on earlier days and redraws the home-screen widgets.
  String _lastDay =
      LogicalDateHelper.formatKey(LogicalDateHelper.currentLogicalDate());

  /// The calendar day of the last check: classes change at 00:00.
  String _lastCalendarDay =
      LogicalDateHelper.formatKey(LogicalDateHelper.currentCalendarDate());

  void _onTick() {
    _checkTimeZone();
    unawaited(HabitsStorageService().refreshForNewDay());
    final calendarDay =
        LogicalDateHelper.formatKey(LogicalDateHelper.currentCalendarDate());
    if (calendarDay != _lastCalendarDay) {
      _lastCalendarDay = calendarDay;
      // The schedule screen and the widget listen to the service.
      KpiScheduleService().calendarDayChanged();
    }
    final day =
        LogicalDateHelper.formatKey(LogicalDateHelper.currentLogicalDate());
    if (day == _lastDay) return;
    _lastDay = day;
    unawaited(TasksStorageService().startNewDay());
    AndroidWidgetService().requestUpdate();
    // Reminders are planned 14 days ahead: a new day brings the next one in.
    TasksStorageService().resyncAlarms();
    unawaited(SubjectTasksService().resyncAlarms());
  }

  /// The time zone of the last check. Reminders follow local time: after a
  /// trip to another zone they are planned again for the new local time.
  Duration _lastZone = DateTime.now().timeZoneOffset;

  void _checkTimeZone() {
    final zone = DateTime.now().timeZoneOffset;
    if (zone == _lastZone) return;
    // Not ready yet: the next tick checks again.
    if (!kIsWeb && !AlarmService.isReady) return;
    _lastZone = zone;
    _resyncAllReminders();
  }

  void _resyncAllReminders() {
    TasksStorageService().resyncAlarms();
    HabitsStorageService().resyncReminders();
    unawaited(SubjectTasksService().resyncAlarms());
    unawaited(AlarmService().scheduleGoalReminders());
  }

  /// Calendar sync on: the calendar reminds of plan items and the app's
  /// own plan notifications go away; off: they come back.
  bool _calendarSync = SettingsService().cachedSettings.isCalendarSyncEnabled;

  /// The notification language at the last check.
  String _notifyLangSig =
      SettingsService().cachedSettings.resolvedNotificationLanguage;

  Timer? _dayTimer;

  void _startDayTimer() {
    _dayTimer?.cancel();
    _dayTimer = Timer.periodic(const Duration(minutes: 1), (_) => _onTick());
  }

  DateTime? _lastUpdateCheckAt;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _startDayTimer();
      // The minute timer does not run in the background: this call catches
      // up on a day change, a time zone change and the widget.
      _onTick();
      unawaited(TasksStorageService().flushCalendarOutbox());
      final now = DateTime.now();
      if (_lastUpdateCheckAt == null ||
          now.difference(_lastUpdateCheckAt!) >= const Duration(hours: 6)) {
        _lastUpdateCheckAt = now;
        unawaited(UpdateService().check().then<void>((_) {}, onError: (_) {}));
      }
    } else if (state == AppLifecycleState.hidden) {
      // A hidden browser tab or a minimized window never gets "paused".
      unawaited(PendingSaves.flushAll());
    } else if (state == AppLifecycleState.paused) {
      // Hidden app: no wake-up every minute. _onTick runs on resume.
      _dayTimer?.cancel();
      _dayTimer = null;
      // Flush pending saves before checkpointing so WAL changes land in the DB file.
      unawaited(PendingSaves.flushAll().then((_) => RecordStore.checkpoint()));
    }
  }

  /// The Windows window is closing (close button, Alt+F4, the installer):
  /// saves waiting in a timer are written first, 3 s at most.
  @override
  Future<AppExitResponse> didRequestAppExit() async {
    await PendingSaves.flushAll();
    return AppExitResponse.exit;
  }

  @override
  void didChangePlatformBrightness() {
    if (AppTheme.paletteId == 'auto') _onSettingsUpdate();
  }

  /// Colors are read from static getters, so a theme change must rebuild
  /// every element (state is kept; nothing is recreated).
  void _rebuildAll() {
    void visit(Element e) {
      e.markNeedsBuild();
      e.visitChildren(visit);
    }

    (context as Element).visitChildren(visit);
  }

  @override
  void dispose() {
    _dayTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    SettingsService().removeListener(_onSettingsUpdate);
    AppTheme.accentOverride.removeListener(_onSettingsUpdate);
    RecordStore.saveFailures.removeListener(_onSaveFailure);
    SettingsService.secretsNotKept.removeListener(_onSecretsNotKept);
    SyncService().cloudLimit.removeListener(_onCloudLimit);
    super.dispose();
  }

  String? _paletteSig;

  /// Day start the screens were last built with (Settings → day start).
  String _dayStartSig =
      '${LogicalDateHelper.dayStartHour}:${LogicalDateHelper.dayStartMinute}';

  /// The window title set last (Windows): set again only when it changes.
  String? _windowTitle;

  void _onSettingsUpdate() {
    final calendarSync = SettingsService().cachedSettings.isCalendarSyncEnabled;
    if (calendarSync != _calendarSync) {
      _calendarSync = calendarSync;
      TasksStorageService().resyncAlarms();
    }
    // A new language (of the app or of notifications): planned
    // notifications, channel names and the home-screen widget follow it.
    final notifyLang =
        SettingsService().cachedSettings.resolvedNotificationLanguage;
    if (notifyLang != _notifyLangSig) {
      _notifyLangSig = notifyLang;
      if (AlarmService.isReady) {
        unawaited(AlarmService().refreshChannelNames());
        _resyncAllReminders();
        AndroidWidgetService().requestUpdate();
      }
    }
    // A new day start moves "today": every screen reads it in build, and
    // the habit streaks are made for the logical day. Nothing told them.
    final dayStart =
        '${LogicalDateHelper.dayStartHour}:${LogicalDateHelper.dayStartMinute}';
    if (dayStart != _dayStartSig) {
      _dayStartSig = dayStart;
      unawaited(HabitsStorageService().refreshForNewDay());
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _rebuildAll();
      });
    }
    final sig = '${AppTheme.resolvedPaletteId}/${AppTheme.effectiveAccentId}';
    final lang = SettingsService().cachedSettings.language;
    setHtmlLang(lang);
    if (sig != _themeSig) {
      _themeSig = sig;
      _langSig = lang;
      unawaited(_rememberLaunchTheme());
      // The cross-fade snapshot (a copy of the whole window) only for a new
      // palette. A tab with its own accent changes the accent on every tab
      // switch: a snapshot each time was too slow.
      final palette = AppTheme.resolvedPaletteId;
      if (palette != _paletteSig) {
        _paletteSig = palette;
        _themeFade.currentState?.capture();
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _rebuildAll();
      });
    } else if (lang != _langSig) {
      // Text comes from tr() in build methods; const widgets are not rebuilt
      // on their own, so a language change rebuilds every element.
      _langSig = lang;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _rebuildAll();
      });
    }
    if (!kIsWeb && Platform.isWindows) {
      // Same title as at startup: keep the group code in it.
      final group = SettingsService().cachedSettings.groupCode;
      final title = group.isEmpty ? 'Fiveam' : 'Fiveam ($group)';
      if (title != _windowTitle) {
        _windowTitle = title;
        windowManager.setTitle(title);
      }
    }
    if (mounted) setState(() {});
  }

  static const Map<String, String> _settingsRoutes = {
    'settings_kpi_group': 'kpi_group',
    'settings_zoom': 'zoom',
    'settings_theme': 'theme',
    'settings_language': 'language',
    'settings_ai': 'ai',
    'settings_barriers': 'barriers',
    'settings_alarms': 'alarms',
    'settings_time': 'time',
    'settings_sync': 'sync',
    'settings_archived_habits': 'archived_habits',
    'settings_backup': 'backup',
  };

  late final Widget _home = _resolveInitialHome();

  Widget _resolveInitialHome() {
    final uri = Uri.base;
    final screenParam = uri.queryParameters['screen'];
    if (screenParam == null) return const MainNavigationShell();
    final settingsWindow = _settingsRoutes[screenParam];
    if (settingsWindow != null) {
      return SettingsScreen(initialWindow: settingsWindow);
    }
    return switch (screenParam) {
      'plan_schedule' =>
        const MainNavigationShell(initialIndex: 0, initialPlanMode: 0),
      'plan_tasks' =>
        const MainNavigationShell(initialIndex: 0, initialPlanMode: 1),
      'kpi_schedule' =>
        const MainNavigationShell(initialIndex: 1, initialKpiSubTab: 0),
      'kpi_tasks' =>
        const MainNavigationShell(initialIndex: 1, initialKpiSubTab: 1),
      'habits' => const MainNavigationShell(initialIndex: 2),
      'deep_work' => const MainNavigationShell(initialIndex: 3),
      'analytics' => const MainNavigationShell(initialIndex: 4),
      'settings_hub' || 'settings' =>
        SettingsScreen(initialWindow: uri.queryParameters['window']),
      'google_dialog' => const SettingsScreen(
          initialWindow: 'sync', autoOpenGoogleDialog: true),
      _ => const MainNavigationShell(),
    };
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Fiveam',
      // Android: the open tab comes back after the system killed the app.
      restorationScopeId: 'app',
      scaffoldMessengerKey: AppToast.rootScaffoldMessengerKey,
      debugShowCheckedModeBanner: false,
      // Copy / Paste menus, dialogs and screen readers in the app language.
      locale: Locale(AppStrings.isEn ? 'en' : 'uk'),
      supportedLocales: const [Locale('uk'), Locale('en')],
      localizationsDelegates: const [
        ...GlobalMaterialLocalizations.delegates,
      ],
      // Mouse and trackpad drag-scroll on Windows and web.
      scrollBehavior: const DfScrollBehavior(),
      theme: AppTheme.darkTheme,
      // No theme animation: each frame of it rebuilt the whole app.
      themeAnimationDuration: Duration.zero,
      // Text size from Personalization, on top of the system setting.
      builder: (context, child) => ListenableBuilder(
        listenable: UiPrefsService(),
        builder: (context, _) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: AppTextScaler(MediaQuery.textScalerOf(context),
                UiPrefsService().textScale),
            // "Animations: off" in the app counts as reduced motion too, so
            // every AppMotion.of(...) animation goes at once.
            disableAnimations: MediaQuery.disableAnimationsOf(context) ||
                UiPrefsService().animations == 'off',
          ),
          child: DfThemeFade(
              key: _themeFade, child: child ?? const SizedBox.shrink()),
        ),
      ),
      // Web: the app opens only after Google sign-in.
      home: SignInGate(
        enabled: kIsWeb && AppConfig.hasSupabaseConfig,
        child: WelcomeGate(child: _home),
      ),
    );
  }
}

class MainNavigationShell extends StatefulWidget {
  final int initialIndex;
  final int initialPlanMode;
  final int initialKpiSubTab;

  const MainNavigationShell({
    super.key,
    this.initialIndex = 0,
    this.initialPlanMode = 0,
    this.initialKpiSubTab = 0,
  });

  @override
  State<MainNavigationShell> createState() => _MainNavigationShellState();
}

class _MainNavigationShellState extends State<MainNavigationShell>
    with TickerProviderStateMixin, RestorationMixin {
  final RestorableInt _savedTab = RestorableInt(-1);

  @override
  String get restorationId => 'shell';

  @override
  void restoreState(RestorationBucket? oldBucket, bool initialRestore) {
    registerForRestoration(_savedTab, 'tab');
    final tab = _savedTab.value;
    if (UiPrefsService().visibleTabs.contains(tab)) _currentIndex = tab;
  }

  // Settings live inside the shell so they can slide in over the tabs while
  // the bottom navigation slides away (prototype: 280ms in / 160ms out).
  late final AnimationController _settingsCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
    reverseDuration: const Duration(milliseconds: 160),
  );
  bool _settingsOpen = false;
  final GlobalKey _planKey = GlobalKey();
  final GlobalKey _kpiKey = GlobalKey();
  final GlobalKey _habitsKey = GlobalKey();
  late int _currentIndex;
  final List<ValueNotifier<int>> _replay =
      List.generate(5, (_) => ValueNotifier<int>(0));
  bool _isDeepWorkActive = false;
  // Kept as a field and disposed: a CurvedAnimation made in build() would
  // add a listener to its controller on every frame and never remove it.
  late final CurvedAnimation _settingsAnim = CurvedAnimation(
    parent: _settingsCtrl,
    curve: AppMotion.easeOut,
    reverseCurve: Curves.easeIn,
  );

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    // A running or finished-while-closed Deep Work session: its tab is
    // built at once (it brings the session and its lock back, or records
    // it). Otherwise Deep Work is built when it is first opened.
    unawaited(DeepWorkService().getActiveSessionState().then((s) {
      if (s.endEpochMs != null && mounted && _builtTabs.add(3)) {
        setState(() {});
      }
    }).catchError((Object e) => ErrorLog.note('DEEP WORK STATE', e)));
    // Tasks and habits rebuild their own screens (ListenableBuilder in
    // build); the KPI, Deep Work and other screens listen to their stores
    // themselves. The shell follows Settings only (language of the tabs).
    SettingsService().addListener(_onStorageUpdate);
    UiPrefsService().addListener(_onUiPrefs);
    // After the first frame: setting it here would rebuild the parent
    // (DailyTrackerApp listens to it) while this widget is being built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final accent = UiPrefsService().tabAccent(_currentIndex);
      if (AppTheme.accentOverride.value != accent) {
        AppTheme.accentOverride.value = accent;
      }
    });
    unawaited(_startupPrompts());
    // A tap on a reminder (also the one that started the app).
    AlarmService.openTab.addListener(_onNotificationTap);
    if (AlarmService.openTab.value != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _onNotificationTap());
    }
    if (!kIsWeb && Platform.isAndroid) {
      final widgets = AndroidWidgetService()..start();
      widgets.onOpenTarget(_openFromWidget);
      widgets.takeLaunchTarget().then((t) {
        if (t == null) return;
        WidgetsBinding.instance.addPostFrameCallback((_) => _openFromWidget(t));
      });
    }
  }

  /// After the first frame: first the update notice, then the rating
  /// question, never two dialogs at once.
  Future<void> _startupPrompts() async {
    await _maybeShowUpdate();
    await _maybeAskRating();
  }

  /// A newer version on the server (checked at most once a day): the
  /// update dialog. The check is async (it does not hold the first frame);
  /// a dialog waits 2 s so the first screen is drawn and settled.
  Future<void> _maybeShowUpdate() async {
    final (level, release) = await UpdateService().check();
    if (level == UpdateLevel.none || release == null) return;
    await Future<void>.delayed(const Duration(seconds: 2));
    if (!mounted || _isDeepWorkActive) return;
    await showUpdateDialog(context, level, release);
  }

  /// Once in the app's life, after a few days of use: rate the app.
  Future<void> _maybeAskRating() async {
    if (!await RatingPrompt.recordLaunchAndCheck()) return;
    await Future<void>.delayed(const Duration(seconds: 4));
    if (!mounted || _isDeepWorkActive) return;
    await RatingPrompt.markAsked();
    if (!mounted) return;
    await showRatingPrompt(context);
  }

  /// A home-screen widget was tapped: 'kpi' opens the class schedule,
  /// 'plan' opens the day plan.
  void _openFromWidget(String target) {
    if (!mounted || _isDeepWorkActive) return;
    final index = target == 'kpi' ? 1 : 0;
    if (!UiPrefsService().visibleTabs.contains(index)) return;
    _switchTab(index);
    final key = index == 1 ? _kpiKey : _planKey;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final s = key.currentState;
      if (s is DfShowsMainView) (s as DfShowsMainView).showMainView();
    });
  }

  /// A reminder was tapped: open its tab (Plan, KPI or Habits).
  void _onNotificationTap() {
    final index = AlarmService.openTab.value;
    if (index == null || !mounted) return;
    AlarmService.openTab.value = null;
    if (_isDeepWorkActive || !UiPrefsService().visibleTabs.contains(index)) {
      return;
    }
    _switchTab(index);
  }

  /// Tab order, hidden tabs or tab accents changed in Personalization.
  void _onUiPrefs() {
    if (!mounted) return;
    // A running Deep Work session keeps its tab even when the tab is hidden
    // in Personalization: away from it, "back" could not reach the session's
    // exit dialog and would do nothing.
    if (!UiPrefsService().visibleTabs.contains(_currentIndex) &&
        !(_isDeepWorkActive && _currentIndex == 3)) {
      _switchTab(0);
    }
    AppTheme.accentOverride.value = UiPrefsService().tabAccent(_currentIndex);
    setState(() {});
  }

  void _switchTab(int index) {
    if (_settingsOpen) {
      setState(() => _settingsOpen = false);
      _settingsBack().whenComplete(() {
        if (mounted) setState(() {});
      });
      if (_currentIndex == index) {
        _replay[index].value++;
        return;
      }
    }
    if (_currentIndex == index) return;
    setState(() => _currentIndex = index);
    _savedTab.value = index;
    AppTheme.accentOverride.value = UiPrefsService().tabAccent(index);
    // The new tab shows at once (no fade of the whole screen).
    _replay[index].value++;
  }

  /// Closes the Settings slide; at once with "reduce motion".
  Future<void> _settingsBack() {
    if (AppMotion.reduced(context)) {
      _settingsCtrl.value = 0;
      return Future<void>.value();
    }
    return _settingsCtrl.reverse();
  }

  @override
  void dispose() {
    // The curves listen to the controllers: dispose them first.
    _settingsAnim.dispose();
    _savedTab.dispose();
    _settingsCtrl.dispose();
    for (final r in _replay) {
      r.dispose();
    }
    SettingsService().removeListener(_onStorageUpdate);
    UiPrefsService().removeListener(_onUiPrefs);
    AlarmService.openTab.removeListener(_onNotificationTap);
    super.dispose();
  }

  bool _rebuildQueued = false;

  /// Five stores call this; a sync can change several at once. One
  /// rebuild of the shell per frame is enough.
  void _onStorageUpdate() {
    if (_rebuildQueued || !mounted) return;
    _rebuildQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _rebuildQueued = false;
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  /// Section to show when Settings opens (null = the main list).
  String? _settingsWindow;
  int _settingsOpenCount = 0;

  /// Opens Settings, optionally right at one section (e.g. 'kpi_group').
  void _openSettings([String? window]) {
    if (_settingsOpen) {
      // Already open: a request for a section (a notification, a widget
      // tap) still goes there. A new key builds the screen in that section.
      if (window != null) {
        setState(() {
          _settingsWindow = window;
          _settingsOpenCount++;
        });
      }
      return;
    }
    setState(() {
      _settingsOpen = true;
      _settingsWindow = window;
      _settingsOpenCount++;
    });
    if (AppMotion.reduced(context)) {
      _settingsCtrl.value = 1;
    } else {
      _settingsCtrl.forward(from: 0);
    }
  }

  void _closeSettings() {
    if (!_settingsOpen) return;
    setState(() => _settingsOpen = false);
    _replay[_currentIndex].value++;
    _settingsBack().whenComplete(() {
      if (mounted) setState(() {});
    });
  }

  /// Tabs opened at least once in this run (see the IndexedStack below).
  final Set<int> _builtTabs = {};

  /// The last widget of each tab (see build).
  final List<Widget?> _pageCache = List.filled(5, null);

  Map<ShortcutActivator, VoidCallback> _shortcuts() {
    final tabs = UiPrefsService().visibleTabs;
    return {
      const SingleActivator(LogicalKeyboardKey.keyN, control: true): () {
        if (!_settingsOpen && !_isDeepWorkActive) _onAdd();
      },
      for (var n = 0; n < tabs.length && n < 5; n++)
        SingleActivator(
            LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + n),
            control: true): () {
          if (!_isDeepWorkActive) _switchTab(tabs[n]);
        },
      const SingleActivator(LogicalKeyboardKey.escape): () {
        if (!_settingsOpen) return;
        if (SettingsScreen.backHandler?.call() ?? false) return;
        _closeSettings();
      },
    };
  }

  /// "+" on the shell FAB, routed to the visible tab.
  void _onAdd() {
    final key = switch (_currentIndex) {
      0 => _planKey,
      1 => _kpiKey,
      2 => _habitsKey,
      _ => null,
    };
    final st = key?.currentState;
    if (st is DfCreatesItems) (st as DfCreatesItems).openCreate();
  }

  /// The note of a quick-add item; null when it is empty.
  static String? _noteOf(GeminiParsedItem item) {
    final t = (item.description ?? '').trim();
    return t.isEmpty ? null : t;
  }

  void _openVoiceInput() {
    showDfSheet<void>(
      context,
      builder: (ctx) => VoiceCommandSheet(
        onOpenAiSettings: () {
          Navigator.pop(ctx);
          _openSettings('ai');
        },
        onApplyItems: (items) async {
          final subjectTasksService = SubjectTasksService();
          int planSlotsAdded = 0;
          int regularTasksAdded = 0;
          int kpiTasksAdded = 0;
          int habitsAdded = 0;
          int habitsExisting = 0;
          var failed = 0;


          for (var i = 0; i < items.length; i++) {
            final item = items[i];
            final ts = DateTime.now().millisecondsSinceEpoch + i;
            // One broken item (a storage error, a bad date) must not stop
            // the others: it is counted and the rest are added.
            try {

            if (item.type == 'habit') {
              // Days and times per week as spoken (default: every day);
              // a spoken time becomes the reminder time.
              final days = (item.repeatDays == null || item.repeatDays!.isEmpty)
                  ? const [1, 2, 3, 4, 5, 6, 7]
                  : (item.repeatDays!.toSet().toList()..sort());
              final perWeek =
                  (item.timesPerWeek ?? days.length).clamp(1, days.length);
              final at = item.scheduledTime;
              // A habit said to start later counts from that day.
              final start = DateTime.tryParse(item.logicalDate);
              final today = LogicalDateHelper.currentLogicalDate();
              final newHabit = StoredHabit(
                id: 'h_voice_$ts',
                title: item.title,
                description: (item.description ?? '').trim(),
                category: item.category,
                // Random palette colour, as when a habit is made by hand.
                colorHex: colorToHex(AppTheme.habitPalette[
                    math.Random().nextInt(AppTheme.habitPalette.length)]),
                iconCodePoint: Icons.star_border.codePoint,
                // A reminder only when a time was said (no silent 10:00).
                reminderEnabled: at != null,
                repeatType: 'Weekly',
                frequency: perWeek,
                activeDays: days,
                frequencyLabel: perWeek == 7
                    ? tr('Щодня', 'Daily')
                    : tr('$perWeek р/тиж', '$perWeek/week'),
                reminderTime: at == null
                    ? '10:00'
                    : hhmm(at.hour, at.minute),
                // The start of that logical day (05:00), so the habit
                // counts from that day and not from the day before.
                createdAt: start != null && start.isAfter(today)
                    ? LogicalDateHelper.getDayStartTime(start)
                    : ServerClock.now(),
              );
              final added = await HabitsStorageService()
                  .addHabit(newHabit, fuzzy: true);
              added.result == HabitAdd.existing
                  ? habitsExisting++
                  : habitsAdded++;
            } else if (item.type == 'kpi_task' || item.type == 'kpi_lesson') {
              final tomorrow = LogicalDateHelper.addDays(
                  LogicalDateHelper.currentLogicalDate(), 1);
              // A later day said without "до …" is the due day.
              final said = LogicalDateHelper.parseStrict(item.logicalDate);
              await subjectTasksService.addTask(
                SubjectTask(
                  id: 'voice_kpi_$ts',
                  subjectName:
                      item.subjectName ?? tr('Загальне (КПІ)', 'General (KPI)'),
                  title: item.title,
                  description: _noteOf(item),
                  dueDate: item.deadline ??
                      item.scheduledTime ??
                      (said != null && said.isAfter(tomorrow)
                          ? DateTime(said.year, said.month, said.day, 23, 59)
                          : tomorrow),
                  status: SubjectTaskStatus.notStarted,
                  createdAt: ServerClock.now(),
                ),
              );
              kpiTasksAdded++;
            } else if (item.scheduledTime != null) {
              // A timed item goes only to the day plan, never to tasks too.
              // Its day comes from its time: the model's logical_date may be
              // wrong.
              final dt = item.scheduledTime!;
              final ids = GoogleCalendarEventItem.planColorIds;
              final voiceColor = UiPrefsService().itemColors
                  ? ids[math.Random().nextInt(ids.length)]
                  : null;
              final logDate = LogicalDateHelper.formatKey(
                  LogicalDateHelper.getLogicalDate(dt));
              final startStr =
                  hhmm(dt.hour, dt.minute);
              final rawEnd = item.endTimeStr?.trim() ?? '';
              final parsedEnd = parseHhmm(rawEnd);
              final endStr = (parsedEnd != null && parsedEnd < 1440)
                  ? rawEnd
                  : TasksStorageService.addMinutesToTime(
                      startStr,
                      item.durationMinutes > 0 ? item.durationMinutes : 30,
                    );

              final slot = ScheduleSlotItem(
                id: 'slot_voice_$ts',
                logicalDate: logDate,
                startTime: startStr,
                endTime: endStr,
                title: item.title,
                // Only a category the user picked in the voice sheet.
                category: item.category,
                description: _noteOf(item),
                iconCodePoint: Icons.schedule.codePoint,
                // Personalization → Colours on: a random colour, the same
                // in Google Calendar (colorId).
                colorHex: voiceColor == null
                    ? '#4F6BFF'
                    : colorToHex(Color(
                        GoogleCalendarEventItem.planColorValue(voiceColor) ??
                            0xFF4F6BFF)),
                colorId: voiceColor,
                alarmEnabled: !item.noAlarm,
              );
              await TasksStorageService()
                  .addScheduleSlot(slot);

              planSlotsAdded++;
            } else {
              // Untimed item -> ONLY to Завдання (TaskItem), NEVER creates a schedule slot!
              final logDate = item.logicalDate.isNotEmpty
                  ? item.logicalDate
                  : LogicalDateHelper.formatKey(
                      LogicalDateHelper.currentLogicalDate());
              final task = TaskItem(
                id: 'voice_task_$ts',
                title: item.title,
                description: _noteOf(item),
                scheduledTime: null,
                deadline: item.deadline,
                durationMinutes: item.durationMinutes,
                alarmRequired: false,
                priority: item.priority,
                category: item.category,
                logicalDate: logDate,
                updatedAt: ServerClock.now(),
              );
              await TasksStorageService()
                  .addTask(task);
              regularTasksAdded++;
            }
            } catch (e, st) {
              failed++;
              ErrorLog.record(e, st);
              debugPrint('[VOICE IMPORT ITEM] $e');
            }
          }

          if (mounted) {
            if (failed > 0) {
              AppToast.showError(
                  context,
                  tr('$failed не вдалося додати. Спробуйте ще раз.',
                      '$failed could not be added. Try again.'));
            }
            final summary = [
              if (planSlotsAdded > 0)
                tr('$planSlotsAdded у план дня',
                    '$planSlotsAdded to daily plan'),
              if (regularTasksAdded > 0)
                tr('$regularTasksAdded у задачі',
                    '$regularTasksAdded to tasks'),
              if (kpiTasksAdded > 0)
                tr('$kpiTasksAdded у задачі КПІ',
                    '$kpiTasksAdded to KPI tasks'),
              if (habitsAdded > 0)
                tr('$habitsAdded у звички', '$habitsAdded to habits'),
            ].join(', ');
            if (habitsExisting > 0) {
              AppToast.showInfo(
                  context,
                  tr('Така звичка вже є. Змініть її у списку звичок.',
                      'This habit already exists. Edit it in the habit list.'));
            }
            // Nothing added (the only item failed): no "Added:" toast.
            if (summary.isNotEmpty) {
              AppToast.showSuccess(
                context,
                '${tr('Додано', 'Added')}: $summary',
              );
            }
          }
        },
      ),
    );
  }

  Widget _buildTabPage(int index) => switch (index) {
        0 => DailyTasksScreen(
            key: _planKey,
            onOpenVoice: _openVoiceInput,
            onOpenSettings: _openSettings,
            initialViewMode: widget.initialPlanMode,
          ),
        1 => KpiHubScreen(
            key: _kpiKey,
            onOpenSettings: _openSettings,
            onOpenVoice: _openVoiceInput,
            initialSubTab: widget.initialKpiSubTab,
          ),
        2 => HabitsScreen(
            key: _habitsKey,
            onOpenVoice: _openVoiceInput,
            onOpenSettings: _openSettings,
          ),
        3 => DeepWorkScreen(
            onOpenSettings: _openSettings,
            onOpenVoice: _openVoiceInput,
            onActiveChanged: (active) {
              if (!mounted || _isDeepWorkActive == active) return;
              // A running session (also one restored after a restart) always
              // shows the Deep Work tab: navigation is hidden during focus.
              if (active && _currentIndex != 3) _switchTab(3);
              setState(() => _isDeepWorkActive = active);
            },
          ),
        // It listens to the stores itself: no copy of every habit and log
        // on each change.
        _ => StatisticsScreen(
            onOpenSettings: _openSettings,
          ),
      };

  @override
  Widget build(BuildContext context) {
    _builtTabs.add(_currentIndex);
    // A hidden tab keeps its last widget: a new one rebuilt the whole tab on
    // every switch. Tabs are built when first opened.
    Widget tabChild(int i) {
      if (i == _currentIndex ||
          (_builtTabs.contains(i) && _pageCache[i] == null)) {
        _pageCache[i] = _buildTabPage(i);
      }
      return _pageCache[i]!;
    }

    final allNav = <(String, String, int)>[
      (StudyOsSvgIcons.planSvg, AppStrings.navPlan, 0),
      (StudyOsSvgIcons.kpiSvg, AppStrings.navKpi, 1),
      (StudyOsSvgIcons.habitsNavSvg, AppStrings.navHabits, 2),
      (StudyOsSvgIcons.stopwatchSvg, AppStrings.navDeepWork, 3),
      (StudyOsSvgIcons.statsSvg, AppStrings.navAnalytics, 4),
    ];
    // User order and hidden tabs (Settings → Personalization).
    final navItems = [
      for (final i in UiPrefsService().visibleTabs)
        if (i >= 0 && i < allNav.length) allNav[i],
    ];
    final desktop = dfIsDesktop(context);

    final tabs = RepaintBoundary(
      child: IndexedStack(
        index: _currentIndex,
        children: [
          for (var i = 0; i < 5; i++)
            // A tab is built when it is first opened, not all five on the
            // first frame (Deep Work also when a session is saved, initState).
            if (i == _currentIndex || _builtTabs.contains(i))
              // Hidden tabs keep their state but stop their tickers (no work off-screen).
              TickerMode(
                enabled: i == _currentIndex,
                child: DfReplayScope(notifier: _replay[i], child: tabChild(i)),
              )
            else
              const SizedBox.shrink(),
        ],
      ),
    );
    final settingsVisible = _settingsOpen || _settingsCtrl.isAnimating;
    final settingsAnim = _settingsAnim;
    final content = Stack(
      children: [
        Positioned.fill(
          child: TickerMode(
            // Off as soon as Settings opens: tabs are covered, and the Deep
            // Work "back" guard must not react to closing Settings.
            enabled: !_settingsOpen,
            child: Offstage(
              offstage: _settingsOpen && _settingsCtrl.isCompleted,
              child: tabs,
            ),
          ),
        ),
        if (settingsVisible)
          Positioned.fill(
            child: FadeTransition(
              opacity: settingsAnim,
              child: AnimatedBuilder(
                animation: settingsAnim,
                builder: (_, child) => Transform.translate(
                  offset: Offset(
                      (_settingsOpen ? 22 : -22) * (1 - settingsAnim.value), 0),
                  child: child,
                ),
                child: ColoredBox(
                  color: AppTheme.bg,
                  child: SettingsScreen(
                    key: ValueKey('settings_$_settingsOpenCount'),
                    initialWindow: _settingsWindow,
                    onBack: _closeSettings,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
    final fabVisible =
        !desktop && !_settingsOpen && !_isDeepWorkActive && _currentIndex <= 2;

    // Ctrl+N adds on the open tab, Ctrl+1..5 open the tabs, Esc closes
    // Settings.
    return CallbackShortcuts(
      bindings: _shortcuts(),
      child: Focus(
        autofocus: true,
        skipTraversal: true,
        child: PopScope(
      canPop: !_isDeepWorkActive && !_settingsOpen && _currentIndex == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_settingsOpen) {
          // Inside a Settings section, "back" goes to the Settings list
          // first.
          if (SettingsScreen.backHandler?.call() ?? false) return;
          _closeSettings();
          return;
        }
        if (!_isDeepWorkActive && _currentIndex != 0) _switchTab(0);
      },
      child: Scaffold(
        backgroundColor: AppTheme.bg,
        floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
        floatingActionButton: desktop
            ? null
            : IgnorePointer(
                ignoring: !fabVisible,
                child: AnimatedOpacity(
                  opacity: fabVisible ? 1 : 0,
                  duration: AppMotion.of(context, AppMotion.base),
                  child: AnimatedSlide(
                    offset: fabVisible ? Offset.zero : const Offset(0, 0.26),
                    duration: AppMotion.of(context, AppMotion.slide),
                    curve: AppMotion.easeOut,
                    child: AnimatedScale(
                      scale: fabVisible ? 1 : 0.96,
                      duration: AppMotion.of(context, AppMotion.slide),
                      curve: AppMotion.easeOut,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            DfFab(
                              svg: StudyOsSvgIcons.micSvg,
                              primary: false,
                              tooltip: tr('Швидке додавання', 'Quick add'),
                              onTap: _openVoiceInput,
                            ),
                            const SizedBox(width: 10),
                            DfFab(
                              svg: StudyOsSvgIcons.plusSvg,
                              tooltip: tr('Додати', 'Add'),
                              onTap: _onAdd,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
        body: desktop
            ? Row(
                children: [
                  if (!_isDeepWorkActive) _buildSideNav(navItems),
                  Expanded(child: content),
                ],
              )
            : content,
        bottomNavigationBar: desktop
            ? null
            : AnimatedSlide(
                offset: _isDeepWorkActive || _settingsOpen
                    ? const Offset(0, 1)
                    : Offset.zero,
                duration: AppMotion.of(
                  context,
                  const Duration(milliseconds: 320),
                ),
                curve: AppMotion.easeOut,
                child: AnimatedAlign(
                  alignment: Alignment.topCenter,
                  heightFactor: _isDeepWorkActive || _settingsOpen ? 0 : 1,
                  duration: AppMotion.of(
                    context,
                    const Duration(milliseconds: 320),
                  ),
                  curve: AppMotion.easeOut,
                  child: _isDeepWorkActive
                      ? const SizedBox(width: double.infinity)
                      : _buildBottomNav(navItems),
                ),
              ),
      ),
    ),
      ),
    );
  }

  /// Phone navigation: 5 tabs, a soft accent pill slides under the active icon.
  Widget _buildBottomNav(List<(String, String, int)> items) {
    // clamp(0, -1) would throw on an empty list.
    if (items.isEmpty) return const SizedBox.shrink();
    final n = items.length;
    final pos = items.indexWhere((t) => t.$3 == _currentIndex).clamp(0, n - 1);
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.bg,
        border: Border(top: BorderSide(color: AppTheme.line)),
      ),
      child: SafeArea(
        top: false,
        // As in Flutter's own bar: the labels grow up to 1.3.
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.3,
          child: SizedBox(
          height: 64,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Stack(
              children: [
                AnimatedAlign(
                  alignment: Alignment(n > 1 ? -1 + 2 * pos / (n - 1) : 0, -1),
                  duration: AppMotion.of(context, AppMotion.slow),
                  curve: AppMotion.easeOut,
                  child: FractionallySizedBox(
                    widthFactor: 1 / n,
                    child: Container(
                      height: 30,
                      // Centred on the icon: the icon sits lower when the
                      // labels are hidden (Personalization → Tabs).
                      margin: EdgeInsets.only(
                          top: UiPrefsService().navLabels == 'icons' ? 17 : 8),
                      alignment: Alignment.center,
                      child: Container(
                        width: 54,
                        height: 30,
                        decoration: BoxDecoration(
                          color: AppTheme.surface2,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                  ),
                ),
                Row(
                  children: [
                    for (var i = 0; i < n; i++)
                      Expanded(
                        // A screen reader names the tab and says which is
                        // open (also with the labels hidden).
                        child: Semantics(
                          button: true,
                          selected: pos == i,
                          label: items[i].$2,
                          onTap: () => _switchTab(items[i].$3),
                          excludeSemantics: true,
                          child: DfPressable(
                          onTap: () => _switchTab(items[i].$3),
                          scale: 0.94,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                  height:
                                      UiPrefsService().navLabels == 'icons'
                                          ? 22
                                          : 13),
                              StudyOsSvgIcons.icon(
                                items[i].$1,
                                color: pos == i
                                    ? AppTheme.text
                                    : AppTheme.text2,
                                size: 20,
                              ),
                              if (UiPrefsService().navLabels != 'icons') ...[
                              const SizedBox(height: 6),
                              AnimatedDefaultTextStyle(
                                duration: AppMotion.of(context, AppMotion.fast),
                                style: TextStyle(
                                  fontFamily: AppTheme.uiFontFamily,
                                  fontSize: 12,
                                  fontWeight: pos == i
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                  color: pos == i
                                      ? AppTheme.text
                                      : AppTheme.text2,
                                ),
                                child: Text(
                                  items[i].$2,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              ],
                            ],
                          ),
                        ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          ),
        ),
      ),
    );
  }

  /// Desktop navigation: 224px side rail with a sliding selection block.
  Widget _buildSideNav(List<(String, String, int)> items) {
    final pos = items.indexWhere((t) => t.$3 == _currentIndex);
    Widget item(String svg, String label, bool active, VoidCallback onTap) {
      // The open tab is "selected" for screen readers too.
      return Semantics(
        button: true,
        selected: active,
        child: DfPressable(
        onTap: onTap,
        scale: 0.98,
        hover: !active,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            children: [
              StudyOsSvgIcons.icon(
                svg,
                color: active ? AppTheme.primaryAccent : AppTheme.text2,
                size: 18,
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: active ? AppTheme.text : AppTheme.text2,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      );
    }

    return Container(
      width: 224,
      padding: const EdgeInsets.fromLTRB(12, 18, 12, 14),
      decoration: BoxDecoration(
        color: AppTheme.bg,
        border: Border(right: BorderSide(color: AppTheme.line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 2, 8, 18),
            child: Row(
              children: [
                const FiveamLogo(size: 24),
                const SizedBox(width: 9),
                Flexible(
                  child: DfFitText(
                    'Fiveam',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.text,
                    ),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            height: items.length * 44.0 - 4,
            child: Stack(
              children: [
                AnimatedPositioned(
                  duration: AppMotion.of(context, AppMotion.slide),
                  curve: AppMotion.easeOut,
                  top: (pos < 0 ? 0 : pos) * 44.0,
                  left: 0,
                  right: 0,
                  height: 40,
                  child: AnimatedOpacity(
                    opacity: _settingsOpen ? 0 : 1,
                    duration: AppMotion.of(context, AppMotion.fast),
                    child: Container(
                      decoration: BoxDecoration(
                        color: AppTheme.surface2,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppTheme.line),
                      ),
                    ),
                  ),
                ),
                Column(
                  children: [
                    for (var i = 0; i < items.length; i++) ...[
                      if (i > 0) const SizedBox(height: 4),
                      item(
                        items[i].$1,
                        items[i].$2,
                        !_settingsOpen && pos == i,
                        () => _switchTab(items[i].$3),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          const Spacer(),
          item(
            StudyOsSvgIcons.settingsGearSvg,
            tr('Налаштування', 'Settings'),
            _settingsOpen,
            _openSettings,
          ),
        ],
      ),
    );
  }
}
