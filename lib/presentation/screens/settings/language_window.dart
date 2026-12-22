import 'dart:async';
import 'package:material_ui/material_ui.dart';
import '../../../core/localization/app_strings.dart';
import '../../../domain/models/planner_entities.dart';
import '../../../data/services/settings_service.dart';
import '../../widgets/app_toast.dart';
import '../../widgets/df_ui.dart';

/// Settings → Language: the interface language and the language of
/// notifications.
class LanguageWindow extends StatefulWidget {
  const LanguageWindow({super.key});

  @override
  State<LanguageWindow> createState() => _LanguageWindowState();
}

class _LanguageWindowState extends State<LanguageWindow> {
  final SettingsService _settingsService = SettingsService();
  UserSettings get _settings => _settingsService.cachedSettings;

  @override
  void initState() {
    super.initState();
    _settingsService.addListener(_onSettings);
  }

  @override
  void dispose() {
    _settingsService.removeListener(_onSettings);
    super.dispose();
  }

  void _onSettings() {
    if (mounted) setState(() {});
  }

  Future<void> _selectLanguage(String lang) async {
    if (_settings.language == lang) return;
    final upd = _settings.copyWith(language: lang);
    await _settingsService.saveSettings(upd);
    if (!mounted) return;
    AppToast.showSuccess(
      context,
      lang == 'en' ? 'Language set to English' : 'Встановлено українську мову',
    );
  }

  Future<void> _selectNotificationLanguage(String code) async {
    if (_settings.notificationLanguage == code) return;
    final upd = _settings.copyWith(notificationLanguage: code);
    await _settingsService.saveSettings(upd);
    if (!mounted) return;
    final label = switch (code) {
      'en' => 'English',
      'ui' => tr('як мова інтерфейсу', 'same as the interface'),
      _ => 'Українська',
    };
    AppToast.showSuccess(
      context,
      tr(
        'Мову сповіщень змінено: $label',
        'Notification language set to: $label',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget row(String title, bool on, VoidCallback onTap) => Semantics(
      inMutuallyExclusiveGroup: true,
      selected: on,
      child: DfRow(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 8),
        onTap: onTap,
        body: DfRowText(title: title, titleWeight: FontWeight.w500),
        trailing: DfRadio(selected: on),
      ),
    );
    final app = _settings.language, note = _settings.notificationLanguage;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DfLabel(tr('Мова інтерфейсу', 'Interface language')),
        const SizedBox(height: 4),
        row('Українська', app == 'uk', () => _selectLanguage('uk')),
        row('English', app == 'en', () => _selectLanguage('en')),
        const SizedBox(height: 20),
        DfLabel(tr('Мова сповіщень', 'Notification language')),
        const SizedBox(height: 4),
        row(
          tr('Як мова інтерфейсу', 'Same as the interface'),
          note == 'ui',
          () => _selectNotificationLanguage('ui'),
        ),
        row(
          'Українська',
          note == 'uk',
          () => _selectNotificationLanguage('uk'),
        ),
        row('English', note == 'en', () => _selectNotificationLanguage('en')),
      ],
    );
  }
}
