import 'package:material_ui/material_ui.dart';

import '../../core/localization/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../data/services/ai_consent.dart';
import 'df_ui.dart';

/// Asks once per AI service, before the first request to it. True when the user agreed now or
/// before; only a tap on the button counts (Google Play).
Future<bool> ensureAiConsent(BuildContext context, String apiKey) async {
  if (await AiConsent.isGiven(apiKey)) return true;
  if (!context.mounted) return false;
  final provider = AiConsent.providerOf(apiKey);
  final yes = await showAppDialog<bool>(
    context: context,
    barrierDismissible: true,
    barrierColor: AppTheme.scrim,
    animationStyle: AppTheme.dialogAnimation,
    builder: (ctx) => DfDialog(
      title: tr('Надсилати голос і текст до $provider?',
          'Send voice and text to $provider?'),
      actions: [
        DfButton(
          label: tr('Не зараз', 'Not now'),
          kind: DfButtonKind.secondary,
          onTap: () => Navigator.of(ctx).pop(false),
        ),
        DfButton(
          label: tr('Згоден', 'I agree'),
          onTap: () => Navigator.of(ctx).pop(true),
        ),
      ],
      children: [
        DfText(tr(
            'Щоб розпізнати команду й розкласти її на пункти плану, Fiveam надсилає запис голосу або текст команди до $provider через ваш ключ API. Ми ці дані не отримуємо і не зберігаємо; $provider обробляє їх за своїми правилами.',
            'To recognise a command and split it into plan items, Fiveam sends the voice recording or the command text to $provider with your API key. We do not receive or store this data; $provider handles it under its own terms.')),
        DfText(tr(
            'Без згоди текст розбирається на пристрої, а голосовий запис вимкнений.',
            'Without consent, text is parsed on the device and voice recording is off.')),
      ],
    ),
  );
  if (yes != true) return false;
  await AiConsent.give(apiKey);
  return true;
}
