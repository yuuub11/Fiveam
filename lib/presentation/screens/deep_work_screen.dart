import '../widgets/df_ui.dart';

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/localization/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/planner_entities.dart';
import '../../data/services/deep_work_service.dart';
import '../../data/services/cloud_kv_service.dart';
import '../widgets/app_toast.dart';
import '../widgets/study_os_svg_icons.dart';
import '../widgets/permission_dialogs.dart';
import '../widgets/usage_access_dialog.dart';
import '../../core/utils/error_log.dart';
import '../../core/utils/text_fold.dart';

class DeepWorkScreen extends StatefulWidget {
  final VoidCallback? onOpenSettings;
  final VoidCallback? onOpenVoice;
  final ValueChanged<bool>? onActiveChanged;

  const DeepWorkScreen({
    super.key,
    this.onOpenSettings,
    this.onOpenVoice,
    this.onActiveChanged,
  });

  @override
  State<DeepWorkScreen> createState() => _DeepWorkScreenState();
}

class _DeepWorkScreenState extends State<DeepWorkScreen>
    with WidgetsBindingObserver {
  final DeepWorkService _deepWorkService = DeepWorkService();

  int _selectedMinutes = 50;

  bool _isActive = false;
  // The 1 s countdown redraws only the timer card (ValueListenableBuilder),
  // not the whole screen.
  final ValueNotifier<int> _seconds = ValueNotifier(0);
  int get _secondsRemaining => _seconds.value;
  set _secondsRemaining(int v) => _seconds.value = v;
  DateTime? _sessionEndTime;
  Timer? _sessionTimer;
  bool _completing = false;

  bool _hasOverlayPermission = true;
  bool _batteryUnrestricted = true;
  bool _hasUsagePermission = true;

  static const String _xpKey = DeepWorkService.xpKey;
  int _totalXp = 0;
  static const int _xpPerLevel = 250;

  int get _currentLevel => (_totalXp ~/ _xpPerLevel) + 1;
  int get _xpInCurrentLevel => _totalXp % _xpPerLevel;
  double get _levelProgress => _xpInCurrentLevel / _xpPerLevel;

  String get _levelRankTitle {
    final lvl = _currentLevel;
    if (lvl == 1) return tr('Новачок фокусу', 'Focus Novice');
    if (lvl == 2) return tr('Дослідник потоку', 'Flow Explorer');
    if (lvl == 3) return tr('Майстер концентрації', 'Concentration Master');
    if (lvl == 4) return tr('Архітектор Deep Work', 'Deep Work Architect');
    return tr('Гросмейстер продуктивності', 'Productivity Grandmaster');
  }

  /// Minutes left, rounded up: the session shows minutes only (it ticks
  /// once a minute, also on the lock screen).
  static int _minutesLeft(int totalSeconds) =>
      totalSeconds <= 0 ? 0 : (totalSeconds + 59) ~/ 60;

  String _formatTime(int totalSeconds) => '${_minutesLeft(totalSeconds)}';

  /// The lock screen text: minutes with the unit.
  String _lockTime(int totalSeconds) =>
      '${_minutesLeft(totalSeconds)} ${tr('хв', 'min')}';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Warm the allowed-apps list, so the picker opens without waiting.
    unawaited(_deepWorkService.listApps());
    DeepWorkService.resetSignal.addListener(_onReset);
    CloudKvService.deepWorkChanged.addListener(_loadXp);
    _loadXp();
    _checkPermissions();
    _restoreActiveSessionIfAny();
    // Windows: closing the window during a session asks first.
    if (!kIsWeb &&
        (Platform.isWindows || Platform.isMacOS || Platform.isLinux)) {
      _life = AppLifecycleListener(onExitRequested: _confirmExit);
    }
  }

  AppLifecycleListener? _life;

  Future<AppExitResponse> _confirmExit() async {
    if (!_isActive || !mounted) return AppExitResponse.exit;
    final leave = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => DfDialog(
        title: tr('Закрити під час фокусу?', 'Close during focus?'),
        actions: [
          DfButton(
            label: tr('Залишитися', 'Stay'),
            kind: DfButtonKind.secondary,
            onTap: () => Navigator.pop(ctx, false),
          ),
          DfButton(
            label: tr('Закрити', 'Close'),
            onTap: () => Navigator.pop(ctx, true),
          ),
        ],
        children: [
          DfText(
            tr(
              'Сесія не зупиниться: таймер продовжиться, коли ви знову відкриєте Fiveam.',
              'The session does not stop: the timer goes on when you open Fiveam again.',
            ),
          ),
        ],
      ),
    );
    return leave == true ? AppExitResponse.exit : AppExitResponse.cancel;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkPermissions();
      if (_isActive && _sessionEndTime != null) unawaited(_catchUp());
    } else if (_isActive &&
        (state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden)) {
      _deepWorkService.showLockOverlayNow(_lockTime(_secondsRemaining));
    }
  }

  /// The app came back: the time left is read again.
  Future<void> _catchUp() async {
    final left = await _secondsLeft();
    if (!mounted || !_isActive) return;
    if (left <= 0) {
      await _completeSession();
      return;
    }
    // A ValueNotifier: only the timer text rebuilds, not the screen.
    _secondsRemaining = left;
    // Timers can run late in the background: tick again from now.
    _startTimers();
  }

  /// The wall clock and the steady clock at one moment of the session.
  (DateTime, int)? _clockMark;

  Future<void> _markClock() async {
    final steady = await _deepWorkService.steadyMs();
    _clockMark = steady == null ? null : (DateTime.now(), steady);
  }

  /// Seconds to the end. A changed system clock moves the end with it.
  Future<int> _secondsLeft() async {
    final mark = _clockMark;
    final steady = mark == null ? null : await _deepWorkService.steadyMs();
    final now = DateTime.now();
    final end = _sessionEndTime;
    if (end == null) return 0;
    if (mark == null || steady == null || !identical(mark, _clockMark)) {
      return end.difference(now).inSeconds;
    }
    final fixed = DeepWorkService.endAfterClockChange(
      end: end,
      passedByClock: now.difference(mark.$1),
      passed: Duration(milliseconds: steady - mark.$2),
    );
    if (fixed != end) {
      _sessionEndTime = fixed;
      _clockMark = (now, steady);
      await _deepWorkService.moveActiveEnd(fixed);
    }
    return fixed.difference(now).inSeconds;
  }

  /// App data was reset: drop the running session silently.
  void _onReset() {
    _sessionTimer?.cancel();
    // The data is gone: the emergency-exit dialog must not stay open.
    _closeExitDialog();
    if (!_isActive) return;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    widget.onActiveChanged?.call(false);
    if (mounted) {
      setState(() {
        _isActive = false;
        _sessionEndTime = null;
      });
    }
  }

  /// The stored session is still being read: Start waits for it.
  bool _restoring = true;

  Future<void> _restoreActiveSessionIfAny() async {
    try {
      await _restoreActiveSession();
    } finally {
      _restoring = false;
    }
  }

  Future<void> _restoreActiveSession() async {
    final state = await _deepWorkService.getActiveSessionState();
    // The screen closed during the read: leave the session as it is (the
    // next screen restores it). Going on would stop a running session's
    // lock below.
    if (!mounted) return;
    if (state.endEpochMs != null && state.durationMinutes != null) {
      var end = DateTime.fromMillisecondsSinceEpoch(state.endEpochMs!);
      final full = Duration(minutes: state.durationMinutes!);
      final now = DateTime.now();
      // The clock went back meanwhile: never longer than the session.
      if (end.difference(now) > full) end = now.add(full);
      final remaining = end.difference(now).inSeconds;
      if (remaining > 0) {
        setState(() {
          _selectedMinutes = state.durationMinutes!;
          _sessionEndTime = end;
          _secondsRemaining = remaining;
          _isActive = true;
        });
        widget.onActiveChanged?.call(true);
        // After an app restart the native lock is off: turn it on again.
        unawaited(
          SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
        );
        await _deepWorkService.startLockOverlay(
          timeStr: _lockTime(remaining),
          durationMinutes: state.durationMinutes!,
          endEpochMs: end.millisecondsSinceEpoch,
        );
        await _markClock();
        // Left the tab while the overlay started: no timer for a dead screen.
        if (!mounted) return;
        _startTimers();
      } else {
        // The session ended while the app was closed: it still counts.
        setState(() {
          _selectedMinutes = state.durationMinutes!;
          _sessionEndTime = end;
          _isActive = true;
        });
        await _completeSession();
      }
    }
  }

  Future<void> _loadXp() async {
    final prefs = await SharedPreferences.getInstance();
    final xp = prefs.getInt(_xpKey) ?? 0;
    if (mounted) setState(() => _totalXp = xp);
  }

  Future<void> _resetLevelAndXp() async {
    final confirmed = await showAppDialog<bool>(
      barrierColor: AppTheme.scrim,
      animationStyle: AppTheme.dialogAnimation,
      context: context,
      builder: (ctx) => DfDialog(
        title: tr('Скинути рівень Deep Work?', 'Reset Deep Work Level?'),
        actions: [
          DfButton(
            label: AppStrings.cancel,
            kind: DfButtonKind.secondary,
            onTap: () => Navigator.pop(ctx, false),
          ),
          DfButton(
            label: tr('Скинути', 'Reset'),
            kind: DfButtonKind.danger,
            onTap: () => Navigator.pop(ctx, true),
          ),
        ],
        children: [
          DfText(
            tr(
              'Ваш рівень та накопичений досвід XP буде скинуто до Рівня 1 (0 XP).',
              'Your level and accumulated XP will be reset to Level 1 (0 XP).',
            ),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await _deepWorkService.resetXp();
      unawaited(CloudKvService().pushDeepWork());
      if (mounted) {
        setState(() => _totalXp = 0);
        AppToast.showSuccess(
          context,
          tr('Рівень та XP успішно скинуто до 0!', 'Level and XP reset to 0!'),
        );
      }
    }
  }

  @override
  void dispose() {
    _life?.dispose();
    WidgetsBinding.instance.removeObserver(this);
    DeepWorkService.resetSignal.removeListener(_onReset);
    CloudKvService.deepWorkChanged.removeListener(_loadXp);
    _sessionTimer?.cancel();
    _penaltyTimer?.cancel();
    _seconds.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    if (_isActive) {
      final callback = widget.onActiveChanged;
      if (callback != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          callback(false);
        });
      }
    }
    super.dispose();
  }

  Future<void> _checkPermissions() async {
    if (!kIsWeb && Platform.isAndroid) {
      final overlay = await _deepWorkService.checkOverlayPermission();
      final usage = await _deepWorkService.checkUsageStatsPermission();
      final battery = await _deepWorkService.checkBatteryUnrestricted();
      if (mounted) {
        setState(() {
          _batteryUnrestricted = battery;
          _hasOverlayPermission = overlay;
          _hasUsagePermission = usage;
        });
      }
    }
  }

  /// Once: Android closes a restricted app sooner, and the lock goes with it.
  /// True when the user went to the settings.
  Future<bool> _askBattery() async {
    if (_batteryUnrestricted || !await _deepWorkService.takeBatteryAsk()) {
      return false;
    }
    if (!mounted) return true;
    final ask = await showAppDialog<bool>(
      barrierColor: AppTheme.scrim,
      animationStyle: AppTheme.dialogAnimation,
      context: context,
      builder: (ctx) => DfDialog(
        title: tr('Обмеження батареї', 'Battery limits'),
        actions: [
          DfButton(
            label: tr('Почати так', 'Start anyway'),
            kind: DfButtonKind.secondary,
            onTap: () => Navigator.pop(ctx, false),
          ),
          DfButton(
            label: tr('Відкрити налаштування', 'Open settings'),
            onTap: () => Navigator.pop(ctx, true),
          ),
        ],
        children: [
          DfText(
            tr(
              'Android може закрити Fiveam під час сесії, і блокування зникне. Знайдіть Fiveam у списку й вимкніть оптимізацію батареї.',
              'Android can close Fiveam during a session, and the lock goes away. Find Fiveam in the list and turn battery optimization off.',
            ),
          ),
        ],
      ),
    );
    if (ask != true) return false;
    await _deepWorkService.openBatterySettings();
    return true;
  }

  bool _starting = false;

  Future<void> _startSession() async {
    // A second tap must not start a second session over the first.
    if (_isActive || _starting || _restoring) return;
    _starting = true;
    try {
      await _askAndStart();
    } finally {
      _starting = false;
    }
  }

  Future<void> _askAndStart() async {
    if (!kIsWeb && Platform.isAndroid) {
      await _checkPermissions();
      if (!_hasOverlayPermission) {
        if (!mounted) return;
        final ask = await showAppDialog<bool>(
          barrierColor: AppTheme.scrim,
          animationStyle: AppTheme.dialogAnimation,
          context: context,
          builder: (ctx) => DfDialog(
            title: tr(
              'Дозвіл «Поверх інших додатків»',
              'Display Over Other Apps Permission',
            ),
            actions: [
              DfButton(
                label: tr('Почати без нього', 'Start without it'),
                kind: DfButtonKind.secondary,
                onTap: () => Navigator.pop(ctx, false),
              ),
              DfButton(
                label: tr('Надати дозвіл', 'Grant permission'),
                onTap: () => Navigator.pop(ctx, true),
              ),
            ],
            children: [
              DfText(
                tr(
                  'Щоб Deep Work блокував екран поверх усіх інших додатків під час виходу, увімкніть дозвіл «Відображення поверх інших додатків».',
                  'To allow Deep Work to show a lock screen over all other apps when you leave, please grant "Display over other apps".',
                ),
              ),
            ],
          ),
        );
        if (ask == true) {
          await _deepWorkService.requestOverlayPermission();
          return;
        }
      }
      if (await _askBattery()) return;
    }

    // The permission check above awaits: the tab may be gone now.
    if (!mounted) return;
    final end = DateTime.now().add(Duration(minutes: _selectedMinutes));
    final initialSeconds = _selectedMinutes * 60;

    setState(() {
      _isActive = true;
      _sessionEndTime = end;
      _secondsRemaining = initialSeconds;
    });

    widget.onActiveChanged?.call(true);

    // Fullscreen lock - hide Android navigation & status bar + activate OS overlay/AlwaysOnTop
    unawaited(
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
    );
    final locked = await _deepWorkService.startLockOverlay(
      timeStr: _lockTime(initialSeconds),
      durationMinutes: _selectedMinutes,
      // The stored end is the session's id: the same one as here.
      endEpochMs: end.millisecondsSinceEpoch,
    );

    // Left the tab while the overlay started: no timer for a dead screen
    // (the restore at next open picks the session up).
    if (!mounted) return;
    await _markClock();
    if (!mounted) return;
    _startTimers();
    if (!locked) {
      AppToast.showError(
        context,
        tr(
          'Блокування екрана не ввімкнулося. Таймер працює.',
          'The screen lock did not turn on. The timer is running.',
        ),
      );
    }
  }

  void _startTimers() {
    _sessionTimer?.cancel();

    // One tick a minute, at the moment the shown minute changes (minutes
    // are rounded up, so 49:59 left shows 50 and 49:00 shows 49).
    Future<void> tick() async {
      if (!mounted || !_isActive) return;
      if (_sessionEndTime != null) {
        final timer = _sessionTimer;
        final remaining = await _secondsLeft();
        // Closed, ended or restarted while the clock was read.
        if (!mounted || !_isActive || timer != _sessionTimer) return;
        if (remaining <= 0) {
          unawaited(_completeSession());
          return;
        }
        _secondsRemaining = remaining;
        // Android: the lock screen counts down from the end time itself.
        // Windows needs no update (the app window shows the time).
      } else {
        // No end time known: count here and tell the lock screen.
        _secondsRemaining = math.max(0, _secondsRemaining - 60);
        if (_secondsRemaining == 0) {
          unawaited(_completeSession());
          return;
        }
        unawaited(
            _deepWorkService.updateLockOverlay(_lockTime(_secondsRemaining)));
      }
      final toNext = _secondsRemaining % 60 == 0 ? 60 : _secondsRemaining % 60;
      _sessionTimer = Timer(Duration(seconds: toNext), tick);
    }

    final first = _secondsRemaining % 60 == 0 ? 60 : _secondsRemaining % 60;
    _sessionTimer = Timer(Duration(seconds: first), tick);

    // Note: Do not run periodic bringToFront() on mobile, as it steals focus from system dialogs
    // and causes infinite ping-pong between FlutterActivity and Android's WindowManager.
  }

  Future<void> _completeSession() async {
    // The timer and the resume handler can both reach the end; finish once.
    if (_completing || !_isActive) return;
    _completing = true;
    try {
      await _finishSession();
    } finally {
      _completing = false;
    }
  }

  Future<void> _finishSession() async {
    _closeExitDialog();
    _sessionTimer?.cancel();

    final earnedXp = _selectedMinutes * 10;

    // The session ends at its planned end, even if the app was closed for a
    // while: the record must show when the focus really happened.
    final endedAt = _sessionEndTime ?? DateTime.now();
    final session = DeepWorkSession(
      id: DeepWorkService.sessionIdFor(endedAt),
      taskGoal: tr('Глибокий фокус', 'Deep Focus'),
      durationMinutes: _selectedMinutes,
      completedMinutes: _selectedMinutes,
      startedAt: endedAt.subtract(Duration(minutes: _selectedMinutes)),
      endedAt: endedAt,
      isCompleted: true,
    );

    // Save first, then clear the lock: if the app dies in between, the
    // session is still recorded and the lock is restored at next start.
    var newXp = _totalXp;
    var saved = true;
    try {
      await _deepWorkService.recordSession(session);
      // Added to this device's XP counter (merges with other devices).
      newXp = await _deepWorkService.addXp(earnedXp, sessionId: session.id);
    } catch (e) {
      ErrorLog.note('DEEP WORK SAVE', e);
      saved = false;
    }
    // Not saved (fully): the session stays pending, the next start saves the
    // missing part. Nothing is counted twice, both steps know the session id.
    await _deepWorkService.stopLockOverlay(keepSession: !saved);
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    widget.onActiveChanged?.call(false);
    unawaited(CloudKvService().pushDeepWork());

    if (mounted) {
      final oldLevel = _currentLevel;
      setState(() {
        _isActive = false;
        _sessionEndTime = null;
        _totalXp = newXp;
      });
      final newLevel = _currentLevel;
      final leveledUp = newLevel > oldLevel;

      unawaited(
        showAppDialog(
          barrierColor: AppTheme.scrim,
          context: context,
          animationStyle: AppTheme.dialogAnimation,
          builder: (ctx) => DfDialog(
            title: !saved
                // Not "completed!": the session was not recorded.
                ? tr(
                    'Сесію завершено, але не збережено',
                    'Session ended, but it was not saved',
                  )
                : leveledUp
                ? tr(
                    'НОВИЙ РІВЕНЬ: РІВЕНЬ $newLevel!',
                    'NEW LEVEL: LEVEL $newLevel!',
                  )
                : tr('Сесію успішно завершено!', 'Session completed!'),
            actions: [
              DfButton(
                label: saved
                    ? tr('Забрати нагороду', 'Claim reward')
                    : tr('Зрозуміло', 'OK'),
                onTap: () => Navigator.pop(ctx),
              ),
            ],
            children: [
              DfText(
                tr(
                  'Ви фокусувалися $_selectedMinutes хв без відволікань.',
                  'You stayed focused for $_selectedMinutes min without distractions.',
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: AppTheme.soft(
                    saved ? AppTheme.success : AppTheme.danger,
                  ),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: (saved ? AppTheme.success : AppTheme.danger)
                        .withValues(alpha: 0.4),
                  ),
                ),
                child: Row(
                  children: [
                    StudyOsSvgIcons.icon(
                      StudyOsSvgIcons.habitsSvg,
                      color: saved ? AppTheme.success : AppTheme.danger,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    // The save failed: no XP was added, so none is promised.
                    Flexible(
                      child: Text(
                        saved
                            ? tr(
                                '+$earnedXp XP досвіду отримано!',
                                '+$earnedXp XP earned!',
                              )
                            : tr(
                                'Не вдалося зберегти. Fiveam спробує ще раз після перезапуску.',
                                'Could not save. Fiveam will try again after a restart.',
                              ),
                        style: TextStyle(
                          color: saved ? AppTheme.success : AppTheme.danger,
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (leveledUp) ...[
                Text(
                  '${tr('Новий ранг', 'New rank')}: $_levelRankTitle',
                  style: TextStyle(
                    color: AppTheme.warning,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }
  }

  /// The open emergency-exit dialog and its countdown. A session that ends
  /// while the dialog is open closes it (see [_closeExitDialog]).
  BuildContext? _exitDialogCtx;
  Timer? _penaltyTimer;

  void _closeExitDialog() {
    _penaltyTimer?.cancel();
    _penaltyTimer = null;
    final c = _exitDialogCtx;
    _exitDialogCtx = null;
    if (c != null && c.mounted) Navigator.pop(c);
  }

  void _confirmEmergencyExit() {
    int penaltySeconds = 15;
    Timer? penaltyTimer;

    showAppDialog(
      barrierColor: AppTheme.scrim,
      context: context,
      barrierDismissible: false,
      animationStyle: AppTheme.dialogAnimation,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          _exitDialogCtx = ctx;
          penaltyTimer ??= _penaltyTimer = Timer.periodic(
            const Duration(seconds: 1),
            (t) {
              // The Android back key can close the dialog without the buttons.
              if (!ctx.mounted) {
                t.cancel();
                return;
              }
              if (penaltySeconds > 0) {
                setDialogState(() => penaltySeconds--);
              } else {
                t.cancel();
              }
            },
          );

          return DfDialog(
            title: tr('Аварійний вихід з фокусу', 'Emergency Focus Exit'),
            actions: [
              DfButton(
                label: tr('Перервати', 'Abort'),
                kind: DfButtonKind.danger,
                onTap: penaltySeconds == 0
                    ? () async {
                        penaltyTimer?.cancel();
                        _exitDialogCtx = null;
                        Navigator.pop(ctx);
                        // The session already ended (and was counted), or
                        // is being completed right now (with XP).
                        if (!_isActive || _completing) return;
                        _sessionTimer?.cancel();
                        // Inactive before the first await: the resume
                        // handler must not finish (and reward) an aborted
                        // session in this gap.
                        _isActive = false;
                        await _deepWorkService.stopLockOverlay();
                        unawaited(
                          SystemChrome.setEnabledSystemUIMode(
                            SystemUiMode.edgeToEdge,
                          ),
                        );
                        widget.onActiveChanged?.call(false);
                        if (mounted) {
                          setState(() {
                            _isActive = false;
                            _sessionEndTime = null;
                          });
                          AppToast.showInfo(
                            context,
                            tr(
                              'Сесію перервано. Досвід не нараховано.',
                              'Session aborted. No XP awarded.',
                            ),
                          );
                        }
                      }
                    : null,
              ),
              DfButton(
                label: tr('Повернутись до фокусу', 'Return to focus'),
                onTap: () {
                  penaltyTimer?.cancel();
                  _exitDialogCtx = null;
                  Navigator.pop(ctx);
                },
              ),
            ],
            children: [
              DfText(
                tr(
                  'Досвід (XP) за цю сесію не буде нараховано. Дисципліна тренується подоланням імпульсів.',
                  'XP for this session will not be awarded. Discipline is built by overcoming impulses.',
                ),
              ),
              Center(
                child: Text(
                  penaltySeconds > 0
                      ? tr(
                          'Зачекайте: $penaltySeconds с',
                          'Wait: $penaltySeconds s',
                        )
                      : tr('Ви можете вийти зараз', 'You can exit now'),
                  style: TextStyle(
                    color: penaltySeconds > 0
                        ? AppTheme.warning
                        : AppTheme.success,
                    fontWeight: FontWeight.w600,
                    fontFamily: AppTheme.monoFontFamily,
                    fontFeatures: AppTheme.tabular,
                    fontSize: 16,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    ).whenComplete(() {
      // Every way out of the dialog (buttons, back key) stops the timer.
      penaltyTimer?.cancel();
      if (identical(_penaltyTimer, penaltyTimer)) _penaltyTimer = null;
      _exitDialogCtx = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final desk = dfIsDesktop(context);

    return PopScope(
      // Hidden tabs keep their state; only the visible one may stop "back".
      canPop: !_isActive || !TickerMode.valuesOf(context).enabled,
      onPopInvokedWithResult: (didPop, result) {
        // Flutter calls every PopScope of the route when any of them blocks
        // "back" (for example, the shell closing Settings). Ask only for a
        // running session on the visible tab.
        if (!didPop && _isActive && TickerMode.valuesOf(context).enabled) {
          _confirmEmergencyExit();
        }
      },
      child: Scaffold(
        backgroundColor: AppTheme.bg,
        body: DfPage(
          maxWidth: 560,
          bottomSpace: 40,
          children: [
            _buildHeader(),
            if (!kIsWeb &&
                Platform.isAndroid &&
                (!_hasOverlayPermission ||
                    !_hasUsagePermission ||
                    !_batteryUnrestricted))
              _buildPermissionWarningBanner(),
            if (_isActive)
              DfBanner(
                svg: StudyOsSvgIcons.shieldLockSvg,
                text: AppStrings.screenLockedNotice,
              ),
            _buildLevelLine(),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Center(
                child: ValueListenableBuilder<int>(
                  valueListenable: _seconds,
                  builder: (_, secs, _) => _buildTimerCard(
                    _formatTime(secs),
                    (_selectedMinutes > 0 && _isActive)
                        ? (1.0 - (secs / (_selectedMinutes * 60))).clamp(
                            0.0,
                            1.0,
                          )
                        : 0.0,
                  ),
                ),
              ),
            ),
            DfFold(
              title: '',
              showHeader: false,
              open: !_isActive,
              onToggle: () {},
              child: _buildDurationSelector(),
            ),
            _buildActionControls(),
            if (!desk) const SizedBox(height: 4),
          ],
        ),
      ),
    );
  }

  Widget _buildPermissionWarningBanner() {
    return DfCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DfBanner(
            text: tr(
              'Для блокування екрана під час сесії потрібні дозволи Android',
              'Screen lock during a session needs Android permissions',
            ),
          ),
          if (!_hasOverlayPermission) ...[
            const SizedBox(height: 10),
            DfButton(
              label: tr(
                'Увімкнути «Поверх інших вікон»',
                'Enable "Display over other apps"',
              ),
              svg: StudyOsSvgIcons.layersSvg,
              kind: DfButtonKind.secondary,
              onTap: () async {
                if (!await confirmOverlay(context)) return;
                await _deepWorkService.requestOverlayPermission();
              },
            ),
          ],
          if (!_hasUsagePermission) ...[
            const SizedBox(height: 10),
            DfButton(
              label: tr(
                'Доступ до статистики використання',
                'Usage Access Permission',
              ),
              svg: StudyOsSvgIcons.statsSvg,
              kind: DfButtonKind.secondary,
              onTap: () async {
                if (!await confirmUsageAccess(context)) return;
                await _deepWorkService.requestUsageStatsPermission();
              },
            ),
          ],
          if (!_batteryUnrestricted) ...[
            const SizedBox(height: 10),
            DfButton(
              label: tr('Зняти обмеження батареї', 'Remove battery limits'),
              svg: StudyOsSvgIcons.alertTriangleSvg,
              kind: DfButtonKind.secondary,
              onTap: _deepWorkService.openBatterySettings,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildHeader() {
    return DfHeader(
      title: AppStrings.navDeepWork,
      titleTrailing: Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Text(
          '${tr('рівень', 'level')} $_currentLevel',
          style: TextStyle(fontSize: 15, color: AppTheme.text2),
        ),
      ),
      actions: [
        if (!_isActive)
          MenuAnchor(
            menuChildren: [
              MenuItemButton(
                onPressed: _resetLevelAndXp,
                child: Text(tr('Скинути рівень', 'Reset level')),
              ),
            ],
            builder: (_, menu, _) => DfIconButton(
              svg: StudyOsSvgIcons.moreHorizontalSvg,
              tooltip: tr('Ще', 'More'),
              onTap: () => menu.isOpen ? menu.close() : menu.open(),
            ),
          ),
        if (!dfIsDesktop(context) &&
            widget.onOpenSettings != null &&
            !_isActive)
          DfIconButton(
            svg: StudyOsSvgIcons.settingsGearSvg,
            tooltip: tr('Налаштування', 'Settings'),
            onTap: widget.onOpenSettings,
          ),
      ],
    );
  }

  Widget _buildLevelLine() {
    final style = TextStyle(
      fontSize: 14,
      color: AppTheme.text2,
      fontFeatures: AppTheme.tabular,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 8,
          children: [
            Text(
              _levelRankTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
            Text('$_xpInCurrentLevel / $_xpPerLevel XP', style: style),
          ],
        ),
        const SizedBox(height: 8),
        DfBar(value: _levelProgress, height: 4),
      ],
    );
  }

  Widget _buildTimerCard(String timeStr, double progress) {
    // The ring animates the change itself (one animation, not two nested):
    // one short step a minute while the session runs.
    return SizedBox(
      width: 240,
      height: 240,
      child: RepaintBoundary(
        child: DfRing(
          key: const ValueKey('deep_work_ring'),
          value: 1 - progress,
          size: 240,
          stroke: 8,
          duration: AppMotion.of(context, const Duration(milliseconds: 500)),
          curve: AppMotion.easeOut,
          center: SizedBox(
            width: 200,
            height: 150,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _isActive ? timeStr : _formatTime(_selectedMinutes * 60),
                    style: dfNum(size: 72, height: 1, letterSpacing: -3),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _isActive
                        ? tr('хв залишилось', 'min left')
                        : '${tr('хв', 'min')} · +${_selectedMinutes * 10} XP',
                    style: TextStyle(
                      fontSize: 15,
                      color: AppTheme.text2,
                      fontFeatures: AppTheme.tabular,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDurationSelector() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DfCard(
          padding: const EdgeInsets.all(5),
          child: Row(
            children: [
              for (final m in const [15, 25, 45, 50, 90])
                Expanded(
                  child: DfDayChip(
                    top: '$m',
                    big: true,
                    height: 50,
                    selected: _selectedMinutes == m,
                    semantic: '$m ${AppStrings.minutesShort}',
                    onTap: () => setState(() => _selectedMinutes = m),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        DfGroup(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      AppStrings.fineTune,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                        color: AppTheme.text,
                      ),
                    ),
                  ),
                  _buildStepperBtn(
                    svg: StudyOsSvgIcons.minusSvg,
                    tooltip: tr('Зменшити', 'Decrease'),
                    onTap: _selectedMinutes > 5
                        ? () => setState(() => _selectedMinutes -= 5)
                        : null,
                  ),
                  SizedBox(
                    width: 76,
                    child: Text(
                      '$_selectedMinutes ${AppStrings.minutesShort}',
                      textAlign: TextAlign.center,
                      style: dfNum(size: 16),
                    ),
                  ),
                  _buildStepperBtn(
                    svg: StudyOsSvgIcons.plusSvg,
                    tooltip: tr('Збільшити', 'Increase'),
                    onTap: _selectedMinutes < 180
                        ? () => setState(() => _selectedMinutes += 5)
                        : null,
                  ),
                ],
              ),
            ),
            if (!kIsWeb && Platform.isAndroid)
              DfRow(
                padding: const EdgeInsets.fromLTRB(16, 8, 14, 8),
                onTap: _pickAllowedApps,
                body: DfRowText(
                  title: tr('Дозволені додатки', 'Allowed apps'),
                  titleWeight: FontWeight.w500,
                ),
                trailing: StudyOsSvgIcons.icon(
                  StudyOsSvgIcons.chevronRightSvg,
                  size: 19,
                  color: AppTheme.text3,
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildStepperBtn({
    String? svg,
    String? tooltip,
    required VoidCallback? onTap,
  }) {
    return DfIconButton(
      svg: svg ?? StudyOsSvgIcons.plusSvg,
      tooltip: tooltip,
      filled: true,
      color: AppTheme.text,
      onTap: onTap,
    );
  }

  /// Apps that stay usable from the lock screen during a session.
  Future<void> _pickAllowedApps() async {
    final chosen = {...await _deepWorkService.getAllowedApps()};
    if (!mounted) return;
    // Apps allowed when the sheet opens go on top. Toggles in this sheet do
    // not move rows; the new order shows the next time the sheet opens.
    final allowedAtOpen = {...chosen};
    // The sheet opens at once; the list fills in when it is ready.
    List<({String package, String label})>? apps;
    var started = false;
    var query = '';
    await showDfSheet<void>(
      context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          if (!started) {
            started = true;
            _deepWorkService.listApps().then((list) {
              final sorted = DeepWorkService.orderAllowedFirst(
                list,
                allowedAtOpen,
                packageOf: (a) => a.package,
                labelOf: (a) => a.label,
              );
              if (ctx.mounted) setSheet(() => apps = sorted);
            });
          }
          final shown = (apps ?? const <({String package, String label})>[])
              .where((a) => searchKey(a.label).contains(searchKey(query)))
              .toList();
          return DfSheetBody(
            title: tr('Дозволені додатки', 'Allowed apps'),
            subtitle: tr(
              'Їх можна відкрити з екрана блокування.',
              'You can open them from the lock screen.',
            ),
            children: [
              TextField(
                onChanged: (v) => setSheet(() => query = v),
                style: TextStyle(color: AppTheme.text, fontSize: 15),
                decoration: InputDecoration(hintText: tr('Пошук', 'Search')),
              ),
              if (apps == null)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Center(
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.4,
                        color: AppTheme.primaryAccent,
                      ),
                    ),
                  ),
                )
              else if (apps!.isEmpty)
                Text(
                  tr(
                    'Не вдалося отримати список додатків.',
                    'Could not get the app list.',
                  ),
                  style: TextStyle(color: AppTheme.text2),
                ),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(ctx).height * 0.5,
                ),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: shown.length,
                  itemBuilder: (_, i) {
                    final a = shown[i];
                    final on = chosen.contains(a.package);
                    return DfRow(
                      onTap: () => setSheet(
                        () => on
                            ? chosen.remove(a.package)
                            : chosen.add(a.package),
                      ),
                      leading: _AppIcon(package: a.package),
                      body: DfRowText(title: a.label, titleLines: 1),
                      trailing: DfSwitch(
                        value: on,
                        onChanged: (v) => setSheet(
                          () => v
                              ? chosen.add(a.package)
                              : chosen.remove(a.package),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
    await _deepWorkService.setAllowedApps(chosen.toList());
    if (mounted && chosen.isNotEmpty && !_hasUsagePermission) {
      AppToast.show(
        context,
        tr(
          'Щоб блокування поверталося після дозволеного додатка, дайте доступ до статистики використання.',
          'To bring the lock back after an allowed app, allow usage access.',
        ),
      );
    }
  }

  Widget _buildActionControls() {
    return DfSwitcher(
      child: _isActive
          ? DfButton(
              key: const ValueKey('dw_exit'),
              label: AppStrings.emergencyExit,
              svg: StudyOsSvgIcons.stopSvg,
              kind: DfButtonKind.danger,
              expand: true,
              onTap: _confirmEmergencyExit,
            )
          : DfButton(
              key: const ValueKey('dw_start'),
              label: AppStrings.startSession,
              svg: StudyOsSvgIcons.playSvg,
              expand: true,
              onTap: _startSession,
            ),
    );
  }
}

/// App icon in the allowed-apps list, loaded on demand and cached.
class _AppIcon extends StatefulWidget {
  final String package;
  const _AppIcon({required this.package});

  @override
  State<_AppIcon> createState() => _AppIconState();
}

class _AppIconState extends State<_AppIcon> {
  late Future<Uint8List?> _future = DeepWorkService().appIcon(widget.package);

  @override
  void didUpdateWidget(_AppIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.package != widget.package) {
      _future = DeepWorkService().appIcon(widget.package);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 32,
      height: 32,
      child: FutureBuilder<Uint8List?>(
        future: _future,
        builder: (_, snap) {
          final b = snap.data;
          if (b == null) return const SizedBox.shrink();
          return Image.memory(
            b,
            width: 32,
            height: 32,
            cacheWidth: (32 * MediaQuery.devicePixelRatioOf(context)).round(),
            gaplessPlayback: true,
          );
        },
      ),
    );
  }
}
