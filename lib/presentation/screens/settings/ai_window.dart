import 'dart:async';
import '../../widgets/df_ui.dart';
import 'package:material_ui/material_ui.dart';
import '../../../core/localization/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../../../domain/models/planner_entities.dart';
import '../../../data/services/ai_consent.dart';
import '../../../data/services/gemini_voice_service.dart';
import '../../../data/services/settings_service.dart';
import '../../widgets/app_confirm_dialog.dart';
import '../../widgets/app_toast.dart';
import '../../widgets/study_os_svg_icons.dart';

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
  UserSettings get _settings => _settingsService.cachedSettings;

  @override
  void initState() {
    super.initState();
    _settingsService.addListener(_onSettings);
    // "Change the key" was left without a new one: the saved key is back.
    if (widget.keyController.text.trim().isEmpty) {
      widget.keyController.text = _settings.geminiApiKey ?? '';
    }
  }

  @override
  void dispose() {
    _settingsService.removeListener(_onSettings);
    super.dispose();
  }

  void _onSettings() {
    if (mounted) setState(() {});
  }

  /// A new key is being typed over the saved one.
  bool _editing = false;
  bool _hidden = true;

  Future<void> _saveModel(String model) async {
    final next = model.isEmpty ? null : model;
    if (_settings.customAiModel == next) return;
    await _settingsService.saveSettings(_settings.copyWith(customAiModel: next));
  }

  Future<void> _saveKey(String key) async {
    widget.cancelKeySave();
    // A model of another service would fail with this key.
    final keep = GeminiVoiceService.modelsFor(key)
        .contains(_settings.customAiModel);
    await _settingsService.saveSettings(_settings.copyWith(
      geminiApiKey: key,
      customAiModel: keep ? _settings.customAiModel : null,
    ));
    if (!mounted) return;
    setState(() => _editing = false);
    AppToast.showSuccess(context, tr('Ключ збережено', 'Key saved'));
  }

  Future<void> _deleteKey() async {
    final yes = await AppConfirmDialog.show(
      context,
      title: tr('Видалити ключ?', 'Delete the key?'),
      message: tr('Голосовий запис перестане працювати.',
          'Voice recording will stop working.'),
    );
    if (yes != true) return;
    widget.cancelKeySave();
    widget.keyController.clear();
    await _settingsService.saveSettings(
        _settings.copyWith(geminiApiKey: '', customAiModel: null));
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

  Widget get _chevron => StudyOsSvgIcons.icon(StudyOsSvgIcons.chevronDownSvg,
      size: 20, color: AppTheme.text2);

  @override
  Widget build(BuildContext context) {
    final key = widget.keyController.text.trim();
    final kind = AiConsent.kindOf(key);
    final stored = (_settings.geminiApiKey ?? '').trim();
    final saved = stored.isNotEmpty && stored == key && !_editing;
    final model = _settings.customAiModel ?? '';
    final models = GeminiVoiceService.modelsFor(key);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (saved)
          DfGroup(
            children: [
              DfRow(
                leading: DfIconTile(
                  StudyOsSvgIcons.checkSvg,
                  color: AppTheme.success,
                ),
                body: DfRowText(
                  title: AiConsent.providerOf(stored),
                  subtitle: tr('Ключ збережено', 'Key saved'),
                ),
              ),
            ],
          )
        else ...[
          DfLabel(tr('API-ключ', 'API key')),
          const SizedBox(height: 8),
          TextField(
            controller: widget.keyController,
            obscureText: _hidden,
            onChanged: (v) {
              setState(() => _editing = true);
              // Saved once typing pauses, not on every letter.
              if (AiConsent.isKnownKey(v)) widget.onKeyEdited();
            },
            style: TextStyle(color: AppTheme.text, fontSize: 16),
            decoration: InputDecoration(
              hintText: tr('Вставте ключ', 'Paste the key'),
              filled: true,
              fillColor: AppTheme.surface,
              suffixIcon: DfIconButton(
                svg: _hidden
                    ? StudyOsSvgIcons.eyeSvg
                    : StudyOsSvgIcons.eyeOffSvg,
                small: true,
                tooltip: _hidden
                    ? tr('Показати ключ', 'Show the key')
                    : tr('Сховати ключ', 'Hide the key'),
                onTap: () => setState(() => _hidden = !_hidden),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            key.isEmpty
                ? tr(
                    'Підходять ключі Groq, Gemini, Vertex і OpenAI. Провайдер визначається за ключем. Без ключа голосовий запис не працює.',
                    'Groq, Gemini, Vertex and OpenAI keys work. The provider is found from the key. Voice recording needs a key.',
                  )
                : kind == null
                ? tr(
                    'Такий ключ не підходить. Потрібен ключ Groq, Gemini, Vertex або OpenAI.',
                    'This key does not work here. Use a Groq, Gemini, Vertex or OpenAI key.',
                  )
                : tr(
                    'Ключ ${AiConsent.providerOf(key)}',
                    '${AiConsent.providerOf(key)} key',
                  ),
            style: TextStyle(
              fontSize: 14,
              height: 1.45,
              color: key.isNotEmpty && kind == null
                  ? AppTheme.danger
                  : AppTheme.text2,
            ),
          ),
          const SizedBox(height: 14),
          DfButton(
            expand: true,
            label: tr('Зберегти ключ', 'Save key'),
            onTap: kind == null ? null : () => _saveKey(key),
          ),
        ],
        if (models.isNotEmpty) ...[
          const SizedBox(height: 22),
          DfLabel(tr('Модель', 'Model')),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (_, box) => DropdownMenu<String>(
              key: ValueKey('model_${kind}_$model'),
              width: box.maxWidth,
              initialSelection: model,
              requestFocusOnTap: false,
              trailingIcon: _chevron,
              selectedTrailingIcon: _chevron,
              textStyle: TextStyle(fontSize: 16, color: AppTheme.text),
              onSelected: (v) => _saveModel(v ?? ''),
              dropdownMenuEntries: [
                DropdownMenuEntry(value: '', label: tr('Авто', 'Auto')),
                for (final m in {...models, if (model.isNotEmpty) model})
                  DropdownMenuEntry(value: m, label: m),
              ],
            ),
          ),
        ],
        const SizedBox(height: 22),
        DfLabel(tr('Мова записів', 'Output language')),
        const SizedBox(height: 8),
        DfSegmented<String>(
          value: _settings.voiceOutputLanguage,
          onChanged: _selectVoiceOutputLanguage,
          items: [
            DfSeg('ui', tr('Як інтерфейс', 'As the app')),
            const DfSeg('uk', 'UA'),
            const DfSeg('en', 'EN'),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          tr(
            'Цією мовою помічник записує справи, навіть якщо ви диктуєте іншою.',
            'The assistant writes items in this language, whatever you speak.',
          ),
          style: TextStyle(fontSize: 14, height: 1.45, color: AppTheme.text2),
        ),
        if (saved) ...[
          const SizedBox(height: 22),
          DfButton(
            expand: true,
            kind: DfButtonKind.secondary,
            label: tr('Змінити ключ', 'Change the key'),
            onTap: () => setState(() {
              widget.keyController.clear();
              _editing = true;
            }),
          ),
          const SizedBox(height: 8),
          DfButton(
            expand: true,
            kind: DfButtonKind.danger,
            svg: StudyOsSvgIcons.trashSvg,
            label: tr('Видалити ключ', 'Delete the key'),
            onTap: _deleteKey,
          ),
        ],
      ],
    );
  }
}
