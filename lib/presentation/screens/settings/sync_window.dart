import 'dart:async';
import '../../widgets/personalization_panel.dart';
import '../../../data/db/record_store.dart';
import '../../../data/services/cloud_auth_service.dart';
import '../../../data/services/external_calendar_service.dart';
import '../../widgets/df_ui.dart';
import '../../widgets/google_sign_in_button.dart';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import '../../../core/localization/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../../../domain/models/planner_entities.dart';
import '../../../data/services/phone_calendar_service.dart';
import '../../../data/services/settings_service.dart';
import '../../../data/services/web_google_token.dart';
import '../../../data/services/kpi_schedule_service.dart';
import '../../../data/services/google_calendar_service.dart';
import '../../../data/services/obsidian_sync_service.dart';
import '../../../data/services/deep_work_service.dart';
import '../../../data/services/habits_storage_service.dart';
import '../../../data/services/tasks_storage_service.dart';
import '../../../data/services/subject_tasks_service.dart';
import '../../../data/services/sync_service.dart';
import '../../../core/utils/logical_date_helper.dart';
import '../../widgets/app_toast.dart';
import '../../widgets/app_confirm_dialog.dart';
import '../../widgets/study_os_svg_icons.dart';
import '../../widgets/privacy_link.dart';
import '../../../core/localization/date_names.dart';
import '../../../data/services/app_data_service.dart';
import '../../../data/services/google_token_manager.dart';
import '../../../data/services/cloud_kv_service.dart';

/// Settings → Sync: cloud account, calendars, Obsidian export. The Google
/// sign-in is a callback of the Settings screen.
class SyncWindow extends StatefulWidget {
  final TextEditingController vaultController;

  /// A text field changed: the screen saves the fields a moment later.
  final VoidCallback onFieldEdited;
  final Future<void> Function({bool chooseAccount}) onConnectGoogle;
  final Future<void> Function() onDisconnectGoogle;
  final Future<void> Function() onSyncGoogle;

  /// Before and after the data on this device is cleared (see BackupWindow).
  final VoidCallback beforeReplace;
  final Future<void> Function() afterReplace;

  const SyncWindow({
    super.key,
    required this.beforeReplace,
    required this.afterReplace,
    required this.vaultController,
    required this.onFieldEdited,
    required this.onConnectGoogle,
    required this.onDisconnectGoogle,
    required this.onSyncGoogle,
  });

  @override
  State<SyncWindow> createState() => _SyncWindowState();
}

class _SyncWindowState extends State<SyncWindow> {
  final SettingsService _settingsService = SettingsService();
  final GoogleCalendarService _calendarService = GoogleCalendarService();
  final ObsidianSyncService _obsidianService = ObsidianSyncService();
  final DeepWorkService _deepWorkService = DeepWorkService();
  final KpiScheduleService _kpiService = KpiScheduleService();
  final SubjectTasksService _tasksService = SubjectTasksService();
  UserSettings get _settings => _settingsService.cachedSettings;

  bool _isSyncingCloud = false;
  bool _signingOut = false;
  bool _isSigningInCloud = false;

  @override
  void dispose() {
    _settingsService.removeListener(_onSettings);
    super.dispose();
  }
  Future<List<CalendarInfo>>? _calendarsFuture;
  bool _calendarsOpen = false;
  late String _calendarSig = _calendarSigOf(_settings);

  static String _calendarSigOf(UserSettings s) =>
      '${s.calendarSyncTarget}|${s.googleCalendarEmail}|${s.googleCalendarConnected}';

  @override
  void initState() {
    super.initState();
    _settingsService.addListener(_onSettings);
    if (kIsWeb) preloadWebGoogleSdk();
  }

  void _onSettings() {
    if (!mounted) return;
    // Another calendar account or target: its calendar list is read again.
    final sig = _calendarSigOf(_settings);
    setState(() {
      if (sig != _calendarSig) {
        _calendarSig = sig;
        _calendarsFuture = null;
      }
    });
  }

  /// Deletes the cloud account and every synced record (Google Play
  /// requires in-app account deletion). Data on this device stays.
  Future<void> _deleteCloudAccount(CloudAuthService auth) async {
    final ok = await AppConfirmDialog.show(
      context,
      title: tr('Видалити акаунт?', 'Delete account?'),
      message: tr(
          'Буде видалено акаунт синхронізації та всі ваші дані в хмарі. На цьому пристрої план і звички залишаться, Google Календар лишиться підключеним. Скасувати не можна.',
          'Your sync account and all your cloud data will be deleted. The plan and habits on this device stay, and Google Calendar stays connected. This cannot be undone.'),
      confirmLabel: tr('Видалити', 'Delete'),
    );
    if (!ok || !mounted) return;
    final error = await auth.deleteAccount();
    if (!mounted) return;
    if (error == null) {
      AppToast.showSuccess(context, tr('Акаунт видалено', 'Account deleted'));
      setState(() {});
    } else {
      AppToast.showError(context, error);
    }
  }

  Future<String> _buildTodayObsidianMarkdown(DateTime now) async {
    final vaultText = widget.vaultController.text.trim();
    if (vaultText != (_settings.obsidianVaultPath ?? '')) {
      await _settingsService
          .saveSettings(_settings.copyWith(obsidianVaultPath: vaultText));
    }

    // The three reads at the same time.
    final loaded = await Future.wait<Object>([
      _kpiService.fetchSchedule(groupId: _settings.groupId),
      _tasksService.getAllTasks(),
      _deepWorkService.getCompletedSessions(),
    ]);
    final allLessons = loaded[0] as List<KpiLesson>;
    final tasks = loaded[1] as List<SubjectTask>;
    final sessions = loaded[2] as List<DeepWorkSession>;
    final todayDay =
        now.weekday == DateTime.sunday ? null : DateNames.kpiDayKey(now.weekday);
    final currentWeek = _kpiService.getCurrentWeekNumber(now);
    final todayLessons = todayDay == null
        ? <KpiLesson>[]
        : (allLessons.where((l) {
            final norm = KpiScheduleService.normalizeDayName(l.day);
            return l.week == currentWeek &&
                norm.toUpperCase() == todayDay.toUpperCase();
          }).toList()
          ..sort((a, b) => a.time.compareTo(b.time)));

    final curLogDate = LogicalDateHelper.formatKey(
      LogicalDateHelper.currentLogicalDate(),
    );
    final habitsStorage = HabitsStorageService();
    final storedHabits = habitsStorage.activeHabits;
    final storedLogs = [
      for (final h in storedHabits)
        if (habitsStorage.completedDateKeysView(h.id).contains(curLogDate))
          HabitLog(id: '${h.id}_$curLogDate', habitId: h.id, logicalDate: curLogDate),
    ];
    final dailySlots = TasksStorageService()
        .slotsForDate(curLogDate)
        .toList();
    final dailyTasks = TasksStorageService()
        .allTasks
        .where((t) =>
            t.scheduledTime == null &&
            (t.logicalDate == curLogDate || t.deadline != null))
        .toList();

    return _obsidianService.generateDailyReportMarkdown(
      date: now,
      dayStartHour: _settings.dayStartHour,
      lessons: todayLessons,
      tasks: tasks,
      habits: storedHabits,
      habitLogs: storedLogs
          .map((l) => HabitLog(
                id: l.id,
                habitId: l.habitId,
                logicalDate: l.logicalDate,
              ))
          .toList(),
      deepWorkSessions: sessions,
      dailySlots: dailySlots,
      dailyTasks: dailyTasks,
    );
  }

  bool _exporting = false;

  /// One export at a time: a second tap while it runs does nothing.
  Future<void> _once(Future<void> Function() job) async {
    if (_exporting) return;
    _exporting = true;
    try {
      await job();
    } finally {
      _exporting = false;
    }
  }

  Future<void> _triggerObsidianExport() async {
    // The report is about the logical day (05:00 start), like its tasks.
    final now = LogicalDateHelper.currentLogicalDate();
    final md = await _buildTodayObsidianMarkdown(now);
    final saved = await _obsidianService.exportReport(
      customVaultPath: _settings.obsidianVaultPath,
      markdownContent: md,
      date: now,
    );
    if (mounted) _tellReport(saved);
  }

  void _tellReport(({ReportTarget target, String text}) r) {
    switch (r.target) {
      case ReportTarget.file:
        AppToast.showSuccess(
            context, '${tr('Звіт збережено', 'Report saved')}:\n${r.text}');
      case ReportTarget.clipboard:
        AppToast.showSuccess(context, r.text);
      case ReportTarget.failed:
        AppToast.showError(context, r.text);
    }
  }

  Future<void> _launchDirectObsidianApp() async {
    // The report is about the logical day (05:00 start), like its tasks.
    final now = LogicalDateHelper.currentLogicalDate();
    final md = await _buildTodayObsidianMarkdown(now);
    final launched = await _obsidianService.launchInObsidianApp(
      vaultNameOrPath: _settings.obsidianVaultPath,
      date: now,
      content: md,
    );

    if (!mounted) return;
    if (launched) {
      AppToast.showSuccess(
        context,
        tr('Відкрито щоденний звіт у додатку Obsidian!',
            'Opened daily report in Obsidian app!'),
      );
    } else {
      final saved = await _obsidianService.exportReport(
        customVaultPath: _settings.obsidianVaultPath,
        markdownContent: md,
        date: now,
      );
      if (mounted) _tellReport(saved);
    }
  }

  /// Sign-out on a shared device: the cloud and Google Calendar keep
  /// everything, this device keeps nothing.
  Future<void> _signOutAndClear() async {
    widget.beforeReplace();
    final afterReplace = widget.afterReplace;
    final token = _settings.googleCalendarRefreshToken ?? '';
    if (token.isNotEmpty) unawaited(GoogleTokenManager().revoke(token));
    final done =
        await AppDataService().resetAllDataToPristine(keepCalendarEvents: true);
    await afterReplace();
    if (!mounted) return;
    done
        ? AppToast.showSuccess(context,
            tr('Ви вийшли, пристрій очищено', 'Signed out, the device is cleared'))
        : AppToast.showError(
            context,
            tr('Не все вдалося очистити. Спробуйте повне скидання в «Копія та дані».',
                'Not everything was cleared. Try the factory reset in Backup.'));
  }

  Future<void> _signInCloud() async {
    setState(() => _isSigningInCloud = true);
    final err = await CloudAuthService().signIn();
    if (!mounted) return;
    setState(() => _isSigningInCloud = false);
    if (err == null) {
      if (CloudAuthService().isSignedIn) {
        AppToast.showSuccess(
            context, tr('Синхронізацію увімкнено', 'Sync is on'));
      }
    } else if (err != 'cancel') {
      AppToast.showError(context, err);
    }
  }

  Future<void> _syncCloudNow() async {
    final syncService = SyncService();
    final waitSeconds = syncService.checkSyncRateLimitSeconds();
    if (waitSeconds > 0) {
      AppToast.show(
        context,
        tr('Зачекайте $waitSeconds с перед наступною синхронізацією',
            'Wait $waitSeconds s before the next sync'),
      );
      return;
    }
    syncService.recordSyncAttempt();
    setState(() => _isSyncingCloud = true);
    try {
      final err = await syncService.checkConnection();
      if (err != null) {
        if (mounted) AppToast.showError(context, err);
        return;
      }
      final counts = await syncService.syncAll();
      final total = (counts['tasks'] ?? 0) +
          (counts['slots'] ?? 0) +
          (counts['habits'] ?? 0) +
          (counts['logs'] ?? 0) +
          (counts['subjects'] ?? 0); // KPI tasks were left out of the total
      if (!mounted) return;
      if (syncService.lastSyncFailed) {
        // Part of the sync failed: say so, not "Synced: 0".
        AppToast.showError(
          context,
          SyncService.lastError.value ??
              tr('Синхронізація не вдалася, спробуйте пізніше',
                  'Sync failed, try again later'),
        );
      } else {
        AppToast.showSuccess(
          context,
          total == 0
              ? tr('Усе вже синхронізовано', 'Everything is in sync')
              : tr('Синхронізовано: $total', 'Synced: $total'),
        );
      }
    } catch (e) {
      if (mounted) {
        AppToast.showError(context, tr('Помилка синхронізації', 'Sync error'));
      }
    } finally {
      if (mounted) setState(() => _isSyncingCloud = false);
    }
  }

  // 2. Sync Sub-window
  @override
  Widget build(BuildContext context) {
    final st = _settings;
    final target = st.calendarSyncTarget;
    final phone = !kIsWeb && (Platform.isAndroid || Platform.isIOS);
    final googleOk = st.googleCalendarConnected &&
        (st.googleCalendarEmail?.isNotEmpty ?? false);

    Future<void> pickTarget(String t) async {
      if (t == 'device' && !phone) {
        AppToast.show(
            context,
            tr('Календар телефону працює в додатку для Android та iOS. Тут оберіть Google.',
                'The phone calendar works in the Android and iOS app. Choose Google here.'));
        return;
      }
      if (t == 'google' && !googleOk) {
        await widget.onConnectGoogle();
      } else {
        await _calendarService.setCalendarSyncTarget(t);
      }
      ExternalCalendarService().reset();
      _calendarsFuture = null;
      if (mounted) setState(() {});
    }

    Widget field(TextEditingController c, String hint,
            {ValueChanged<String>? onChanged}) =>
        TextField(
          controller: c,
          onChanged: onChanged,
          style: TextStyle(color: AppTheme.text, fontSize: 15),
          decoration: InputDecoration(
            hintText: hint,
            filled: true,
            fillColor: AppTheme.surface,
          ),
        );

    Widget note(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(2, 8, 2, 0),
          child: Text(text,
              style: TextStyle(
                  fontSize: 14, height: 1.45, color: AppTheme.text2)),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DfLabel(tr('Між пристроями', 'Between devices')),
        const SizedBox(height: 8),
        StreamBuilder(
          stream: CloudAuthService().changes,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return note(tr('Помилка стану входу', 'Sign-in state error'));
            }
            final auth = CloudAuthService();
            if (!auth.isSignedIn) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  GoogleSignInButton(
                    busy: _isSigningInCloud,
                    label: tr('Увійти через Google', 'Sign in with Google'),
                    onTap: _isSigningInCloud ? null : _signInCloud,
                  ),
                  if (_isSigningInCloud &&
                      !kIsWeb &&
                      (Platform.isWindows ||
                          Platform.isMacOS ||
                          Platform.isLinux)) ...[
                    const SizedBox(height: 6),
                    Align(
                      alignment: Alignment.centerRight,
                      child: DfLink(
                        tr('Скасувати вхід', 'Cancel sign-in'),
                        onTap: () => CloudAuthService().cancelDesktopSignIn(),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  const PrivacyConsentNote(),
                  note(tr(
                      'Увійдіть тим самим акаунтом на ПК і телефоні: звички, план і задачі синхронізуються самі.',
                      'Sign in with the same account on PC and phone: habits, plan and tasks sync by themselves.')),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DfGroup(
                  children: [
                    DfRow(
                      body: DfRowText(
                        title: tr('Google-акаунт', 'Google account'),
                        subtitle: auth.email,
                        subtitleLines: 1,
                      ),
                      trailing: DfLink(
                        _signingOut
                            ? tr('Виходимо…', 'Signing out…')
                            : tr('Вийти', 'Sign out'),
                        onTap: () async {
                          // A second tap while signing out does nothing.
                          if (_signingOut) return;
                          // One tap must not sign out by mistake.
                          var clear = false;
                          final sure = await showAppDialog<bool>(
                            context: context,
                            builder: (ctx) => DfDialog(
                              title: tr('Вийти з акаунта?', 'Sign out?'),
                              actions: [
                                DfButton(
                                  label: tr('Скасувати', 'Cancel'),
                                  kind: DfButtonKind.secondary,
                                  onTap: () => Navigator.pop(ctx, false),
                                ),
                                DfButton(
                                  label: tr('Вийти', 'Sign out'),
                                  kind: DfButtonKind.danger,
                                  onTap: () => Navigator.pop(ctx, true),
                                ),
                              ],
                              children: [
                                DfText(
                                  tr(
                                    'Зміни спершу підуть у хмару. Дані, ключі ШІ та доступ до календаря лишаються на пристрої, синхронізація зупиниться до наступного входу.',
                                    'Changes go to the cloud first. Data, AI keys and calendar access stay on this device; sync stops until you sign in again.',
                                  ),
                                ),
                                StatefulBuilder(
                                  builder: (ctx, setDialog) => DfRow(
                                    onTap: () =>
                                        setDialog(() => clear = !clear),
                                    body: DfRowText(
                                      title: tr('Очистити цей пристрій',
                                          'Clear this device'),
                                      subtitle: tr(
                                          'Якщо ним користується хтось інший',
                                          'If someone else uses it'),
                                    ),
                                    trailing: DfSwitch(
                                      value: clear,
                                      onChanged: (v) =>
                                          setDialog(() => clear = v),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                          if (sure != true || !mounted || _signingOut) return;
                          setState(() => _signingOut = true);
                          try {
                            // Unsent changes go to this account first: the
                            // next one starts clean. A sync still running
                            // stops itself.
                            var syncFailed = false;
                            try {
                              await SyncService()
                                  .syncAll()
                                  .timeout(const Duration(seconds: 20));
                              if (SyncService().lastSyncFailed) {
                                syncFailed = true;
                              }
                            } catch (_) {
                              syncFailed = true;
                            }
                            if (syncFailed) {
                              if (!context.mounted) return;
                              final proceed = await showAppDialog<bool>(
                                context: context,
                                builder: (ctx) => DfDialog(
                                  title: tr(
                                    'Синхронізація не завершилась',
                                    'Sync did not finish',
                                  ),
                                  actions: [
                                    DfButton(
                                      label: tr('Скасувати', 'Cancel'),
                                      kind: DfButtonKind.secondary,
                                      onTap: () => Navigator.pop(ctx, false),
                                    ),
                                    DfButton(
                                      label: tr('Вийти', 'Sign out'),
                                      kind: DfButtonKind.danger,
                                      onTap: () => Navigator.pop(ctx, true),
                                    ),
                                  ],
                                  children: [
                                    DfText(
                                      clear
                                          ? tr(
                                              'Не всі зміни надіслано в хмару. Якщо вийти й очистити пристрій, вони зникнуть назавжди.',
                                              'Not all changes are in the cloud. If you sign out and clear the device, they are lost for good.',
                                            )
                                          : tr(
                                              'Не вдалося надіслати всі зміни в хмару. Вийти все одно?',
                                              'Could not send all changes to the cloud. Sign out anyway?',
                                            ),
                                    ),
                                  ],
                                ),
                              );
                              if (proceed != true) return;
                            }
                            if (clear) {
                              await _signOutAndClear();
                            } else {
                              await auth.signOut();
                            }
                          } finally {
                            if (mounted) setState(() => _signingOut = false);
                          }
                        },
                      ),
                    ),
                    const SettingsSyncRow(),
                  ],
                ),
                const SizedBox(height: 10),
                ValueListenableBuilder<String?>(
                  valueListenable: SyncService.lastError,
                  builder: (_, err, _) => DfCard(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // A failed sync is not a disaster: the data is here.
                        DfRowText(
                          title: err == null
                              ? tr('Синхронізацію увімкнено', 'Sync is on')
                              : tr('Не синхронізовано', 'Not synced'),
                          subtitle: err == null
                              ? tr('Зміни відправляються самі',
                                  'Changes are sent by themselves')
                              : '$err\n${tr('Зміни збережено на пристрої.', 'Changes are kept on the device.')}',
                          subtitleLines: 5,
                        ),
                        ListenableBuilder(
                          listenable: Listenable.merge([
                            SyncService.tooLarge,
                            CloudKvService.settingsTooBig,
                          ]),
                          builder: (_, _) {
                            final n = SyncService.tooLarge.value;
                            final settings = CloudKvService.settingsTooBig.value;
                            if (n == 0 && !settings) {
                              return const SizedBox.shrink();
                            }
                            return Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: DfText([
                                if (n > 0)
                                  tr('Завеликі для хмари записи: $n. Вони лишаються тільки на цьому пристрої, скоротіть їхні нотатки.',
                                      'Records too large for the cloud: $n. They stay on this device only; make their notes shorter.'),
                                if (settings)
                                  tr('Налаштування завеликі для хмари й не синхронізуються.',
                                      'The settings are too large for the cloud and do not sync.'),
                              ].join('\n')),
                            );
                          },
                        ),
                        const SizedBox(height: 12),
                        DfButton(
                          busy: _isSyncingCloud,
                          kind: err == null
                              ? DfButtonKind.secondary
                              : DfButtonKind.primary,
                          svg: StudyOsSvgIcons.syncArrowsSvg,
                          label: err == null
                              ? tr('Синхронізувати зараз', 'Sync now')
                              : tr('Повторити', 'Try again'),
                          onTap: _isSyncingCloud ? null : _syncCloudNow,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Center(
                  child: DfLink(
                    tr('Видалити акаунт і хмарні дані',
                        'Delete account and cloud data'),
                    color: AppTheme.danger,
                    onTap: () => _deleteCloudAccount(auth),
                  ),
                ),
              ],
            );
          },
        ),
        // Signed in or not: the web app is always signed in here, and a
        // change made offline can still be lost.
        if (kIsWeb)
          ValueListenableBuilder<bool?>(
            valueListenable: RecordStore.webStoragePersisted,
            builder: (_, persisted, _) => persisted != false
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      tr(
                        'Браузер може стерти дані Fiveam після 7 днів без відвідувань. Те, що вже синхронізовано, залишиться в хмарі. Решту збережіть у бекап.',
                        'The browser may clear Fiveam data after 7 days without a visit. Synced data stays in the cloud. Export a backup for the rest.',
                      ),
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.4,
                        color: AppTheme.danger,
                      ),
                    ),
                  ),
          ),
        const SizedBox(height: 24),
        DfLabel(tr('Календар', 'Calendar')),
        const SizedBox(height: 8),
        DfSegmented<String>(
          value: target,
          onChanged: pickTarget,
          items: [
            const DfSeg('google', 'Google'),
            // Windows and web have no phone calendar.
            if (PhoneCalendarService.supported || target == 'device')
              DfSeg('device', tr('Телефон', 'Phone')),
            DfSeg('none', tr('Вимк.', 'Off')),
          ],
        ),
        note(switch (target) {
          'google' => googleOk
              ? tr('Події з Google Календаря видно в плані.',
                  'Google Calendar events show in the plan.')
              : tr('Потрібен вхід у Google.', 'Google sign-in needed.'),
          'device' => tr('Календар телефону, без входу в акаунт.',
              'The phone calendar, no sign-in needed.'),
          _ => tr('Події лише в Fiveam.', 'Events stay in Fiveam.'),
        }),
        if (googleOk && target == 'google') ...[
          const SizedBox(height: 10),
          DfGroup(
            children: [
              DfRow(
                body: DfRowText(
                  title: st.googleCalendarEmail!,
                  subtitle: tr('Акаунт Google', 'Google account'),
                  titleLines: 1,
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DfLink(tr('Змінити', 'Change'),
                        onTap: () => widget.onConnectGoogle(
                            chooseAccount: true)),
                    const SizedBox(width: 14),
                    DfLink(tr('Вийти', 'Sign out'),
                        color: AppTheme.danger,
                        onTap: widget.onDisconnectGoogle),
                  ],
                ),
              ),
            ],
          ),
        ],
        if (target == 'google' || (target == 'device' && phone)) ...[
          const SizedBox(height: 10),
          DfFoldCard(
            title: tr('Календарі', 'Calendars'),
            subtitle: tr('Які показувати в плані', 'Which to show in the plan'),
            open: _calendarsOpen,
            onToggle: () => setState(() => _calendarsOpen = !_calendarsOpen),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: FutureBuilder<List<CalendarInfo>>(
                // Only once the list is opened: a closed fold still builds
                // its child, and the request must not run on every visit.
                future: _calendarsOpen
                    ? (_calendarsFuture ??=
                        ExternalCalendarService().loadCalendars())
                    : null,
                builder: (context, snap) {
                  final list = snap.data ?? const <CalendarInfo>[];
                  if (snap.connectionState != ConnectionState.done &&
                      list.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.all(14),
                      child: Text(
                          tr('Завантаження календарів…', 'Loading calendars…'),
                          style:
                              TextStyle(fontSize: 14, color: AppTheme.text2)),
                    );
                  }
                  if (list.isEmpty) {
                    final needsSignIn = ExternalCalendarService().issue ==
                        CalendarIssue.needsSignIn;
                    return Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                                needsSignIn
                                    ? tr('Спершу увійдіть у Google Календар вище.',
                                        'Sign in to Google Calendar above first.')
                                    : tr('Календарів не знайдено',
                                        'No calendars found'),
                                style: TextStyle(
                                    fontSize: 14, color: AppTheme.text2)),
                          ),
                          // An empty list can be a network error: load
                          // it again on request (the result is cached).
                          if (!needsSignIn)
                            DfLink(
                              tr('Повторити', 'Retry'),
                              onTap: () =>
                                  setState(() => _calendarsFuture = null),
                            ),
                        ],
                      ),
                    );
                  }
                  final svc = ExternalCalendarService();
                  // The service notifies as soon as a calendar is switched,
                  // so the switches move at once (the events reload after).
                  return ListenableBuilder(
                    listenable: svc,
                    builder: (context, _) => Column(
                    children: [
                      for (final c in list)
                        DfRow(
                          key: ValueKey('cal_${c.id}'),
                          padding: const EdgeInsets.fromLTRB(4, 0, 14, 0),
                          onTap: () => svc.setCalendarVisible(
                              c.id, svc.isHidden(c.id)),
                          leading: DfCheckbox(
                            value: !svc.isHidden(c.id),
                            size: 22,
                            color: c.color != null
                                ? Color(c.color!)
                                : AppTheme.accentFill,
                            colorBorder: true,
                            onTap: () => svc.setCalendarVisible(
                                c.id, svc.isHidden(c.id)),
                          ),
                          body: DfRowText(
                            title: c.name,
                            titleLines: 1,
                            titleWeight: FontWeight.w500,
                          ),
                        ),
                    ],
                    ),
                  );
                },
              ),
            ),
          ),
        ],
        if (target != 'none') ...[
          const SizedBox(height: 10),
          DfGroup(
            children: [
              DfRow(
                onTap: () async {
                  final upd = _settings.copyWith(
                      googleCalendarSync: !_settings.googleCalendarSync);
                  await _settingsService.saveSettings(upd);
                  if (mounted) setState(() {});
                },
                body: DfRowText(
                  title: tr('Додавати план у календар', 'Add plan to calendar'),
                  subtitle: tr('Нові пункти розкладу зʼявляються в календарі',
                      'New schedule items appear in the calendar'),
                ),
                trailing: DfSwitch(
                  value: st.googleCalendarSync,
                  onChanged: (v) async {
                    final upd = _settings.copyWith(googleCalendarSync: v);
                    await _settingsService.saveSettings(upd);
                    if (mounted) setState(() {});
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          DfButton(
            expand: true,
            kind: DfButtonKind.secondary,
            svg: StudyOsSvgIcons.syncArrowsSvg,
            label: tr('Синхронізувати план зараз', 'Sync plan now'),
            onTap: widget.onSyncGoogle,
          ),
        ],
        const SizedBox(height: 26),
        const DfLabel('Obsidian'),
        const SizedBox(height: 8),
        field(
          widget.vaultController,
          tr('Шлях до Obsidian Vault', 'Obsidian vault path'),
          onChanged: (val) {
            widget.onFieldEdited();
          },
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: DfButton(
                kind: DfButtonKind.secondary,
                label: tr('Відкрити', 'Open'),
                svg: StudyOsSvgIcons.externalLinkSvg,
                onTap: () => _once(_launchDirectObsidianApp),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: DfButton(
                kind: DfButtonKind.secondary,
                label: tr('Зберегти звіт', 'Save report'),
                svg: StudyOsSvgIcons.downloadTraySvg,
                onTap: () => _once(_triggerObsidianExport),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
