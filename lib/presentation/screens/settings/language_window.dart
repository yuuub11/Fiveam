import 'dart:async';
import 'package:material_ui/material_ui.dart';
import '../../../core/localization/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../../../domain/models/planner_entities.dart';
import '../../../data/services/settings_service.dart';
import '../../widgets/app_toast.dart';
import '../../widgets/study_os_svg_icons.dart';
import 'settings_window_card.dart';

/// Settings → Language: the interface language and the language of
/// notifications.
class LanguageWindow extends StatefulWidget {
  /// False when the page header already shows the section title.
  final bool showTitle;
  const LanguageWindow({super.key, this.showTitle = true});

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

  Widget _buildNotificationLanguageCard() {
    final currentLang = _settings.notificationLanguage;
    final langs = <({String code, String title})>[
      (code: 'ui', title: tr('Як мова інтерфейсу', 'Same as the interface')),
      (code: 'uk', title: 'Українська'),
      (code: 'en', title: 'English'),
    ];

    // Its own title, never the page's: always shown.
    return SettingsWindowCard(
      title: tr('Мова сповіщень', 'Notification Language'),
      svg: StudyOsSvgIcons.bellSvg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr(
              'Оберіть мову, якою надсилаються короткі нагадування та повідомлення додатку (українською: "Час для звички", англійською: "Time for this habit"):',
              'Select the language for app reminders and notifications (e.g. Ukrainian: "Час для звички", English: "Time for this habit"):',
            ),
            style: TextStyle(
                color: AppTheme.text2, fontSize: 12, height: 1.4),
          ),
          const SizedBox(height: 12),
          Container(
            decoration: BoxDecoration(
              color: AppTheme.field,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.line),
            ),
            child: Column(
              children: [
                for (int i = 0; i < langs.length; i++) ...[
                  if (i > 0) Divider(color: AppTheme.line, height: 1),
                  InkWell(
                    borderRadius: BorderRadius.vertical(
                      top: i == 0 ? const Radius.circular(12) : Radius.zero,
                      bottom: i == langs.length - 1
                          ? const Radius.circular(12)
                          : Radius.zero,
                    ),
                    onTap: () => _selectNotificationLanguage(langs[i].code),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 12),
                      child: Row(
                        children: [
                          StudyOsSvgIcons.icon(
                            currentLang == langs[i].code
                                ? StudyOsSvgIcons.radioCheckedSvg
                                : StudyOsSvgIcons.radioUncheckedSvg,
                            color: currentLang == langs[i].code
                                ? AppTheme.primaryAccent
                                : AppTheme.text3,
                            size: 18,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              langs[i].title,
                              style: TextStyle(
                                color: AppTheme.text,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  // 6.5. Language Sub-window (Freeze-free!)
  @override
  Widget build(BuildContext context) {
    final currentLang = _settings.language;
    final langs = <({String code, String title})>[
      (code: 'uk', title: 'Українська'),
      (code: 'en', title: 'English'),
    ];

    return Column(
      children: [
        SettingsWindowCard(
          showTitle: widget.showTitle,
          title: AppStrings.windowLanguage,
          svg: StudyOsSvgIcons.globeSvg,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr(
                  'Оберіть мову інтерфейсу додатку:',
                  'Select the app interface language:',
                ),
                style:
                    TextStyle(color: AppTheme.text2, fontSize: 14, height: 1.4),
              ),
              const SizedBox(height: 12),
              Container(
                decoration: BoxDecoration(
                  color: AppTheme.surface2,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.line),
                ),
                child: Column(
                  children: [
                    for (int i = 0; i < langs.length; i++) ...[
                      if (i > 0) Divider(color: AppTheme.line, height: 1),
                      InkWell(
                        borderRadius: BorderRadius.vertical(
                          top: i == 0 ? const Radius.circular(12) : Radius.zero,
                          bottom: i == langs.length - 1
                              ? const Radius.circular(12)
                              : Radius.zero,
                        ),
                        onTap: () => _selectLanguage(langs[i].code),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 14),
                          child: Row(
                            children: [
                              StudyOsSvgIcons.icon(
                                currentLang == langs[i].code
                                    ? StudyOsSvgIcons.radioCheckedSvg
                                    : StudyOsSvgIcons.radioUncheckedSvg,
                                color: currentLang == langs[i].code
                                    ? AppTheme.primaryAccent
                                    : AppTheme.text3,
                                size: 20,
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Text(
                                  langs[i].title,
                                  style: TextStyle(
                                    color: AppTheme.text,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _buildNotificationLanguageCard(),
      ],
    );
  }
}
