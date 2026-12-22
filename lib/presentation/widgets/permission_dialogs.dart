import 'package:material_ui/material_ui.dart';

import '../../core/localization/app_strings.dart';
import '../../core/theme/app_theme.dart';
import 'df_ui.dart';

// Play prominent disclosure: shown before the system permission prompt.
Future<bool> _confirm(BuildContext context, String title, List<String> lines,
    String go) async {
  final yes = await showAppDialog<bool>(
    context: context,
    barrierDismissible: true,
    barrierColor: AppTheme.scrim,
    animationStyle: AppTheme.dialogAnimation,
    builder: (ctx) => DfDialog(
      title: title,
      actions: [
        DfButton(
          label: tr('Не зараз', 'Not now'),
          kind: DfButtonKind.secondary,
          small: true,
          onTap: () => Navigator.of(ctx).pop(false),
        ),
        DfButton(
          label: go,
          small: true,
          onTap: () => Navigator.of(ctx).pop(true),
        ),
      ],
      children: [for (final l in lines) DfText(l)],
    ),
  );
  return yes == true;
}

/// Before the microphone prompt of voice quick add.
Future<bool> confirmMicrophone(BuildContext context) => _confirm(
      context,
      tr('Доступ до мікрофона', 'Microphone access'),
      [
        tr('Fiveam записує голос, лише коли ви тримаєте кнопку запису, щоб зробити з фрази подію, задачу чи звичку.',
            'Fiveam records your voice only while you use the record button, to turn the phrase into an event, task or habit.'),
        tr('Запис надсилається в Groq, Google Gemini або OpenAI з вашим API-ключем. Ми його не отримуємо й не зберігаємо.',
            'The recording is sent to Groq, Google Gemini or OpenAI with your API key. We do not receive or store it.'),
      ],
      tr('Дозволити', 'Allow'),
    );

/// Before the Android "Display over other apps" settings screen.
Future<bool> confirmOverlay(BuildContext context) => _confirm(
      context,
      tr('Показ поверх інших вікон', 'Display over other apps'),
      [
        tr('Під час сесії Deep Work Fiveam показує екран блокування поверх інших застосунків. Ви завжди можете вийти з нього.',
            'During a Deep Work session, Fiveam shows a lock screen over other apps. You can always leave it.'),
        tr('Далі Android відкриє налаштування: увімкніть там Fiveam.',
            'Android opens its settings next: turn Fiveam on there.'),
      ],
      tr('Продовжити', 'Continue'),
    );
