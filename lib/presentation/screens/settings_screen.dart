import 'dart:async';
import '../widgets/feedback_panel.dart';
import '../widgets/privacy_link.dart';
import '../../data/services/feedback_service.dart';
import '../../data/services/external_calendar_service.dart';
import '../widgets/df_ui.dart';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import '../../core/localization/app_strings.dart';
import '../../core/localization/date_names.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/planner_entities.dart';
import '../../data/services/ai_consent.dart';
import '../../data/services/gemini_voice_service.dart';
import '../../data/services/settings_service.dart';
import '../../data/services/kpi_schedule_service.dart';
import '../../data/services/google_calendar_service.dart';
import '../../data/services/habits_storage_service.dart';
import '../../data/services/tasks_storage_service.dart';
import '../../data/services/sync_service.dart';
import '../widgets/app_toast.dart';
import '../widgets/app_confirm_dialog.dart';
import '../widgets/study_os_svg_icons.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/utils/time_format.dart';
import '../../core/utils/pending_saves.dart';
import 'settings/barriers_window.dart';
import 'settings/alarms_window.dart';
import 'settings/language_window.dart';
import 'settings/backup_window.dart';
import 'settings/time_theme_windows.dart';
import 'settings/ai_window.dart';
import 'settings/zoom_window.dart';
import 'settings/sync_window.dart';
import 'settings/archived_habits_window.dart';
import '../../core/utils/error_log.dart';
import '../../core/utils/text_fold.dart';

class SettingsScreen extends StatefulWidget {
  final VoidCallback? onBack;
  final String? initialWindow;
  final bool autoOpenGoogleDialog;

  const SettingsScreen({
    super.key,
    this.onBack,
    this.initialWindow,
    this.autoOpenGoogleDialog = false,
  });

  /// System "back" while Settings is open: the shell asks this first. It
  /// returns true when Settings went up one level (a section was open), so
  /// the shell keeps Settings open; false means "close Settings".
  static bool Function()? backHandler;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final SettingsService _settingsService = SettingsService();
  final KpiScheduleService _kpiService = KpiScheduleService();
  final GoogleCalendarService _calendarService = GoogleCalendarService();

  UserSettings _settings = UserSettings();
  Map<String, String> _zoomLinks = {};
  List<String> _groupSubjects = [];
  List<KpiLesson> _rawGroupLessons = [];
  List<KpiLesson> _customLessons = [];
  bool _isLoading = true;
  bool _isResolvingGroup = false;

  // Active sub-window: null = Hub Menu, 'kpi_group', 'zoom', 'sync', 'alarms', 'barriers', 'time', 'theme', 'language', 'ai', 'backup', 'archived_habits'
  String? _activeWindow;


  /// Last "group field is empty" state the screen was built with.
  bool _groupInputWasEmpty = true;

  final TextEditingController _groupInputController = TextEditingController();
  final TextEditingController _aiKeyController = TextEditingController();
  final TextEditingController _vaultController = TextEditingController();
  bool _subjectsOpen = false;

  @override
  void initState() {
    super.initState();
    _activeWindow = widget.initialWindow;
    SettingsScreen.backHandler = _systemBack;
    PendingSaves.add(_flushFieldJob);
    if (widget.autoOpenGoogleDialog) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _showConnectGoogleCalendarDialog();
      });
    }
    _settingsService.addListener(_onSettingsChanged);
    // Show the screen at once from cached settings; network data fills in later.
    final cached = _settingsService.cachedSettings;
    _settings = cached;
    _groupInputController.text = cached.groupCode;
    _aiKeyController.text = cached.geminiApiKey ?? '';
    _vaultController.text = cached.obsidianVaultPath ?? '';
    _isLoading = false;
    _loadSettings();
  }

  bool _navBack = false;
  bool _connectingGoogle = false;


  /// Text fields (Obsidian path, AI key) save 500 ms after the
  /// last key, not on every key: each save writes the store and rebuilds
  /// every screen that listens to the settings.
  Timer? _fieldSaveTimer;

  void _scheduleFieldSave() {
    _fieldSaveTimer?.cancel();
    _fieldSaveTimer =
        Timer(const Duration(milliseconds: 500), _flushFieldSave);
  }

  /// Drops a waiting field save: a restore or reset replaces the data, and
  /// the old field values must not be written over it.
  void _cancelFieldSave() {
    _fieldSaveTimer?.cancel();
    _fieldSaveTimer = null;
  }

  /// [_flushFieldSave] for PendingSaves (the app is closing).
  Future<void> _flushFieldJob() async => _flushFieldSave();

  /// A restore or reset replaced the data: the fields show the new values
  /// (or the next save writes the old ones back), and zoom links, custom
  /// lessons and group lists are read again.
  Future<void> _afterDataReplaced() async {
    final s = await _settingsService.getSettings();
    if (!mounted) return;
    setState(() {
      _settings = s;
      _groupInputController.text = s.groupCode;
      _aiKeyController.text = s.geminiApiKey ?? '';
      _vaultController.text = s.obsidianVaultPath ?? '';
    });
    unawaited(_loadSettings());
  }

  /// Saves a waiting field change now (also on leaving the screen).
  void _flushFieldSave() {
    final pending = _fieldSaveTimer;
    if (pending == null) return;
    pending.cancel();
    _fieldSaveTimer = null;
    // From the fields themselves: another settings change in the wait may
    // have replaced _settings with the stored copy.
    // The AI key only in a known form. An empty field deletes nothing: the
    // AI window has its own button for that.
    final aiKey = _aiKeyController.text.trim();
    final aiKeyOk = AiConsent.isKnownKey(aiKey);
    // On top of the stored settings, not this screen's copy: another
    // change in the wait must not be undone.
    final latest = _settingsService.cachedSettings;
    final nextKey = aiKeyOk ? aiKey : latest.geminiApiKey;
    final keptModel = nextKey != null &&
            latest.customAiModel != null &&
            GeminiVoiceService.modelsFor(nextKey).contains(latest.customAiModel)
        ? latest.customAiModel
        : null;
    _settings = latest.copyWith(
      obsidianVaultPath: _vaultController.text.trim(),
      geminiApiKey: nextKey,
      customAiModel: keptModel,
    );
    unawaited(_settingsService.saveSettings(_settings));
  }

  void _openWindow(String? windowKey) {
    // The policy is a web page, not a settings window.
    if (windowKey == 'privacy') {
      openPrivacyPolicy();
      return;
    }
    if (windowKey == 'download') {
      openLatestRelease();
      return;
    }
    if (_activeWindow == windowKey) return;
    setState(() {
      _navBack = windowKey == null;
      _activeWindow = windowKey;
    });
  }

  @override
  void dispose() {
    if (SettingsScreen.backHandler == _systemBack) {
      SettingsScreen.backHandler = null;
    }
    _settingsService.removeListener(_onSettingsChanged);
    PendingSaves.remove(_flushFieldJob);
    // A text change still waiting in the debounce is saved now.
    _flushFieldSave();
    _groupInputController.dispose();
    _aiKeyController.dispose();
    _vaultController.dispose();
    super.dispose();
  }

  void _onSettingsChanged() {
    if (mounted) {
      final latest = _settingsService.cachedSettings;
      setState(() {
        _settings = latest;
        if (!_isResolvingGroup &&
            _groupInputController.text != latest.groupCode) {
          _groupInputController.text = latest.groupCode;
        }
      });
    }
  }

  Future<void> _loadSettings() async {
    final settings = await _settingsService.getSettings();
    final zoomLinks = await _kpiService.getZoomLinks();
    // The permissions are read by their own window (BarriersWindow).
    final customLessons =
        await _kpiService.getCustomLessons(zoomLinks: zoomLinks);

    if (mounted) {
      setState(() {
        _settings = settings;
        _groupInputController.text = settings.groupCode;
        _aiKeyController.text = settings.geminiApiKey ?? '';
        _vaultController.text = settings.obsidianVaultPath ?? '';
        _zoomLinks = zoomLinks;
        _customLessons = customLessons;
        _isLoading = false;
      });
    }

    // The group's classes can need the network (8 s at most): Settings
    // opens at once and the class list fills in when they come.
    final schedule = await _kpiService.fetchSchedule(
      groupId: settings.groupId,
      includeHidden: true,
    );
    final subjects = schedule
        .map((l) => l.name.trim())
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList()
      ..sort(compareUk);
    // The user may have picked another group meanwhile: its classes are
    // loaded by that change, so this older answer is dropped.
    if (mounted && _settings.groupId == settings.groupId) {
      setState(() {
        _rawGroupLessons = schedule;
        _groupSubjects = subjects;
      });
    }
  }

  /// The last group change: an older one that ends later is dropped.
  int _groupOp = 0;

  Future<void> _applyKpiGroupInput(String rawInput) async {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      await _clearKpiGroup();
      return;
    }

    final op = ++_groupOp;
    setState(() => _isResolvingGroup = true);
    try {
      final resolved = await _kpiService.resolveGroupInput(trimmed);
      if (op != _groupOp) return;
      if (resolved == null) {
        if (mounted) {
          setState(() => _isResolvingGroup = false);
          AppToast.showError(
            context,
            _kpiService.groupsRequestFailed
                ? tr(
                    'Групу не вдалося перевірити: КПІ не відповідає або немає інтернету. Спробуйте пізніше.',
                    'The group could not be checked: KPI is not responding or there is no internet. Try again later.',
                  )
                : tr(
                    'Групу не знайдено. Введіть код (напр. МА-61, ІО-61) або лінк schedule.kpi.ua/?groupId=...',
                    'Group not found. Enter a code (e.g. МА-61, ІО-61) or link schedule.kpi.ua/?groupId=...',
                  ),
          );
        }
        return;
      }

      final isDifferentGroup = resolved.groupId != _settings.groupId;
      final updated = _settings.copyWith(
        groupCode: resolved.groupCode,
        groupId: resolved.groupId,
        groupExplicitlySelected: true,
        hiddenSubjects: isDifferentGroup ? const [] : _settings.hiddenSubjects,
      );
      // The schedule first: when it cannot load, the old group stays
      // (it was saved before the load, and a failed load left it half set).
      final lessons = await _kpiService.fetchSchedule(
        groupId: resolved.groupId,
        forceRefresh: true,
        includeHidden: true,
      );
      if (op != _groupOp) return;
      if (_kpiService.scheduleMissing(resolved.groupId)) {
        if (mounted) {
          setState(() => _isResolvingGroup = false);
          AppToast.showError(
            context,
            isDifferentGroup
                ? tr(
                    'Розклад ${resolved.groupCode} не завантажився: КПІ не відповідає або немає інтернету. Групу не змінено.',
                    'The ${resolved.groupCode} schedule did not load: KPI is not responding or there is no internet. The group was not changed.',
                  )
                : tr(
                    'Розклад ${resolved.groupCode} не завантажився: КПІ не відповідає або немає інтернету.',
                    'The ${resolved.groupCode} schedule did not load: KPI is not responding or there is no internet.',
                  ),
          );
        }
        return;
      }
      await _settingsService.saveSettings(updated);
      // The old group's exams leave the calendar.
      if (isDifferentGroup) {
        unawaited(_calendarService.deleteAllExamEvents());
      }
      final customLessons =
          await _kpiService.getCustomLessons(zoomLinks: _zoomLinks);
      final subjects = lessons
          .map((l) => l.name.trim())
          .where((s) => s.isNotEmpty)
          .toSet()
          .toList()
        ..sort(compareUk);

      if (mounted && op == _groupOp) {
        setState(() {
          _settings = updated;
          _groupInputController.text = resolved.groupCode;
          _rawGroupLessons = lessons;
          _customLessons = customLessons;
          _groupSubjects = subjects;
          _isResolvingGroup = false;
        });
        if (_kpiService.scheduleRequestFailed(resolved.groupId)) {
          AppToast.showInfo(
            context,
            tr(
              'КПІ не відповідає або немає інтернету. Показано збережений розклад ${resolved.groupCode}.',
              'KPI is not responding or there is no internet. The saved ${resolved.groupCode} schedule is shown.',
            ),
          );
          return;
        }
        AppToast.showSuccess(
          context,
          tr(
            'Групу збережено: ${resolved.groupCode} (${lessons.length} ${ukPlural(lessons.length, 'пара', 'пари', 'пар')} у розкладі)',
            'Group saved: ${resolved.groupCode} (${lessons.length} ${enPlural(lessons.length, 'class', 'classes')} in schedule)',
          ),
        );
      }
    } catch (e) {
      if (mounted && op == _groupOp) {
        setState(() => _isResolvingGroup = false);
        // The message of our own errors, not the raw exception text.
        final t = '$e';
        AppToast.showError(
            context,
            t.startsWith('Exception: ')
                ? t.substring('Exception: '.length)
                : tr('Не вдалося завантажити розклад групи. Перевірте інтернет.',
                    'Could not load the group schedule. Check the internet.'));
      }
    }
  }

  Future<void> _clearKpiGroup() async {
    final op = ++_groupOp;
    final oldGroupId = _settings.groupId;
    final updated = _settings.copyWith(
      groupCode: '',
      groupId: '',
      groupExplicitlySelected: false,
      hiddenSubjects: const [],
    );
    await _settingsService.saveSettings(updated);
    if (oldGroupId.isNotEmpty) {
      await _kpiService.clearGroupSchedule(groupId: oldGroupId);
      unawaited(_calendarService.deleteAllExamEvents());
    }
    final customLessons =
        await _kpiService.getCustomLessons(zoomLinks: _zoomLinks);
    if (mounted && op == _groupOp) {
      setState(() {
        _settings = updated;
        _groupInputController.clear();
        _rawGroupLessons = customLessons;
        _customLessons = customLessons;
        _groupSubjects = customLessons
            .map((l) => l.name.trim())
            .where((s) => s.isNotEmpty)
            .toSet()
            .toList()
          ..sort(compareUk);
        _isResolvingGroup = false;
      });
      AppToast.showSuccess(
        context,
        tr('Групу та розклад видалено', 'Group and schedule removed'),
      );
    }
  }


  Future<void> _triggerGoogleCalendarSync() async {
    final hasPerm = await _calendarService.hasCalendarPermissions();
    if (!hasPerm) {
      if (mounted) {
        AppToast.show(
          context,
          tr('Надайте дозвіл на доступ до календаря в налаштуваннях пристрою',
              'Please grant calendar permission in device settings'),
        );
      }
      return;
    }

    final total = await TasksStorageService()
        .syncPlanWithDeviceCalendar(includeTomorrow: true);
    if (mounted) {
      final calName = _settings.calendarSyncTarget == 'google'
          ? tr('Google Календарі', 'Google Calendar')
          : tr('календарі телефону', 'the phone calendar');
      AppToast.showSuccess(
        context,
        total > 0
            ? tr(
                'Синхронізацію завершено. Оновлено $total '
                    '${ukPlural(total, 'подію', 'події', 'подій')} у $calName',
                'Sync finished. Updated $total plan '
                    '${enPlural(total, 'event', 'events')} in $calName')
            : tr('Календар успішно синхронізовано!',
                'Calendar successfully synced!'),
      );
    }
  }

  Future<void> _showConnectGoogleCalendarDialog(
      {bool chooseAccount = false}) async {
    // On a phone and on the web a second tap must not open a second sign-in.
    // On a computer it starts a new one: the old browser tab may be closed.
    final desktop = !kIsWeb && !Platform.isAndroid && !Platform.isIOS;
    if (_connectingGoogle && !desktop) return;
    _connectingGoogle = true;
    final GoogleAuthResult result;
    try {
      result = await _calendarService.signInWithOfficialGoogle(
          chooseAccount: chooseAccount);
    } finally {
      _connectingGoogle = false;
    }

    if (!mounted) return;

    if (result.isSuccess) {
      await _calendarService.setCalendarSyncTarget('google');
      ExternalCalendarService().reset();
      final upd = _settingsService.cachedSettings;
      setState(() => _settings = upd);
      if (!mounted) return;
      AppToast.showSuccess(
        context,
        tr(
          'Google Календар підключено: ${result.email}',
          'Google Calendar connected: ${result.email}',
        ),
      );
      // Automatically sync today and tomorrow schedule to Google Calendar
      unawaited(_triggerGoogleCalendarSync());
    } else if (result.isCancelled) {
      // User dismissed the official Google account chooser
    } else {
      await _showOAuthHelpDialog(result.errorMessage);
    }
  }

  /// Explains why Google sign-in failed and what to fix in Google Cloud.
  Future<void> _showOAuthHelpDialog(String? errorMessage) async {
    final raw = errorMessage ?? '';
    final low = raw.toLowerCase();
    final String title;
    final String text;
    Uri? link;
    if (low.contains('calendar api') ||
        low.contains('calendar-json') ||
        low.contains('calendar.googleapis')) {
      title = tr('Увімкніть Calendar API', 'Enable the Calendar API');
      text = tr(
          'Увімкніть Google Calendar API у Google Cloud і спробуйте ще раз.',
          'Enable the Google Calendar API in Google Cloud and try again.');
      link = Uri.parse(
          'https://console.cloud.google.com/apis/library/calendar-json.googleapis.com');
    } else if (low.contains('access_denied') || low.contains('403')) {
      title = tr('Google заблокував вхід', 'Google blocked sign-in');
      text = tr(
          'Проєкт у Google Cloud у режимі Testing. Додайте свою пошту в Test users (OAuth consent screen).',
          'The Google Cloud project is in Testing. Add your email to Test users (OAuth consent screen).');
      link = Uri.parse(
          'https://console.cloud.google.com/apis/credentials/consent');
    } else {
      title = tr('Не вдалося увійти в Google', 'Google sign-in failed');
      text = raw.isEmpty ? tr('Спробуйте ще раз.', 'Try again.') : raw;
    }
    await showDfSheet(
      context,
      builder: (ctx) => DfSheetBody(
        title: title,
        children: [
          Text(text,
              style:
                  TextStyle(fontSize: 14, height: 1.45, color: AppTheme.text2)),
          if (link != null)
            DfButton(
              expand: true,
              svg: StudyOsSvgIcons.externalLinkSvg,
              label: tr('Відкрити Google Cloud', 'Open Google Cloud'),
              onTap: () async {
                // No browser or a blocked link must not throw into the UI.
                try {
                  await launchUrl(link!, mode: LaunchMode.externalApplication);
                } catch (e) {
                  ErrorLog.note('OAUTH HELP LINK', e);
                }
              },
            ),
          DfButton(
            expand: true,
            kind: DfButtonKind.secondary,
            label: tr('Закрити', 'Close'),
            onTap: () => Navigator.pop(ctx),
          ),
        ],
      ),
    );
  }

  Future<void> _disconnectGoogleCalendar() async {
    await _calendarService.signOutOfficialGoogle();
    // The events and calendar list of that account must not stay shown.
    ExternalCalendarService().reset();
    if (mounted) {
      setState(() => _settings = _settingsService.cachedSettings);
      AppToast.show(
        context,
        tr('Google Календар відключено', 'Google Calendar disconnected'),
      );
    }
  }








  /// One level up: an open section (phone layout) closes first.
  bool _systemBack() {
    if (!mounted || dfIsDesktop(context) || _activeWindow == null) {
      return false;
    }
    _openWindow(null);
    return true;
  }

  void _handleBack() {
    if (_activeWindow != null) {
      _openWindow(null);
    } else {
      if (widget.onBack != null) {
        widget.onBack!();
      } else {
        Navigator.maybePop(context);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final desk = dfIsDesktop(context);
    if (_isLoading) {
      return Scaffold(
        backgroundColor: AppTheme.bg,
        body: Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(
                strokeWidth: 2.5, color: AppTheme.primaryAccent),
          ),
        ),
      );
    }
    final canLeave = widget.onBack == null && Navigator.of(context).canPop();

    if (desk) {
      final key = _activeWindow ?? 'theme';
      return Scaffold(
        backgroundColor: AppTheme.bg,
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(32, 22, 32, 48),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1020),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    DfEnter(
                      child: DfHeader(
                        title: AppStrings.settings,
                        subtitle: FeedbackService.appVersion,
                        onBack: canLeave
                            ? () {
                                if (widget.onBack != null) {
                                  widget.onBack!();
                                } else {
                                  Navigator.maybePop(context);
                                }
                              }
                            : null,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 340,
                          child: DfEnter(
                              index: 1, child: _buildHubMenu(current: key)),
                        ),
                        const SizedBox(width: 28),
                        Expanded(
                          child: DfSwitcher(
                            offset: const Offset(0, 8),
                            child: Column(
                              key: ValueKey('win_$key'),
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  _getWindowTitle(key),
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: -0.2,
                                    color: AppTheme.text,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                _buildWindowFor(key),
                              ],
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

    final title = _activeWindow == null
        ? AppStrings.settings
        : _getWindowTitle(_activeWindow!);
    final page = KeyedSubtree(
      key: ValueKey('page_${_activeWindow ?? 'hub'}'),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DfHeader(title: title, onBack: _handleBack),
            const SizedBox(height: 14),
            _buildActiveWindowContent(),
          ],
        ),
      ),
    );
    final dir = _navBack ? -1.0 : 1.0;
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: AnimatedSwitcher(
          duration: AppMotion.of(context, const Duration(milliseconds: 280)),
          reverseDuration: const Duration(milliseconds: 160),
          switchInCurve: AppMotion.easeOut,
          switchOutCurve: Curves.easeIn,
          layoutBuilder: (current, previous) => Stack(
            children: [...previous, ?current],
          ),
          transitionBuilder: (child, anim) {
            final incoming = child.key == page.key;
            return FadeTransition(
              opacity: anim,
              child: AnimatedBuilder(
                animation: anim,
                child: child,
                builder: (_, c) => Transform.translate(
                  offset:
                      Offset((incoming ? 22 : -22) * dir * (1 - anim.value), 0),
                  child: c,
                ),
              ),
            );
          },
          child: page,
        ),
      ),
    );
  }

  Widget _buildActiveWindowContent() {
    if (_activeWindow == null) return _buildHubMenu();
    return _buildWindowFor(_activeWindow!);
  }

  Widget _buildWindowFor(String key) {
    switch (key) {
      case 'kpi_group':
        return _buildKpiGroupWindow();
      case 'zoom':
        return ZoomWindow(
          links: _zoomLinks,
          groupSubjects: _groupSubjects,
          onLinksChanged: (l) => setState(() => _zoomLinks = l),
        );
      case 'sync':
        return SyncWindow(
            vaultController: _vaultController,
            onFieldEdited: _scheduleFieldSave,
            onConnectGoogle: _showConnectGoogleCalendarDialog,
            onDisconnectGoogle: _disconnectGoogleCalendar,
            onSyncGoogle: _triggerGoogleCalendarSync,
            beforeReplace: _cancelFieldSave,
            afterReplace: _afterDataReplaced,
          );
      case 'alarms':
        return const AlarmsWindow();
      case 'barriers':
        return const BarriersWindow();
      case 'time':
        return const TimeWindow();
      case 'theme':
        return const ThemeWindow();
      case 'language':
        return const LanguageWindow();
      case 'ai':
        return AiWindow(
            keyController: _aiKeyController,
            onKeyEdited: _scheduleFieldSave,
            cancelKeySave: _cancelFieldSave,
          );
      case 'backup':
        return BackupWindow(
            showTitle: AppStrings.windowBackup !=
                _getWindowTitle(_activeWindow ?? 'theme'),
            beforeReplace: _cancelFieldSave,
            afterReplace: _afterDataReplaced,
          );
      case 'archived_habits':
        return const ArchivedHabitsWindow();
      case 'feedback':
        return const FeedbackPanel();
    }
    return _buildHubMenu();
  }

  /// Current value shown on the right side of a settings row.
  String _hubValue(String key) {
    final st = _settings;
    switch (key) {
      case 'kpi_group':
        return st.groupCode.isNotEmpty
            ? st.groupCode
            : tr('Не обрано', 'Not set');
      case 'zoom':
        final links =
            _zoomLinks.values
                .where((v) => v.trim().isNotEmpty && v.trim() != '__NONE__')
                .length;
        return links == 0 ? tr('Немає', 'None') : '$links';
      case 'theme':
        return AppTheme.paletteId == 'auto'
            ? tr('Системна', 'System')
            : AppTheme.currentPalette.localizedName;
      case 'language':
        return st.language == 'en' ? 'English' : 'Українська';
      case 'ai':
        return (st.geminiApiKey ?? '').trim().isNotEmpty
            ? tr('Свій ключ', 'Own key')
            : tr('Немає ключа', 'No key');
      case 'alarms':
        return st.alarmLeadMinutes == 0
            ? tr('В час події', 'At start')
            : tr('за ${leadTimeLabel(st.alarmLeadMinutes)}',
                '${leadTimeLabel(st.alarmLeadMinutes)} before');
      case 'time':
        return hhmm(st.dayStartHour, st.dayStartMinute);
      case 'sync':
        return switch (st.calendarSyncTarget) {
          'google' => 'Google',
          'device' => tr('Телефон', 'Phone'),
          _ => SyncService().isConfigured
              ? tr('Онлайн', 'Online')
              : tr('Вимкнено', 'Off'),
        };
      case 'archived_habits':
        final n = HabitsStorageService().archivedHabits.length;
        return n == 0 ? tr('Порожньо', 'Empty') : '$n';
    }
    return '';
  }

  String _getWindowTitle(String windowKey) {
    switch (windowKey) {
      case 'kpi_group':
        return AppStrings.windowGroup;
      case 'zoom':
        return AppStrings.windowZoom;
      case 'sync':
        return AppStrings.windowSync;
      case 'alarms':
        return AppStrings.windowAlarms;
      case 'barriers':
        return AppStrings.windowBarriers;
      case 'time':
        return AppStrings.windowTime;
      case 'theme':
        return AppStrings.windowTheme;
      case 'language':
        return AppStrings.windowLanguage;
      case 'ai':
        return AppStrings.windowAi;
      case 'backup':
        return AppStrings.windowBackup;
      case 'archived_habits':
        return AppStrings.windowArchivedHabits;
      case 'feedback':
        return tr('Звʼязок', 'Contact');
      default:
        return AppStrings.settings;
    }
  }

  Widget _buildHubMenu({String? current}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildSettingsGroup(
          current: current,
          title: tr('Навчання', 'Education'),
          items: [
            (
              key: 'kpi_group',
              title: AppStrings.windowGroup,
              svg: StudyOsSvgIcons.graduationCapSvg
            ),
            (
              key: 'zoom',
              title: AppStrings.windowZoom,
              svg: StudyOsSvgIcons.videoCameraSvg
            ),
          ],
        ),
        _buildSettingsGroup(
          current: current,
          title: tr('Вигляд', 'Appearance'),
          items: [
            (
              key: 'theme',
              title: AppStrings.windowTheme,
              svg: StudyOsSvgIcons.paletteSvg
            ),
            (
              key: 'language',
              title: AppStrings.windowLanguage,
              svg: StudyOsSvgIcons.globeSvg
            ),
          ],
        ),
        _buildSettingsGroup(
          current: current,
          title: tr('Система', 'System'),
          items: [
            (
              key: 'ai',
              title: AppStrings.windowAi,
              svg: StudyOsSvgIcons.micSvg
            ),
            // Android permissions exist only on Android.
            if (!kIsWeb && Platform.isAndroid)
              (
                key: 'barriers',
                title: AppStrings.windowBarriers,
                svg: StudyOsSvgIcons.shieldLockSvg
              ),
            // The web shows no reminders: its notification settings would
            // change nothing.
            if (!kIsWeb)
              (
                key: 'alarms',
                title: AppStrings.windowAlarms,
                svg: StudyOsSvgIcons.bellAlertSvg
              ),
            (
              key: 'time',
              title: AppStrings.windowTime,
              svg: StudyOsSvgIcons.clockHourSvg
            ),
          ],
        ),
        _buildSettingsGroup(
          current: current,
          title: tr('Дані', 'Data'),
          items: [
            (
              key: 'sync',
              title: AppStrings.windowSync,
              svg: StudyOsSvgIcons.syncArrowsSvg
            ),
            (
              key: 'archived_habits',
              title: AppStrings.windowArchivedHabits,
              svg: StudyOsSvgIcons.archiveBoxSvg
            ),
            (
              key: 'backup',
              title: AppStrings.windowBackup,
              svg: StudyOsSvgIcons.downloadTraySvg
            ),
          ],
        ),
        _buildSettingsGroup(
          current: current,
          title: tr('Підтримка', 'Support'),
          items: [
            // Only the web: elsewhere the app is already installed.
            if (kIsWeb)
              (
                key: 'download',
                title: tr('Завантажити застосунок', 'Download the app'),
                svg: StudyOsSvgIcons.downloadTraySvg
              ),
            (
              key: 'feedback',
              title: tr('Звʼязок', 'Contact'),
              svg: StudyOsSvgIcons.sendSvg
            ),
            (
              key: 'privacy',
              title: tr('Політика конфіденційності', 'Privacy Policy'),
              svg: StudyOsSvgIcons.externalLinkSvg
            ),
          ],
        ),
        if (current == null)
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 8),
            child: Text(
              FeedbackService.appVersion,
              textAlign: TextAlign.center,
              style: TextStyle(color: AppTheme.text3, fontSize: 12.5),
            ),
          ),
      ],
    );
  }

  Widget _buildSettingsGroup({
    required String title,
    required List<({String key, String title, String svg})> items,
    String? current,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DfLabel(title),
          const SizedBox(height: 4),
          for (final it in items)
            _buildHubRow(
              title: it.title,
              svg: it.svg,
              value: _hubValue(it.key),
              active: current == it.key,
              onTap: () => _openWindow(it.key),
            ),
        ],
      ),
    );
  }

  Widget _buildHubRow({
    required String title,
    required String svg,
    required VoidCallback onTap,
    String value = '',
    bool active = false,
  }) {
    return Semantics(
      button: true,
      selected: active,
      child: DfPressable(
        onTap: onTap,
        scale: 0.99,
        hover: !active,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          // The desktop list marks the open window.
          padding: EdgeInsets.symmetric(
              horizontal: dfIsDesktop(context) ? 10 : 2, vertical: 8),
          decoration: BoxDecoration(
            color: active ? AppTheme.surface2 : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              StudyOsSvgIcons.icon(svg,
                  size: 23, color: active ? AppTheme.text : AppTheme.text2),
              const SizedBox(width: 17),
              Expanded(
                child: Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 17,
                    height: 1.25,
                    fontWeight: FontWeight.w500,
                    letterSpacing: -0.2,
                    color: AppTheme.text,
                  ),
                ),
              ),
              if (value.isNotEmpty)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 130),
                  child: Padding(
                    padding: const EdgeInsets.only(left: 10),
                    child: Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16,
                        color: AppTheme.text2,
                        fontFeatures: AppTheme.tabular,
                      ),
                    ),
                  ),
                ),
              const SizedBox(width: 6),
              StudyOsSvgIcons.icon(StudyOsSvgIcons.chevronRightSvg,
                  color: AppTheme.text3, size: 19),
            ],
          ),
        ),
      ),
    );
  }

  void _showAddExtraKpiClassDialog() {
    final nameCtrl = TextEditingController();
    final nameShakeKey = GlobalKey<DfShakeState>();
    final teacherCtrl = TextEditingController();
    final roomCtrl = TextEditingController();
    final zoomCtrl = TextEditingController();
    String lessonType = 'Практика';
    String lessonTime = '10:25 - 12:00';
    String lessonDay = 'Пн';
    int weekScope =
        0; // 0 = Щотижня (1 та 2 тиждень), 1 = 1-й тиждень, 2 = 2-й тиждень
    var saving = false;

    showDfSheet<void>(
      context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => DfSheetBody(
          title: tr('Додаткова пара', 'Extra class'),
          showClose: true,
          children: [
            DfShake(
              key: nameShakeKey,
              controller: nameCtrl,
              hint: tr('Додайте назву', 'Add a name'),
              child: DfField(
                controller: nameCtrl,
                label: tr('Предмет', 'Subject'),
                hint: tr('Матаналіз', 'Calculus'),
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: DfDropdown<String>(
                    label: tr('День тижня', 'Day of week'),
                    value: lessonDay,
                    items: [
                      for (var i = 0; i < 6; i++)
                        (
                          DateNames.ukWeekdays[i],
                          tr(
                            DateNames.ukWeekdaysLong[i],
                            DateNames.enWeekdaysLong[i],
                          ),
                        ),
                    ],
                    onChanged: (v) => setModalState(() => lessonDay = v),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DfDropdown<int>(
                    label: tr('Періодичність', 'Frequency'),
                    value: weekScope,
                    items: [
                      (0, tr('Щотижня', 'Every week')),
                      (1, tr('1-й тиждень', 'Week 1')),
                      (2, tr('2-й тиждень', 'Week 2')),
                    ],
                    onChanged: (v) => setModalState(() => weekScope = v),
                  ),
                ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: DfDropdown<String>(
                    label: tr('Тип заняття', 'Class type'),
                    value: lessonType,
                    items: [
                      ('Практика', tr('Практика', 'Practice')),
                      ('Лекція', tr('Лекція', 'Lecture')),
                      ('Лабораторна', tr('Лабораторна', 'Lab')),
                      ('Консультація', tr('Консультація', 'Consultation')),
                      ('Факультатив', tr('Факультатив', 'Elective')),
                    ],
                    onChanged: (v) => setModalState(() => lessonType = v),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DfDropdown<String>(
                    label: tr('Час пари', 'Class time'),
                    value: lessonTime,
                    items: [
                      for (final t in [
                        '08:30 - 10:05',
                        '10:25 - 12:00',
                        '12:20 - 13:55',
                        '14:15 - 15:50',
                        '16:10 - 17:45',
                        '18:05 - 19:40',
                        '19:50 - 21:25',
                      ])
                        (t, t.split(' - ').first),
                    ],
                    onChanged: (v) => setModalState(() => lessonTime = v),
                  ),
                ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: DfField(
                    controller: teacherCtrl,
                    label: tr('Викладач', 'Lecturer'),
                    hint: tr('Необовʼязково', 'Optional'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DfField(
                    controller: roomCtrl,
                    label: tr('Аудиторія', 'Room'),
                    hint: tr('або онлайн', 'or online'),
                  ),
                ),
              ],
            ),
            DfField(
              controller: zoomCtrl,
              label: tr('Посилання Zoom або Meet', 'Zoom or Meet link'),
              hint: 'https://zoom.us/j/…',
              paste: true,
            ),
            DfButton(
              expand: true,
              label: AppStrings.save,
              onTap: () async {
                final name = nameCtrl.text.trim();
                // A second tap while saving would add the class twice.
                if (name.isEmpty) {
                  nameShakeKey.currentState?.shake();
                  return;
                }
                if (saving) return;
                saving = true;
                final times = lessonTime.split(' - ');
                final startTime = times[0];
                final endTime = times.length > 1 ? times[1] : '12:00';
                final weeksToAdd = weekScope == 0 ? [1, 2] : [weekScope];
                final ts = DateTime.now().millisecondsSinceEpoch;

                for (final w in weeksToAdd) {
                  await _kpiService.addCustomLesson(
                    KpiLesson(
                      id: 'custom_${ts}_w$w',
                      name: name,
                      lecturer: teacherCtrl.text.trim().isEmpty
                          ? null
                          : teacherCtrl.text.trim(),
                      type: lessonType,
                      time: startTime,
                      endTime: endTime,
                      day: lessonDay,
                      week: w,
                      location: roomCtrl.text.trim().isEmpty
                          ? null
                          : roomCtrl.text.trim(),
                      zoomUrl: zoomCtrl.text.trim().isEmpty
                          ? null
                          : zoomCtrl.text.trim(),
                      dates: const [],
                    ),
                  );
                }

                final updatedCustom = await _kpiService.getCustomLessons(
                  zoomLinks: _zoomLinks,
                );
                final updatedRaw = await _kpiService.fetchSchedule(
                  groupId: _settings.groupId,
                  includeHidden: true,
                );
                if (mounted) {
                  setState(() {
                    _customLessons = updatedCustom;
                    _rawGroupLessons = updatedRaw;
                    _groupSubjects =
                        updatedRaw
                            .map((l) => l.name.trim())
                            .where((s) => s.isNotEmpty)
                            .toSet()
                            .toList()
                          ..sort(compareUk);
                  });
                }
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) {
                  AppToast.showSuccess(
                    context,
                    tr(
                      'Додаткове заняття збережено в розкладі!',
                      'Extra class added to schedule!',
                    ),
                  );
                }
              },
            ),
          ],
        ),
      ),
    ).whenComplete(() => disposeAfterClose([nameCtrl, teacherCtrl, roomCtrl, zoomCtrl]));
  }

  // 0. KPI Group Selector, Elective Subjects & Extra Classes Window (in Settings ONLY!)
  Widget _buildKpiGroupWindow() {
    final hasGroup = _settings.groupCode.isNotEmpty;
    // Letter case does not count (as in the schedule filter): "АНАЛІЗ" in
    // the list and a stored "Аналіз" are the same subject.
    final hiddenSet =
        _settings.hiddenSubjects.map((s) => s.trim().toLowerCase()).toSet();

    // Detect overlapping elective blocks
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
        _groupSubjects.where((s) => !electiveSubjectsFlat.contains(s)).toList();

    Future<void> toggleSubjectVisibility(String subject, bool visible) async {
      // From the newest list, not the one this build saw: two quick taps
      // before the rebuild must both count.
      final key = subject.trim().toLowerCase();
      final nextHidden = _settings.hiddenSubjects
          .map((s) => s.trim())
          .where((s) => s.toLowerCase() != key)
          .toSet();
      if (!visible) nextHidden.add(subject.trim());
      final upd = _settings.copyWith(hiddenSubjects: nextHidden.toList());
      setState(() => _settings = upd);
      await _settingsService.saveSettings(upd);
    }

    Widget subjectRow(String subj) {
      final visible = !hiddenSet.contains(subj.trim().toLowerCase());
      return DfRow(
        key: ValueKey('subj_$subj'),
        onTap: () => toggleSubjectVisibility(subj, !visible),
        body: DfRowText(title: subj, done: false, titleLines: 2),
        trailing: DfSwitch(
          value: visible,
          onChanged: (v) => toggleSubjectVisibility(subj, v),
        ),
      );
    }

    final empty = _groupInputController.text.trim().isEmpty;
    _groupInputWasEmpty = empty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasGroup) ...[
          DfGroup(
            children: [
              DfRow(
                leading: DfIconTile(StudyOsSvgIcons.graduationCapSvg,
                    color: AppTheme.success),
                body: DfRowText(
                  title: _settings.groupCode,
                  subtitle: tr('Поточна група', 'Current group'),
                ),
                trailing: DfLink(
                  tr('Видалити', 'Remove'),
                  color: AppTheme.danger,
                  onTap: _isResolvingGroup ? null : _clearKpiGroup,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
        ],
        DfLabel(hasGroup
            ? tr('Змінити групу', 'Change group')
            : tr('Ваша група', 'Your group')),
        const SizedBox(height: 8),
        TextField(
          controller: _groupInputController,
          // The screen depends only on "empty or not" (the button below):
          // rebuild when that changes, not on every letter.
          onChanged: (v) {
            final nowEmpty = v.trim().isEmpty;
            if (nowEmpty != _groupInputWasEmpty) {
              setState(() => _groupInputWasEmpty = nowEmpty);
            }
          },
          onSubmitted: (val) => _applyKpiGroupInput(val),
          style: TextStyle(color: AppTheme.text, fontSize: 15),
          decoration: InputDecoration(
            hintText: tr('МА-61нп або посилання schedule.kpi.ua',
                'МА-61нп or a schedule.kpi.ua link'),
            filled: true,
            fillColor: AppTheme.surface,
            suffixIcon: DfIconButton(
              svg: StudyOsSvgIcons.pasteSvg,
              small: true,
              tooltip: tr('Вставити', 'Paste'),
              onTap: () async {
                final clip = await Clipboard.getData(Clipboard.kTextPlain);
                final t = clip?.text?.trim() ?? '';
                if (t.isNotEmpty && mounted) {
                  setState(() => _groupInputController.text = t);
                }
              },
            ),
          ),
        ),
        const SizedBox(height: 10),
        DfButton(
          expand: true,
          busy: _isResolvingGroup,
          kind: empty && hasGroup ? DfButtonKind.danger : DfButtonKind.primary,
          svg: empty && hasGroup
              ? StudyOsSvgIcons.trashSvg
              : StudyOsSvgIcons.refreshSvg,
          label: _isResolvingGroup
              ? tr('Завантаження розкладу…', 'Loading schedule…')
              : empty && hasGroup
                  ? tr('Видалити групу', 'Remove group')
                  : tr('Зберегти та оновити', 'Save & reload'),
          onTap: _isResolvingGroup
              ? null
              : () => _applyKpiGroupInput(_groupInputController.text),
        ),
        const SizedBox(height: 22),
        DfLabel(tr('Розклад', 'Schedule')),
        const SizedBox(height: 8),
        if (_groupSubjects.isNotEmpty) ...[
          DfFoldCard(
            title: tr('Дисципліни', 'Subjects'),
            subtitle: tr(
              '${_groupSubjects.where((s) => !hiddenSet.contains(s.trim().toLowerCase())).length} з ${_groupSubjects.length} у розкладі',
              '${_groupSubjects.where((s) => !hiddenSet.contains(s.trim().toLowerCase())).length} of ${_groupSubjects.length} in the schedule',
            ),
            open: _subjectsOpen,
            onToggle: () => setState(() => _subjectsOpen = !_subjectsOpen),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (electiveGroups.isNotEmpty) ...[
                  _foldNote(tr(
                    'Вибіркові. Залиште увімкненими лише свої.',
                    'Electives. Keep only your own on.',
                  )),
                  for (final g in electiveGroups.values)
                    for (final subj in g) subjectRow(subj),
                  if (mandatorySubjects.isNotEmpty)
                    _foldNote(tr('Обовʼязкові', 'Required')),
                ],
                for (final subj in mandatorySubjects) subjectRow(subj),
                const SizedBox(height: 6),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],
        DfFoldCard(
          title: tr('Додаткові заняття', 'Extra classes'),
          subtitle: _customLessons.isEmpty
              ? tr('Практика чи консультація поза розкладом',
                  'A class that is not in the KPI schedule')
              : tr(
                  '${_customLessons.length} ${ukPlural(_customLessons.length, 'заняття', 'заняття', 'занять')}',
                  '${_customLessons.length} ${_customLessons.length == 1 ? 'class' : 'classes'}'),
          open: _extraOpen,
          onToggle: () => setState(() => _extraOpen = !_extraOpen),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final cl in _customLessons)
                DfRow(
                  key: ValueKey('extra_${cl.id}'),
                  padding: const EdgeInsets.fromLTRB(16, 8, 6, 8),
                  body: DfRowText(
                    title: cl.name,
                    titleLines: 2,
                    subtitle: [
                      _localizedKpiDay(cl.day),
                      '${_hm5(cl.time)}–${_hm5(cl.endTime)}',
                      _localizedKpiType(cl.type),
                      tr('${cl.week}-й тиждень', 'week ${cl.week}'),
                    ].join(' · '),
                  ),
                  trailing: DfIconButton(
                            svg: StudyOsSvgIcons.trashSvg,
                            small: true,
                            tooltip: AppStrings.delete,
                            onTap: () async {
                              final confirmed = await AppConfirmDialog.show(
                                context,
                                title: tr('Ви точно хочете видалити?',
                                    'Are you sure you want to delete?'),
                                message: cl.name,
                              );
                              if (confirmed != true) return;
                              await _kpiService.deleteCustomLesson(cl.id);
                              final updatedCustom = await _kpiService
                                  .getCustomLessons(zoomLinks: _zoomLinks);
                              final updatedRaw =
                                  await _kpiService.fetchSchedule(
                                groupId: _settings.groupId,
                                includeHidden: true,
                              );
                              if (mounted) {
                                setState(() {
                                  _customLessons = updatedCustom;
                                  _rawGroupLessons = updatedRaw;
                                });
                              }
                            },
                  ),
                ),
              DfRow(
                onTap: _showAddExtraKpiClassDialog,
                leading: StudyOsSvgIcons.icon(StudyOsSvgIcons.plusSvg,
                    color: AppTheme.primaryAccent, size: 21),
                body: Text(
                  tr('Додати заняття', 'Add a class'),
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.primaryAccent,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  bool _extraOpen = false;

  static String _hm5(String t) => t.length >= 5 ? t.substring(0, 5) : t;

  static String _localizedKpiDay(String day) {
    final idx = DateNames.ukWeekdays.indexOf(day);
    if (idx < 0) return day;
    return tr(DateNames.ukWeekdays[idx], DateNames.enWeekdays[idx]);
  }

  static String _localizedKpiType(String type) {
    switch (type) {
      case 'Практика':
        return tr('Практика', 'Practice');
      case 'Лекція':
        return tr('Лекція', 'Lecture');
      case 'Лабораторна':
        return tr('Лабораторна', 'Lab');
      case 'Консультація':
        return tr('Консультація', 'Consultation');
      case 'Факультатив':
        return tr('Факультатив', 'Elective');
      default:
        return type;
    }
  }

  Widget _foldNote(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 2),
        child:
            Text(text, style: TextStyle(fontSize: 14, color: AppTheme.text2)),
      );
}
