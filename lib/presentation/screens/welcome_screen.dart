import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/config/app_config.dart';
import '../../core/localization/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/error_log.dart';
import '../../data/services/cloud_auth_service.dart';
import '../../data/services/settings_service.dart';
import '../../data/services/ui_prefs_service.dart';
import '../widgets/df_ui.dart';
import '../widgets/fiveam_logo.dart';
import '../widgets/google_sign_in_button.dart';
import '../widgets/study_os_svg_icons.dart';

/// Shows the welcome steps once, after the first install, then [child].
class WelcomeGate extends StatefulWidget {
  final Widget child;
  const WelcomeGate({super.key, required this.child});

  /// The "clean_slate_" prefix keeps it out of backups.
  static const String pendingKey = 'clean_slate_welcome_pending_v1';

  /// True until the user ends the steps.
  static final ValueNotifier<bool> pending = ValueNotifier(false);

  /// Before the first frame, and before the first-install mark is written.
  static Future<void> prepare(SharedPreferences prefs) async {
    final fresh = !prefs.containsKey(SettingsService.cleanSlateKey) &&
        !prefs.containsKey(SettingsService.settingsKey);
    if (fresh) await prefs.setBool(pendingKey, true);
    pending.value = prefs.get(pendingKey) == true;
  }

  /// Completes when the steps are over (at once if they are not shown).
  static Future<void> finished() {
    if (!pending.value) return Future.value();
    final done = Completer<void>();
    void check() {
      if (pending.value) return;
      pending.removeListener(check);
      done.complete();
    }

    pending.addListener(check);
    return done.future;
  }

  static Future<void> finish() async {
    pending.value = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(pendingKey);
    } catch (e) {
      ErrorLog.note('WELCOME', e);
    }
  }

  @override
  State<WelcomeGate> createState() => _WelcomeGateState();
}

class _WelcomeGateState extends State<WelcomeGate> {
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: WelcomeGate.pending,
        builder: (_, show, _) => show
            ? const WelcomeScreen(onDone: WelcomeGate.finish)
            : widget.child,
      );
}

/// Step 1: the logo and Google sign-in. Step 2: which tabs to show.
class WelcomeScreen extends StatefulWidget {
  final VoidCallback onDone;

  /// Null: the app's own Google sign-in (when the cloud is configured).
  final Future<String?> Function()? signIn;

  const WelcomeScreen({super.key, required this.onDone, this.signIn});

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  int _step = 0;
  bool _busy = false;
  String? _error;

  /// Only what the user tapped: tabs hidden on another device come from the
  /// cloud after sign-in and must not be overwritten.
  final Map<int, bool> _picked = {};

  bool get _canSignIn => widget.signIn != null || AppConfig.hasSupabaseConfig;

  Future<void> _signIn() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    String? err;
    try {
      err = await (widget.signIn ?? CloudAuthService().signIn)();
    } catch (e) {
      err = '$e';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (_step != 0) return;
      if (err == null) {
        _step = 1;
      } else if (err != 'cancel') {
        _error = err;
      }
    });
  }

  void _next() {
    // The browser tab of an unfinished sign-in is not waited for.
    if (_busy) CloudAuthService().cancelDesktopSignIn();
    setState(() {
      _step = 1;
      _error = null;
    });
  }

  Future<void> _start() async {
    for (final e in _picked.entries) {
      await UiPrefsService().setTabHidden(e.key, !e.value);
    }
    widget.onDone();
  }

  bool _isOn(int tab) =>
      _picked[tab] ?? !UiPrefsService().hiddenTabs.contains(tab);

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _step == 0,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) setState(() => _step = 0);
      },
      child: Scaffold(
        backgroundColor: AppTheme.bg,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                child: AnimatedSwitcher(
                  duration: AppMotion.of(context, AppMotion.base),
                  child: KeyedSubtree(
                    key: ValueKey(_step),
                    child: _step == 0 ? _hello() : _tabs(),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _hello() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Center(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const FiveamLogo(size: 112),
                  const SizedBox(height: 16),
                  Text(
                    'Fiveam',
                    style: TextStyle(
                      fontSize: 52,
                      height: 1.08,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -1.5,
                      color: AppTheme.text,
                    ),
                  ),
                  const SizedBox(height: 12),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 230),
                    child: Text(
                      tr('План дня і звички в одному застосунку',
                          'Your day plan and habits in one app'),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: 18, height: 1.35, color: AppTheme.text2),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              _error!,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, color: AppTheme.danger),
            ),
          ),
        if (_canSignIn) ...[
          GoogleSignInButton(
            filled: true,
            busy: _busy,
            label: tr('Увійти через Google', 'Sign in with Google'),
            onTap: _busy ? null : _signIn,
          ),
          const SizedBox(height: 4),
          _quiet(tr('Далі', 'Next'), _next),
        ] else
          DfButton(label: tr('Далі', 'Next'), onTap: _next),
      ],
    );
  }

  Widget _tabs() {
    final rows = [
      (0, StudyOsSvgIcons.planSvg, AppStrings.navPlan,
          tr('розклад дня й задачі', 'day schedule and tasks')),
      (1, StudyOsSvgIcons.kpiSvg, AppStrings.navKpi,
          tr('пари, сесія, Zoom', 'classes, exams, Zoom')),
      (2, StudyOsSvgIcons.habitsNavSvg, AppStrings.navHabits,
          tr('відмітки й серії', 'check-ins and streaks')),
      (3, StudyOsSvgIcons.stopwatchSvg, AppStrings.navDeepWork,
          tr('таймер без відволікань', 'a timer without distractions')),
      (4, StudyOsSvgIcons.statsSvg, AppStrings.navAnalytics,
          tr('підсумки місяця', 'month results')),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 12),
                Row(
                  children: [
                    const FiveamLogo(size: 36),
                    const SizedBox(width: 10),
                    Text(
                      'Fiveam',
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.text,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Text(
                  tr('Що вам потрібно?', 'What do you need?'),
                  style: TextStyle(
                    fontSize: 36,
                    height: 1.08,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -1,
                    color: AppTheme.text,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  tr('Решту вкладок сховаємо. Повернути їх можна в налаштуваннях.',
                      'The other tabs will be hidden. You can bring them back in Settings.'),
                  style: TextStyle(
                      fontSize: 16, height: 1.35, color: AppTheme.text2),
                ),
                const SizedBox(height: 14),
                ListenableBuilder(
                  listenable: UiPrefsService(),
                  builder: (_, _) => Column(
                    children: [
                      for (final (tab, svg, title, text) in rows)
                        _tabRow(tab, svg, title, text),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],
            ),
          ),
        ),
        DfButton(label: tr('Почати', 'Start'), onTap: _start),
        const SizedBox(height: 4),
        _quiet(tr('Пропустити', 'Skip'), widget.onDone),
      ],
    );
  }

  Widget _tabRow(int tab, String svg, String title, String text) {
    // The plan is always shown.
    final fixed = tab == 0;
    final on = fixed || _isOn(tab);
    void toggle() => setState(() => _picked[tab] = !on);
    return MergeSemantics(
      child: Semantics(
        checked: on,
        enabled: !fixed,
        child: DfPressable(
          scale: 0.99,
          onTap: fixed ? null : toggle,
          child: Container(
            constraints: const BoxConstraints(minHeight: 66),
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: AppTheme.line)),
            ),
            child: Row(
              children: [
                StudyOsSvgIcons.icon(svg,
                    size: 22, color: on ? AppTheme.text : AppTheme.text2),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.text,
                        ),
                      ),
                      Text(text,
                          style:
                              TextStyle(fontSize: 14, color: AppTheme.text2)),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Opacity(
                  opacity: fixed ? 0.45 : 1,
                  child: ExcludeSemantics(
                    child: IgnorePointer(child: DfCheckbox(value: on)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _quiet(String label, VoidCallback onTap) => Semantics(
        button: true,
        child: DfPressable(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppTheme.rCtl),
          child: SizedBox(
            height: 48,
            child: Center(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: AppTheme.text2,
                ),
              ),
            ),
          ),
        ),
      );
}
