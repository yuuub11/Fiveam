import '../../core/theme/app_theme.dart';
import 'df_ui.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/localization/app_strings.dart';

/// Universal centered confirmation dialog for destructive actions (e.g. deletions).
/// Matches DayForge dark theme aesthetics (#16161D, #2E2E3E border, AppTheme.danger).
class AppConfirmDialog extends StatelessWidget {
  final String title;
  final String? message;
  final String? confirmLabel;
  final String? cancelLabel;

  const AppConfirmDialog({
    super.key,
    required this.title,
    this.message,
    this.confirmLabel,
    this.cancelLabel,
  });

  /// Displays the modal dialog and returns `true` if the user confirms, `false` otherwise.
  static Future<bool> show(
    BuildContext context, {
    String? title,
    String? message,
    String? confirmLabel,
    String? cancelLabel,
  }) async {
    final result = await showAppDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierColor: AppTheme.scrim,
      animationStyle: AppTheme.dialogAnimation,
      builder: (ctx) => AppConfirmDialog(
        title: title ??
            tr('Ви точно хочете видалити?', 'Are you sure you want to delete?'),
        message: message,
        confirmLabel: confirmLabel,
        cancelLabel: cancelLabel,
      ),
    );
    return result ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final cLabel = confirmLabel ?? tr('Видалити', 'Delete');
    final canLabel = cancelLabel ?? tr('Скасувати', 'Cancel');
    return DfDialog(
      title: title,
      actions: [
        DfButton(
          label: canLabel,
          kind: DfButtonKind.secondary,
          small: true,
          onTap: () => Navigator.of(context).pop(false),
        ),
        DfButton(
          label: cLabel,
          kind: DfButtonKind.danger,
          small: true,
          onTap: () => Navigator.of(context).pop(true),
        ),
      ],
      children: [
        if (message != null && message!.trim().isNotEmpty)
          DfText(message!.trim()),
      ],
    );
  }
}
