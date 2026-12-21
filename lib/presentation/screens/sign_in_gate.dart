import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/localization/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../data/services/cloud_auth_service.dart';
import '../widgets/df_ui.dart';
import '../widgets/fiveam_logo.dart';
import '../widgets/google_sign_in_button.dart';
import '../widgets/privacy_link.dart';

/// Shows [child] only with a session; else the Google sign-in screen.
class SignInGate extends StatefulWidget {
  final Widget child;

  /// False: [child] at once (Android, Windows, no cloud config).
  final bool enabled;
  final bool Function()? isSignedIn;
  final Stream<Object?>? changes;
  final Future<String?> Function()? signIn;

  const SignInGate({
    super.key,
    required this.child,
    required this.enabled,
    this.isSignedIn,
    this.changes,
    this.signIn,
  });

  @override
  State<SignInGate> createState() => _SignInGateState();
}

class _SignInGateState extends State<SignInGate> {
  StreamSubscription<Object?>? _sub;
  late bool _signedIn;

  bool _check() =>
      (widget.isSignedIn ?? () => CloudAuthService().isSignedIn)();

  @override
  void initState() {
    super.initState();
    _signedIn = !widget.enabled || _check();
    if (widget.enabled) {
      final changes = widget.changes ?? CloudAuthService().changes;
      _sub = changes?.listen((_) {
        final now = _check();
        if (mounted && now != _signedIn) setState(() => _signedIn = now);
      });
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_signedIn) return widget.child;
    return SignInScreen(
      signIn: widget.signIn ?? CloudAuthService().signIn,
      onSignedIn: () {
        if (_check()) setState(() => _signedIn = true);
      },
    );
  }
}

class SignInScreen extends StatefulWidget {
  final Future<String?> Function() signIn;
  final VoidCallback onSignedIn;

  const SignInScreen({
    super.key,
    required this.signIn,
    required this.onSignedIn,
  });

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  bool _busy = false;
  String? _error;

  Future<void> _go() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    String? err;
    try {
      err = await widget.signIn();
    } catch (e) {
      err = '$e';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = err == null || err == 'cancel' ? null : err;
    });
    if (err == null) widget.onSignedIn();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: DfEnter(
                child: Container(
                  padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
                  decoration: BoxDecoration(
                    color: AppTheme.surface,
                    borderRadius: BorderRadius.circular(AppTheme.rSheet),
                    border: Border.all(color: AppTheme.line),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const FiveamLogo(size: 48),
                      const SizedBox(height: 16),
                      Text(
                        'Fiveam',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.text,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        tr(
                          'Увійдіть, щоб ваші плани й звички зберігались у хмарі.',
                          'Sign in to keep your plans and habits in the cloud.',
                        ),
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 14, color: AppTheme.text2),
                      ),
                      const SizedBox(height: 24),
                      GoogleSignInButton(
                        busy: _busy,
                        label: tr('Увійти через Google', 'Sign in with Google'),
                        onTap: _busy ? null : _go,
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontSize: 13, color: AppTheme.danger),
                        ),
                      ],
                      const SizedBox(height: 16),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: DfLink(
                          tr('Політика конфіденційності', 'Privacy policy'),
                          onTap: openPrivacyPolicy,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
