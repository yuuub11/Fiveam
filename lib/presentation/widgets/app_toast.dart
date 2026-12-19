import '../../core/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'df_ui.dart';
import 'study_os_svg_icons.dart';

/// Floating, auto-dismissing toast notifications that never get stuck,
/// never block the bottom navigation bar or floating action buttons,
/// and schedule safely post-frame to prevent Web layout/animation deadlocks.
class AppToast {
  static final GlobalKey<ScaffoldMessengerState> rootScaffoldMessengerKey =
      GlobalKey<ScaffoldMessengerState>();

  static void show(
    BuildContext context,
    String message, {
    Duration duration = const Duration(milliseconds: 2400),
    SnackBarAction? action,
    Color? backgroundColor,
    IconData? icon,
    String? svg,
  }) {
    // Design toast (inverted plaque, rise + fade). SnackBar is kept only for toasts with an action.
    if (action == null) {
      final toastCtx =
          context.mounted ? context : rootScaffoldMessengerKey.currentContext;
      if (toastCtx != null && toastCtx.mounted) {
        DfToast.show(toastCtx, message,
            duration: duration,
            // Every kind keeps its icon; an error shows it in red, the
            // others in the toast's text colour.
            svg: svg,
            iconColor: backgroundColor == AppTheme.danger ? AppTheme.danger : null);
        return;
      }
    }
    ScaffoldMessengerState? capturedMessenger;
    if (context.mounted) {
      try {
        capturedMessenger = ScaffoldMessenger.maybeOf(context);
      } catch (_) {}
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      final messenger =
          capturedMessenger ?? rootScaffoldMessengerKey.currentState;
      if (messenger == null || !messenger.mounted) return;

      // Safely clear all queued snackbars to prevent backlogs
      messenger.clearSnackBars();

      SnackBarAction? safeAction;
      if (action != null) {
        safeAction = SnackBarAction(
          label: action.label,
          textColor: action.textColor,
          disabledTextColor: action.disabledTextColor,
          backgroundColor: action.backgroundColor,
          disabledBackgroundColor: action.disabledBackgroundColor,
          onPressed: () {
            try {
              messenger.hideCurrentSnackBar(
                  reason: SnackBarClosedReason.action);
            } catch (_) {}
            action.onPressed();
          },
        );
      }

      final iconFg =
          backgroundColor == AppTheme.danger ? AppTheme.danger : AppTheme.bg;
      final controller = messenger.showSnackBar(
        SnackBar(
          content: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (svg != null) ...[
                StudyOsSvgIcons.icon(svg, color: iconFg, size: 18),
                const SizedBox(width: 8),
              ] else if (icon != null) ...[
                Icon(icon, color: iconFg, size: 18),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  message,
                  style: TextStyle(
                    color: AppTheme.bg,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          duration: duration,
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.only(left: 16, right: 16, bottom: 84),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          backgroundColor: AppTheme.text,
          elevation: 0,
          action: safeAction,
          dismissDirection: DismissDirection.horizontal,
        ),
      );

      // Force guaranteed dismissal fallback after duration + 300ms
      Future.delayed(duration + const Duration(milliseconds: 300), () {
        try {
          controller.close();
        } catch (_) {}
      });
    });
  }

  static void showSuccess(BuildContext context, String message,
      {SnackBarAction? action}) {
    show(
      context,
      message,
      svg: StudyOsSvgIcons.checkCircleSvg,
      action: action,
    );
  }

  static void showInfo(BuildContext context, String message,
      {SnackBarAction? action}) {
    show(
      context,
      message,
      svg: StudyOsSvgIcons.infoSvg,
      action: action,
    );
  }

  static void showError(BuildContext context, String message) {
    show(
      context,
      message,
      svg: StudyOsSvgIcons.alertCircleSvg,
      backgroundColor: AppTheme.danger,
      duration: const Duration(milliseconds: 3200),
    );
  }
}
