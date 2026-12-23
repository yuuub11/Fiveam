import 'package:material_ui/material_ui.dart';

import '../../core/localization/app_strings.dart';
import '../../core/theme/app_theme.dart';
import 'app_toast.dart';
import 'df_ui.dart';
import 'study_os_svg_icons.dart';
import '../../core/utils/error_log.dart';

/// The editor of a class link (Zoom / Meet). [scopes] are the classes the
/// link can go to; [onSave] gets an empty link when it is removed.
Future<void> showLinkSheet(
  BuildContext context, {
  required String title,
  Widget? info,
  required String link,
  List<(int, String, String?)> scopes = const [],
  required Future<void> Function(String link, int scope) onSave,

  /// Deletes the class itself (own classes only). True when it is gone.
  Future<bool> Function()? onDelete,
}) {
  final controller = TextEditingController(text: link);
  var scope = scopes.isEmpty ? 0 : scopes.first.$1;
  // A second tap while saving must not pop the screen below.
  var saving = false;

  return showDfSheet<void>(
    context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheet) {
        Future<void> save(String url) async {
          if (saving) return;
          setSheet(() => saving = true);
          try {
            await onSave(url, scope);
          } catch (e) {
            ErrorLog.note('LINK SAVE', e);
            if (!ctx.mounted) return;
            setSheet(() => saving = false);
            AppToast.showError(
              ctx,
              tr('Не вдалося зберегти посилання', 'Could not save the link'),
            );
            return;
          }
          if (!ctx.mounted) return;
          Navigator.pop(ctx);
          if (!context.mounted) return;
          AppToast.showSuccess(
            context,
            url.isEmpty
                ? tr('Посилання видалено', 'Link removed')
                : tr('Посилання збережено', 'Link saved'),
          );
        }

        return DfSheetBody(
          title: title,
          showClose: true,
        trailing: onDelete == null
            ? null
            : DfIconButton(
                svg: StudyOsSvgIcons.trashSvg,
                color: AppTheme.danger,
                tooltip: tr('Видалити пару', 'Delete class'),
                onTap: () async {
                  if (await onDelete() && ctx.mounted) Navigator.pop(ctx);
                },
              ),
          children: [
            ?info,
            DfField(
              controller: controller,
              label: tr('Посилання Zoom або Meet', 'Zoom or Meet link'),
              hint: 'https://zoom.us/j/…',
              keyboardType: TextInputType.url,
              paste: true,
            ),
            if (scopes.isNotEmpty)
              DfLabeled(
                tr('Для яких пар', 'Which classes'),
                child: DfOptions<int>(
                  value: scope,
                  items: scopes,
                  onChanged: (v) => setSheet(() => scope = v),
                ),
              ),
            Row(
              children: [
                if (link.isNotEmpty) ...[
                  DfButton(
                    label: tr('Прибрати', 'Remove'),
                    kind: DfButtonKind.danger,
                    onTap: saving ? null : () => save(''),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: DfButton(
                    expand: true,
                    label: AppStrings.save,
                    onTap: saving ? null : () => save(controller.text.trim()),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    ),
  ).whenComplete(() => disposeAfterClose([controller]));
}
