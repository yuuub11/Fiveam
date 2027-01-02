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
import 'data/services/window_tray.dart';

Future<void> _alarmsStarted = Future<void>.value();

void background(String name, Future<Object?> job) => unawaited(
    job.then<void>((_) {}, onError: (Object e, StackTrace st) {
      ErrorLog.note(name, e, st);
    }));

Stream<LicenseEntry> fontLicense() async* {
  yield LicenseEntryWithLineBreaks(
      ['Geist'], await rootBundle.loadString('assets/fonts/OFL.txt'));
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(fontLicense);
  SyncService.register();
  if (!kDebugMode) debugPrint = (String? message, {int? wrapWidth}) {};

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

  final supabaseReady = _initSupabase();
  Future<void> guarded(String name, Future<void> job) =>
      job.catchError((Object e) => ErrorLog.note('STORAGE INIT $name', e));

  final independentStores = Future.wait([
    () async {
      try {
        final prefs = await SharedPreferences.getInstance();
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

  try {
    await SettingsService().getSettings();
  } catch (e) {
    ErrorLog.note('SETTINGS INIT', e);
  }

  final windowReady = _setUpWindow();

  try {
    await Future.wait([
      independentStores,
      guarded('habits', HabitsStorageService().init()),
      guarded('tasks', TasksStorageService().init()),
    ]);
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
    if (kDebugMode && const bool.fromEnvironment('SEED_SHOWCASE')) {
      await ShowcaseDataSeeder.seedIfEmpty();
    }
  } catch (e) {
    ErrorLog.note('STORAGE INIT', e);
  }

  final iconCheck = (!kIsWeb && Platform.isAndroid)
      ? AppIconService().current().then((real) async {
          if (real != null && real != UiPrefsService().appIcon) {
            await UiPrefsService().setAppIcon(real);
          }
        }).catchError((Object e) => ErrorLog.note('APP ICON', e))
      : Future<void>.value();


  Future<void> initAlarms() async {
    if (kIsWeb) return;
    try {
      final alarmService = AlarmService();
      await alarmService.initialize();
      unawaited(alarmService.scheduleGoalReminders().catchError(
          (Object e) => ErrorLog.note('GOAL REMINDERS', e)));
      unawaited(() async {
        await _moveAlarmsToStableIds();
        await _moveKpiTaskDeadlineIds();
        await _moveAlarmsToWideIds();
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

  _alarmsStarted = initAlarms();
  unawaited(iconCheck);
  await windowReady;
  if (!kIsWeb && Platform.isWindows && UiPrefsService().appIcon != 'dark') {
    background('APP ICON', AppIconService().apply(UiPrefsService().appIcon));
  }
  await supabaseReady;

  runApp(const DailyTrackerApp());

  if (!kIsWeb) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      background('PERMISSIONS',
          _alarmsStarted
              .then((_) => WelcomeGate.finished())
              .then((_) => AlarmService().requestPermissions()));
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
  background('CALENDAR TAGS', GoogleCalendarService().retryPendingTagDeletes());
  background('CALENDAR OUTBOX', TasksStorageService().flushCalendarOutbox());
  background('MAINTENANCE', Future<void>.delayed(const Duration(seconds: 20), () async {
    await RecordStore.runDeferredMaintenance();
    await SyncService.pruneAccountBackup();
    await pruneCorruptCopies();
  }));
}

Future<void> _setUpWindow() async {
  if (!kIsWeb && Platform.isWindows) {
    try {
      await windowManager.ensureInitialized();
      final groupCode = SettingsService().cachedSettings.groupCode;
      final displays = WidgetsBinding.instance.platformDispatcher.displays;
      final screen = displays.isEmpty
          ? Size.zero
          : displays.first.size / displays.first.devicePixelRatio;
      final startSize = fitWindowSize(const Size(1100, 780), screen);
      final windowOptions = WindowOptions(
        size: startSize,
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

Future<void> _initSupabase() async {
  if (!AppConfig.hasSupabaseConfig) return;
  try {
    await SyncService.initSupabaseClient(
        AppConfig.supabaseUrl, AppConfig.supabaseAnonKey);
  } catch (e) {
    ErrorLog.note('SUPABASE INIT', e);
  }
}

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

bool _updateDialogOpen = false;
bool _deepWorkActive = false;

Future<void> _showUpdateIfNeeded(
  BuildContext? context,
  UpdateLevel level,
  ReleaseInfo? release,
) async {
  if (level == UpdateLevel.none || release == null) return;
  if (_updateDialogOpen ||
      _deepWorkActive ||
      context == null ||
      !context.mounted) {
    return;
  }
  _updateDialogOpen = true;
  try {
    await showUpdateDialog(context, level, release);
  } finally {
    _updateDialogOpen = false;
  }
}

@visibleForTesting
DateTime resolveQuickAddKpiDueDate({
  DateTime? deadline,
  DateTime? scheduledTime,
  String? logicalDate,
  DateTime? today,
}) {
  if (deadline != null) return deadline;
  if (scheduledTime != null) return scheduledTime;
  final baseToday = today ?? LogicalDateHelper.currentLogicalDate();
  final tomorrow = LogicalDateHelper.addDays(baseToday, 1);
  final said =
      logicalDate == null ? null : LogicalDateHelper.parseStrict(logicalDate);
  final fallbackDay =
      (said != null && !said.isBefore(baseToday)) ? said : tomorrow;
  return DateTime(fallbackDay.year, fallbackDay.month, fallbackDay.day, 23, 59);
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
  final GlobalKey<NavigatorState> _navKey = GlobalKey<NavigatorState>();
  final GlobalKey<DfThemeFadeState> _themeFade = GlobalKey<DfThemeFadeState>();
  bool _toldStorageCorruption = false;

  @override
  void initState() {
    super.initState();
    _themeSig = '${AppTheme.resolvedPaletteId}/${AppTheme.effectiveAccentId}';
    _paletteSig = AppTheme.resolvedPaletteId;
    _langSig = SettingsService().cachedSettings.language;
    setHtmlLang(_langSig);
    unawaited(_rememberLaunchTheme());
    unawaited(WindowTray.setUp());
    unawaited(VoiceRecordings.cleanOld());
    WidgetsBinding.instance.addObserver(this);
    SettingsService().addListener(_onSettingsUpdate);
    AppTheme.accentOverride.addListener(_onSettingsUpdate);
    _startDayTimer();
    RecordStore.saveFailures.addListener(_onSaveFailure);
    SettingsService.secretsNotKept.addListener(_onSecretsNotKept);
    HabitsStorageService.corruptionDetected.addListener(_onStorageCorruption);
    TasksStorageService.corruptionDetected.addListener(_onStorageCorruption);
    SyncService().cloudLimit.addListener(_onCloudLimit);
    if (kIsWeb) {
      RecordStore.externalChanges.addListener(_onExternalChanges);
    }
    if (RecordStore.damagedDatabaseReplaced.value) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _tellDamagedDb());
    }
    if (RecordStore.saveFailures.value > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _onSaveFailure());
    }
    if (SettingsService.secretsNotKept.value) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _onSecretsNotKept());
    }
    if (HabitsStorageService.corruptionDetected.value ||
        TasksStorageService.corruptionDetected.value) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _onStorageCorruption());
    }
  }

  void _tellDamagedDb() {
    final ctx = AppToast.rootScaffoldMessengerKey.currentContext;
    if (ctx == null) return;
    AppToast.showError(
        ctx,
        tr('Файл даних на пристрої був пошкоджений. Якщо ви ввійшли в акаунт, дані повернуться з хмари. Якщо ні, відновіть їх зі своєї резервної копії.',
            'The data file on this device was damaged. If you are signed in, your data comes back from the cloud. If not, restore it from your backup.'));
  }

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

  void _afterFrame(VoidCallback tell) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ready = AppToast.rootScaffoldMessengerKey.currentContext != null;
        if (mounted && ready) tell();
      });

  DateTime? _lastSaveWarning;

  void _onSecretsNotKept() {
    if (!SettingsService.secretsNotKept.value) return;
    final ctx = AppToast.rootScaffoldMessengerKey.currentContext;
    if (ctx == null) return _afterFrame(_onSecretsNotKept);
    AppToast.showError(
        ctx,
        tr('Сховище ключів не працює. Вхід і API ключі не збережуться після перезапуску.',
            'The key store does not work. Sign-in and API keys will not be kept after a restart.'));
  }

  void _onStorageCorruption() {
    if (_toldStorageCorruption) return;
    if (!HabitsStorageService.corruptionDetected.value &&
        !TasksStorageService.corruptionDetected.value) {
      return;
    }
    final ctx = AppToast.rootScaffoldMessengerKey.currentContext;
    if (ctx == null) return _afterFrame(_onStorageCorruption);
    _toldStorageCorruption = true;
    AppToast.showError(
      ctx,
      tr(
        'Частина локальних даних виявилась пошкодженою. Перевірте список і за потреби відновіть резервну копію.',
        'Some local data was corrupted. Check your items and restore a backup if needed.',
      ),
    );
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

  String _lastDay =
      LogicalDateHelper.formatKey(LogicalDateHelper.currentLogicalDate());

  String _lastCalendarDay =
      LogicalDateHelper.formatKey(LogicalDateHelper.currentCalendarDate());

  void _onTick() {
    _checkTimeZone();
    unawaited(HabitsStorageService().refreshForNewDay());
    final calendarDay =
        LogicalDateHelper.formatKey(LogicalDateHelper.currentCalendarDate());
    if (calendarDay != _lastCalendarDay) {
      _lastCalendarDay = calendarDay;
      KpiScheduleService().calendarDayChanged();
    }
    final day =
        LogicalDateHelper.formatKey(LogicalDateHelper.currentLogicalDate());
    if (day == _lastDay) return;
    _lastDay = day;
    unawaited(TasksStorageService().startNewDay());
    AndroidWidgetService().requestUpdate();
    TasksStorageService().resyncAlarms();
    unawaited(SubjectTasksService().resyncAlarms());
    unawaited(AlarmService().scheduleGoalReminders());
  }

  Duration _lastZone = DateTime.now().timeZoneOffset;

  void _checkTimeZone() {
    final zone = DateTime.now().timeZoneOffset;
    if (zone == _lastZone) return;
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

  bool _calendarSync = SettingsService().cachedSettings.isCalendarSyncEnabled;

  String _notifyLangSig =
      SettingsService().cachedSettings.resolvedNotificationLanguage;

  Timer? _dayTimer;
  Timer? _extReloadDebounce;

  void _onExternalChanges() {
    _extReloadDebounce?.cancel();
    _extReloadDebounce = Timer(const Duration(milliseconds: 150), () {
      unawaited(SettingsService().reloadFromStorage().catchError(
          (Object e) => ErrorLog.note('RELOAD', e)));
      unawaited(TasksStorageService().reloadFromStorage().catchError(
          (Object e) => ErrorLog.note('RELOAD', e)));
      unawaited(HabitsStorageService().reloadFromStorage().catchError(
          (Object e) => ErrorLog.note('RELOAD', e)));
      unawaited(SubjectTasksService().init().catchError(
          (Object e) => ErrorLog.note('RELOAD', e)));
      CloudKvService.deepWorkChanged.value++;
    });
  }

  void _startDayTimer() {
    _dayTimer?.cancel();
    _dayTimer = Timer.periodic(const Duration(minutes: 1), (_) => _onTick());
  }

  DateTime? _lastUpdateCheckAt;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _startDayTimer();
      _onTick();
      unawaited(TasksStorageService().flushCalendarOutbox());
      final now = DateTime.now();
      if (_lastUpdateCheckAt == null ||
          now.difference(_lastUpdateCheckAt!) >= const Duration(hours: 6)) {
        _lastUpdateCheckAt = now;
        unawaited(UpdateService().check().then<void>((res) async {
          final (level, release) = res;
          if (!mounted) return;
          await _showUpdateIfNeeded(_navKey.currentContext, level, release);
        }, onError: (_) {}));
      }
    } else if (state == AppLifecycleState.hidden) {
      unawaited(PendingSaves.flushAll());
    } else if (state == AppLifecycleState.paused) {
      _dayTimer?.cancel();
      _dayTimer = null;
      unawaited(PendingSaves.flushAll().then((_) => RecordStore.checkpoint()));
    }
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    await PendingSaves.flushAll();
    return AppExitResponse.exit;
  }

  @override
  void didChangePlatformBrightness() {
    if (AppTheme.paletteId == 'auto') _onSettingsUpdate();
  }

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
    _extReloadDebounce?.cancel();
    if (kIsWeb) {
      RecordStore.externalChanges.removeListener(_onExternalChanges);
    }
    WidgetsBinding.instance.removeObserver(this);
    SettingsService().removeListener(_onSettingsUpdate);
    AppTheme.accentOverride.removeListener(_onSettingsUpdate);
    RecordStore.saveFailures.removeListener(_onSaveFailure);
    SettingsService.secretsNotKept.removeListener(_onSecretsNotKept);
    HabitsStorageService.corruptionDetected
        .removeListener(_onStorageCorruption);
    TasksStorageService.corruptionDetected.removeListener(_onStorageCorruption);
    SyncService().cloudLimit.removeListener(_onCloudLimit);
    super.dispose();
  }

  String? _paletteSig;

  String _dayStartSig =
      '${LogicalDateHelper.dayStartHour}:${LogicalDateHelper.dayStartMinute}';

  String? _windowTitle;

  void _onSettingsUpdate() {
    final calendarSync = SettingsService().cachedSettings.isCalendarSyncEnabled;
    if (calendarSync != _calendarSync) {
      _calendarSync = calendarSync;
      TasksStorageService().resyncAlarms();
    }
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
    final dayStart =
        '${LogicalDateHelper.dayStartHour}:${LogicalDateHelper.dayStartMinute}';
    if (dayStart != _dayStartSig) {
      _dayStartSig = dayStart;
      _onTick();
      HabitsStorageService().resyncReminders();
      TasksStorageService().resyncAlarms();
      unawaited(SubjectTasksService().resyncAlarms());
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _rebuildAll();
      });
    }
    final sig = '${AppTheme.resolvedPaletteId}/${AppTheme.effectiveAccentId}';
    final lang = SettingsService().cachedSettings.language;
    setHtmlLang(lang);
    if (lang != _langSig) unawaited(WindowTray.setUp());
    if (sig != _themeSig) {
      _themeSig = sig;
      _langSig = lang;
      unawaited(_rememberLaunchTheme());
      final palette = AppTheme.resolvedPaletteId;
      if (palette != _paletteSig) {
        _paletteSig = palette;
        _themeFade.currentState?.capture();
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _rebuildAll();
      });
    } else if (lang != _langSig) {
      _langSig = lang;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _rebuildAll();
      });
    }
    if (!kIsWeb && Platform.isWindows) {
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

  static bool _isAllowedSettingsWindow(String? window) {
    if (window == 'barriers' && (kIsWeb || !Platform.isAndroid)) return false;
    if (window == 'alarms' && kIsWeb) return false;
    return true;
  }

  Widget _resolveInitialHome() {
    final uri = Uri.base;
    final screenParam = uri.queryParameters['screen'];
    if (screenParam == null) return const MainNavigationShell();
    final settingsWindow = _settingsRoutes[screenParam];
    if (settingsWindow != null) {
      if (!_isAllowedSettingsWindow(settingsWindow)) {
        return const MainNavigationShell();
      }
      return SettingsScreen(initialWindow: settingsWindow);
    }
    final rawWindow = uri.queryParameters['window'];
    final safeWindow = _isAllowedSettingsWindow(rawWindow) ? rawWindow : null;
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
        SettingsScreen(initialWindow: safeWindow),
      'google_dialog' => const SettingsScreen(
          initialWindow: 'sync', autoOpenGoogleDialog: true),
      _ => const MainNavigationShell(),
    };
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Fiveam',
      navigatorKey: _navKey,
      restorationScopeId: 'app',
      scaffoldMessengerKey: AppToast.rootScaffoldMessengerKey,
      debugShowCheckedModeBanner: false,
      locale: Locale(AppStrings.isEn ? 'en' : 'uk'),
      supportedLocales: const [Locale('uk'), Locale('en')],
      localizationsDelegates: const [
        ...GlobalMaterialLocalizations.delegates,
      ],
      scrollBehavior: const DfScrollBehavior(),
      theme: AppTheme.darkTheme,
      themeAnimationDuration: Duration.zero,
      builder: (context, child) => ListenableBuilder(
        listenable: UiPrefsService(),
        builder: (context, _) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: AppTextScaler(MediaQuery.textScalerOf(context),
                UiPrefsService().textScale),
            disableAnimations: MediaQuery.disableAnimationsOf(context) ||
                UiPrefsService().animations == 'off',
          ),
          child: DfThemeFade(
              key: _themeFade, child: child ?? const SizedBox.shrink()),
        ),
      ),
      home: SignInGate(
        enabled: kIsWeb && AppConfig.hasSupabaseConfig,
        child: DfStillUnderSheet(child: WelcomeGate(child: _home)),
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
  late final CurvedAnimation _settingsAnim = CurvedAnimation(
    parent: _settingsCtrl,
    curve: AppMotion.easeOut,
    reverseCurve: Curves.easeIn,
  );

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    unawaited(DeepWorkService().getActiveSessionState().then((s) {
      if (s.endEpochMs != null && mounted && _builtTabs.add(3)) {
        setState(() {});
      }
    }).catchError((Object e) => ErrorLog.note('DEEP WORK STATE', e)));
    SettingsService().addListener(_onStorageUpdate);
    UiPrefsService().addListener(_onUiPrefs);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final accent = UiPrefsService().tabAccent(_currentIndex);
      if (AppTheme.accentOverride.value != accent) {
        AppTheme.accentOverride.value = accent;
      }
    });
    unawaited(_startupPrompts());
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

  Future<void> _startupPrompts() async {
    await _maybeShowUpdate();
    await _maybeAskRating();
  }

  Future<void> _maybeShowUpdate() async {
    final (level, release) = await UpdateService().check();
    if (level == UpdateLevel.none || release == null) return;
    await Future<void>.delayed(const Duration(seconds: 2));
    if (!mounted || _isDeepWorkActive) return;
    await _showUpdateIfNeeded(context, level, release);
  }

  Future<void> _maybeAskRating() async {
    if (!await RatingPrompt.recordLaunchAndCheck()) return;
    await Future<void>.delayed(const Duration(seconds: 4));
    if (!mounted || _isDeepWorkActive) return;
    await RatingPrompt.markAsked();
    if (!mounted) return;
    await showRatingPrompt(context);
  }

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

  void _onNotificationTap() {
    final index = AlarmService.openTab.value;
    if (index == null || !mounted) return;
    AlarmService.openTab.value = null;
    if (_isDeepWorkActive || !UiPrefsService().visibleTabs.contains(index)) {
      return;
    }
    _switchTab(index);
  }

  void _onUiPrefs() {
    if (!mounted) return;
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
    _replay[index].value++;
  }

  Future<void> _settingsBack() {
    if (AppMotion.reduced(context)) {
      _settingsCtrl.value = 0;
      return Future<void>.value();
    }
    return _settingsCtrl.reverse();
  }

  @override
  void dispose() {
    _settingsAnim.dispose();
    _savedTab.dispose();
    _settingsCtrl.dispose();
    for (final r in _replay) {
      r.dispose();
    }
    SettingsService().removeListener(_onStorageUpdate);
    UiPrefsService().removeListener(_onUiPrefs);
    AlarmService.openTab.removeListener(_onNotificationTap);
    if (!kIsWeb && Platform.isAndroid) {
      AndroidWidgetService().onOpenTarget(null);
    }
    if (_isDeepWorkActive) _deepWorkActive = false;
    super.dispose();
  }

  bool _rebuildQueued = false;

  void _onStorageUpdate() {
    if (_rebuildQueued || !mounted) return;
    _rebuildQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _rebuildQueued = false;
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  String? _settingsWindow;
  int _settingsOpenCount = 0;

  void _openSettings([String? window]) {
    if (_settingsOpen) {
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

  final Set<int> _builtTabs = {};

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
            try {

            if (item.type == 'habit') {
              final days = (item.repeatDays == null || item.repeatDays!.isEmpty)
                  ? const [1, 2, 3, 4, 5, 6, 7]
                  : (item.repeatDays!.toSet().toList()..sort());
              final perWeek =
                  (item.timesPerWeek ?? days.length).clamp(1, days.length);
              final at = item.scheduledTime;
              final start = DateTime.tryParse(item.logicalDate);
              final today = LogicalDateHelper.currentLogicalDate();
              final newHabit = StoredHabit(
                id: 'h_voice_$ts',
                title: item.title,
                description: (item.description ?? '').trim(),
                category: item.category,
                colorHex: colorToHex(AppTheme.habitPalette[
                    math.Random().nextInt(AppTheme.habitPalette.length)]),
                iconCodePoint: Icons.star_border.codePoint,
                reminderEnabled: at != null,
                repeatType:
                    (perWeek == 7 && days.length == 7) ? 'Daily' : 'Weekly',
                frequency: perWeek,
                activeDays: days,
                frequencyLabel: perWeek == 7
                    ? tr('Щодня', 'Daily')
                    : tr('$perWeek р/тиж', '$perWeek/week'),
                reminderTime: at == null
                    ? '10:00'
                    : hhmm(at.hour, at.minute),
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
              await subjectTasksService.addTask(
                SubjectTask(
                  id: 'voice_kpi_$ts',
                  subjectName:
                      item.subjectName ?? tr('Загальне (КПІ)', 'General (KPI)'),
                  title: item.title,
                  description: _noteOf(item),
                  dueDate: resolveQuickAddKpiDueDate(
                    deadline: item.deadline,
                    scheduledTime: item.scheduledTime,
                    logicalDate: item.logicalDate,
                  ),
                  status: SubjectTaskStatus.notStarted,
                  createdAt: ServerClock.now(),
                ),
              );
              kpiTasksAdded++;
            } else if (item.scheduledTime != null) {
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
                  ? hhmmFromMinutes(parsedEnd)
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
                category: item.category,
                description: _noteOf(item),
                iconCodePoint: Icons.schedule.codePoint,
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
              if (active && _currentIndex != 3) _switchTab(3);
              _deepWorkActive = active;
              setState(() => _isDeepWorkActive = active);
            },
          ),
        _ => StatisticsScreen(
            onOpenSettings: _openSettings,
          ),
      };

  @override
  Widget build(BuildContext context) {
    _builtTabs.add(_currentIndex);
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
            if (i == _currentIndex || _builtTabs.contains(i))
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

  Widget _buildBottomNav(List<(String, String, int)> items) {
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

  Widget _buildSideNav(List<(String, String, int)> items) {
    final pos = items.indexWhere((t) => t.$3 == _currentIndex);
    Widget item(String svg, String label, bool active, VoidCallback onTap) {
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
