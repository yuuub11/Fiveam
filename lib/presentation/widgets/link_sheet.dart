import 'package:material_ui/material_ui.dart';

import '../../core/localization/app_strings.dart';
import '../../core/theme/app_theme.dart';
import 'app_toast.dart';
import 'df_ui.dart';
import 'study_os_svg_icons.dart';
import '../../core/utils/error_log.dart';
import '../../core/utils/zoom_scope_helper.dart';

Future<void> showLinkSheet(
  BuildContext context, {
  required String title,
  Widget? info,
  required String link,
  List<(int, String, String?)> scopes = const [],
  required Future<void> Function(String link, int scope) onSave,

  Future<bool> Function()? onDelete,
}) {
  final controller = TextEditingController(text: link);
  var scope = scopes.isEmpty ? 0 : scopes.first.$1;
  var saving = false;

  return showDfSheet<void>(
    context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheet) {
        Future<void> save(String url) async {
          if (saving) return;
          final trimmed = url.trim();
          var normalized = '';
          if (trimmed.isNotEmpty) {
            final uri = parseSafeLessonLink(trimmed);
            if (uri == null) {
              AppToast.showError(
                ctx,
                tr(
                  'Некоректне посилання (потрібно https:// або zoommtg://)',
                  'Invalid link (use https:// or zoommtg://)',
                ),
              );
              return;
            }
            normalized = uri.toString();
          }
          setSheet(() => saving = true);
          try {
            await onSave(normalized, scope);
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
            normalized.isEmpty
                ? tr('Посилання видалено', 'Link removed')
                : tr('Посилання збережено', 'Link saved'),
          );
        }

        Future<void> remove() async {
          if (saving) return;
          setSheet(() => saving = true);
          var deleted = false;
          try {
            deleted = await onDelete!();
          } catch (e) {
            ErrorLog.note('CLASS DELETE', e);
            if (ctx.mounted) {
              AppToast.showError(
                ctx,
                tr('Не вдалося видалити пару', 'Could not delete the class'),
              );
            }
          }
          if (!ctx.mounted) return;
          if (deleted) {
            Navigator.pop(ctx);
          } else {
            setSheet(() => saving = false);
          }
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
                onTap: saving ? null : remove,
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
