import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/localization/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../data/services/update_service.dart';
import 'app_toast.dart';
import 'df_ui.dart';

/// The update dialog. "Later" hides an optional update until a newer one; a
/// required update comes back at the next start, and sync stays off.
Future<void> showUpdateDialog(
  BuildContext context,
  UpdateLevel level,
  ReleaseInfo release,
) async {
  if (level == UpdateLevel.none) return;
  final required = level == UpdateLevel.required;
  final notes = tr(release.notesUk, release.notesEn).trim();
  final canOpen = kIsWeb || release.url.isNotEmpty;
  final update = await showAppDialog<bool>(
    context: context,
    // A required update must be read: no closing by a tap outside.
    barrierDismissible: !required,
    builder: (ctx) => DfDialog(
      title: required
          ? tr('Потрібне оновлення', 'Update required')
          : tr(
              'Вийшла версія ${release.latest}',
              'Version ${release.latest} is out',
            ),
      actions: [
        DfButton(
          label: tr('Пізніше', 'Later'),
          kind: DfButtonKind.secondary,
          onTap: () => Navigator.pop(ctx, false),
        ),
        if (canOpen)
          DfButton(
            label: tr('Оновити', 'Update'),
            onTap: () => Navigator.pop(ctx, true),
          ),
      ],
      children: [
        DfText(
          required
              ? tr(
                  'Ця версія застаріла. Синхронізацію вимкнено, щоб не зіпсувати дані. Ваші дані на пристрої в безпеці. Оновіть Fiveam до версії ${release.latest}.',
                  'This version is out of date. Sync is off so that your data is not damaged. Your data on this device is safe. Update Fiveam to version ${release.latest}.',
                )
              : tr(
                  'Оновіть Fiveam, щоб отримати виправлення й нові можливості.',
                  'Update Fiveam to get the fixes and new features.',
                ),
        ),
        if (notes.isNotEmpty) ...[
          Text(
            notes,
            style: TextStyle(fontSize: 13, height: 1.4, color: AppTheme.text),
          ),
        ],
      ],
    ),
  );
  if (update != true) {
    // "Later" or a tap outside: an optional version is not asked again.
    if (!required) await UpdateService().skip(release.latestBuild);
    return;
  }
  var opened = false;
  try {
    opened = kIsWeb
        // The web app updates itself on the server: a reload loads it.
        ? await launchUrl(Uri.base, webOnlyWindowName: '_self')
        : await launchUrl(Uri.parse(release.url),
            mode: LaunchMode.externalApplication);
  } catch (_) {}
  if (opened || !context.mounted) return;
  AppToast.show(
      context,
      tr('Не вдалося відкрити посилання: ${release.url}',
          'Could not open the link: ${release.url}'));
}
