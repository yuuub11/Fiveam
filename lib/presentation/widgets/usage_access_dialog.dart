import 'package:material_ui/material_ui.dart';

import '../../core/localization/app_strings.dart';
import '../../core/theme/app_theme.dart';
import 'df_ui.dart';

/// Explains the "Usage access" permission before its system screen (a Google
/// Play rule). True only after "Continue".
Future<bool> confirmUsageAccess(BuildContext context) async {
  final yes = await showAppDialog<bool>(
    context: context,
    barrierDismissible: true,
    barrierColor: AppTheme.scrim,
    animationStyle: AppTheme.dialogAnimation,
    builder: (ctx) => DfDialog(
      title: tr('Доступ до статистики використання',
          'Usage access'),
      actions: [
        DfButton(
          label: tr('Не зараз', 'Not now'),
          kind: DfButtonKind.secondary,
          small: true,
          onTap: () => Navigator.of(ctx).pop(false),
        ),
        DfButton(
          label: tr('Продовжити', 'Continue'),
          small: true,
          onTap: () => Navigator.of(ctx).pop(true),
        ),
      ],
      children: [
        DfText(tr(
            'Під час сесії Deep Work Fiveam перевіряє, який додаток відкритий, щоб показати екран блокування, якщо це не дозволена програма.',
            'During a Deep Work session, Fiveam checks which app is open so it can show the lock screen when the app is not on your allowed list.')),
        DfText(tr(
            'Ці дані не залишають пристрій і ніде не зберігаються. Далі Android відкриє налаштування: увімкніть там Fiveam.',
            'This data never leaves the device and is not stored. Android opens its settings next: turn Fiveam on there.')),
      ],
    ),
  );
  return yes == true;
}
