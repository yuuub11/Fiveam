import 'dart:async';
import '../../widgets/df_ui.dart';
import 'package:material_ui/material_ui.dart';
import '../../../core/localization/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../../../domain/models/planner_entities.dart';
import '../../../data/services/ai_consent.dart';
import '../../../data/services/settings_service.dart';
import '../../widgets/app_toast.dart';

/// Settings → AI: the user's own key and the language of voice notes.
/// The key field belongs to the Settings screen (it saves all text fields
/// together, 500 ms after the last key): it comes in with its callbacks.
class AiWindow extends StatefulWidget {
  final TextEditingController keyController;

  /// The key text changed: the screen saves it a moment later.
  final VoidCallback onKeyEdited;

  /// Drops that waiting save (the key is saved at once).
  final VoidCallback cancelKeySave;

  const AiWindow({
    super.key,
    required this.keyController,
    required this.onKeyEdited,
    required this.cancelKeySave,
  });

  @override
  State<AiWindow> createState() => _AiWindowState();
}

class _AiWindowState extends State<AiWindow> {
  final SettingsService _settingsService = SettingsService();
  late final TextEditingController _modelController;
  UserSettings get _settings => _settingsService.cachedSettings;

  @override
  void initState() {
    super.initState();
    _modelController = TextEditingController(text: _settings.customAiModel ?? '');
    _settingsService.addListener(_onSettings);
  }

  @override
  void dispose() {
    _settingsService.removeListener(_onSettings);
    _modelController.dispose();
    super.dispose();
  }

  void _onSettings() {
    final stored = _settings.customAiModel ?? '';
    if (_modelController.text.trim() != stored) {
      _modelController.text = stored;
    }
    if (mounted) setState(() {});
  }

  Future<void> _saveModelOverride() async {
    final val = _modelController.text.trim();
    final next = val.isEmpty ? null : val;
    if (_settings.customAiModel == next) return;
    await _settingsService.saveSettings(_settings.copyWith(customAiModel: next));
  }

  Future<void> _selectVoiceOutputLanguage(String mode) async {
    if (_settings.voiceOutputLanguage == mode) return;
    final upd = _settings.copyWith(voiceOutputLanguage: mode);
    await _settingsService.saveSettings(upd);
    if (!mounted) return;
    final label = switch (mode) {
      'ui' => tr('Мова інтерфейсу', 'UI Language'),
      'en' => 'English',
      _ => 'Українська',
    };
    AppToast.showSuccess(
      context,
      tr(
        'Мову створення записів голосового вводу змінено: $label',
        'Voice output language set to: $label',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final key = widget.keyController.text.trim();
    final isGroq = key.startsWith('gsk_');
    final isGemini = AiConsent.isGeminiKey(key);
    final mode = _settings.voiceOutputLanguage;
    final langs = <(String, String)>[
      ('ui', tr('Як мова інтерфейсу', 'Same as interface')),
      ('uk', 'Українська'),
      ('en', 'English'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DfLabel(tr('API-ключ', 'API key')),
        const SizedBox(height: 8),
        TextField(
          controller: widget.keyController,
          obscureText: true,
          onChanged: (val) {
            setState(() {});
            final t = val.trim();
            // Saved once typing pauses, not on every letter.
            if (t.isEmpty || AiConsent.isKnownKey(t)) {
              widget.onKeyEdited();
            }
          },
          style: TextStyle(color: AppTheme.text, fontSize: 15),
          decoration: InputDecoration(
            hintText: tr('gsk_…, AIza… або AQ.…', 'gsk_…, AIza… or AQ.…'),
            filled: true,
            fillColor: AppTheme.surface,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 8, 2, 0),
          child: Text(
            tr('Groq — ключ gsk_… (console.groq.com). Gemini — ключ AIza… або AQ.… (aistudio.google.com). Без ключа голосовий запис не працює.',
                'Groq — gsk_… key (console.groq.com). Gemini — AIza… or AQ.… key (aistudio.google.com). Voice recording needs a key.'),
            style:
                TextStyle(fontSize: 12.5, height: 1.4, color: AppTheme.text3),
          ),
        ),
        const SizedBox(height: 12),
        DfGroup(
          children: [
            DfRow(
              body: DfRowText(title: tr('Провайдер', 'Provider')),
              trailing: DfPill(
                isGroq
                    ? 'Groq'
                    : isGemini
                        ? 'Gemini'
                        : tr('Немає ключа', 'No key'),
                dot: true,
                color: isGroq || isGemini ? AppTheme.success : AppTheme.warning,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        DfButton(
          expand: true,
          label: tr('Зберегти ключ', 'Save key'),
          onTap: () async {
            widget.cancelKeySave();
            final modelVal = _modelController.text.trim();
            final upd = _settingsService.cachedSettings.copyWith(
              geminiApiKey: widget.keyController.text.trim(),
              customAiModel: modelVal.isEmpty ? null : modelVal,
            );
            await _settingsService.saveSettings(upd);
            if (context.mounted) {
              AppToast.showSuccess(context, tr('Ключ збережено', 'Key saved'));
            }
          },
        ),
        const SizedBox(height: 20),
        DfLabel(tr('Модель ШІ (необовʼязково)', 'AI model override (optional)')),
        const SizedBox(height: 8),
        TextField(
          controller: _modelController,
          onSubmitted: (_) => _saveModelOverride(),
          onEditingComplete: _saveModelOverride,
          style: TextStyle(color: AppTheme.text, fontSize: 15),
          decoration: InputDecoration(
            hintText: tr('Авто (за замовчуванням)', 'Auto (default)'),
            filled: true,
            fillColor: AppTheme.surface,
          ),
        ),
        const SizedBox(height: 26),
        DfLabel(tr('Мова записів', 'Output language')),
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 4, 2, 8),
          child: Text(
            tr('Якою мовою помічник записує справи, навіть якщо ви диктуєте іншою.',
                'The language the assistant writes items in, whatever you speak.'),
            style:
                TextStyle(fontSize: 12.5, height: 1.4, color: AppTheme.text3),
          ),
        ),
        DfGroup(
          children: [
            for (final l in langs)
              DfRow(
                onTap: () => _selectVoiceOutputLanguage(l.$1),
                leading: DfRadio(selected: mode == l.$1),
                body: DfRowText(title: l.$2),
              ),
          ],
        ),
      ],
    );
  }
}
