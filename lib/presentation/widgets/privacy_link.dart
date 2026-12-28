import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/app_config.dart';
import '../../core/localization/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/error_log.dart';

Uri privacyPolicyUri() => Uri.parse(AppConfig.privacyPolicyUrl)
    .replace(queryParameters: {'lang': AppStrings.isEn ? 'en' : 'uk'});

Future<void> openPrivacyPolicy() => _open(privacyPolicyUri());

Future<void> openLatestRelease() =>
    _open(Uri.parse(AppConfig.latestReleaseUrl));

Future<void> _open(Uri url) async {
  try {
    await launchUrl(url, mode: LaunchMode.externalApplication);
  } catch (e) {
    ErrorLog.note('LINK', e);
  }
}

class PrivacyConsentNote extends StatefulWidget {
  const PrivacyConsentNote({super.key});

  @override
  State<PrivacyConsentNote> createState() => _PrivacyConsentNoteState();
}

class _PrivacyConsentNoteState extends State<PrivacyConsentNote> {
  late final TapGestureRecognizer _tap = TapGestureRecognizer()
    ..onTap = openPrivacyPolicy;

  @override
  void dispose() {
    _tap.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 8, 2, 0),
      child: Text.rich(
        TextSpan(
          style: TextStyle(fontSize: 12.5, height: 1.4, color: AppTheme.text3),
          children: [
            TextSpan(
                text: tr('Входячи, ви погоджуєтесь з ',
                    'By signing in, you agree to the ')),
            TextSpan(
              text: tr('Політикою конфіденційності', 'Privacy Policy'),
              recognizer: _tap,
              mouseCursor: SystemMouseCursors.click,
              style: TextStyle(
                  color: AppTheme.primaryAccent, fontWeight: FontWeight.w500),
            ),
          ],
        ),
      ),
    );
  }
}
