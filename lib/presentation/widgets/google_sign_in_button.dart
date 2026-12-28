import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../core/theme/app_theme.dart';
import 'df/df_core.dart';

/// "Sign in with Google" button per Google's branding guidelines.
class GoogleSignInButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final bool busy;

  /// The large main button of the welcome screen: accent fill, the "G" on
  /// a white circle.
  final bool filled;

  const GoogleSignInButton({
    super.key,
    required this.label,
    this.onTap,
    this.busy = false,
    this.filled = false,
  });

  /// Official standard-colour "G". Do not recolour or resize unevenly.
  static const gLogoSvg =
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 48 48">'
      '<path fill="#EA4335" d="M24 9.5c3.54 0 6.71 1.22 9.21 3.6l6.85-6.85C35.9 2.38 30.47 0 24 0 14.62 0 6.51 5.38 2.56 13.22l7.98 6.19C12.43 13.72 17.74 9.5 24 9.5z"/>'
      '<path fill="#4285F4" d="M46.98 24.55c0-1.57-.15-3.09-.38-4.55H24v9.02h12.94c-.58 2.96-2.26 5.48-4.78 7.18l7.73 6c4.51-4.18 7.09-10.36 7.09-17.65z"/>'
      '<path fill="#FBBC05" d="M10.53 28.59c-.48-1.45-.76-2.99-.76-4.59s.27-3.14.76-4.59l-7.98-6.19C.92 16.46 0 20.12 0 24c0 3.88.92 7.54 2.56 10.78l7.97-6.19z"/>'
      '<path fill="#34A853" d="M24 48c6.48 0 11.93-2.13 15.89-5.81l-7.73-6c-2.15 1.45-4.92 2.3-8.16 2.3-6.26 0-11.57-4.22-13.47-9.91l-7.98 6.19C6.51 42.62 14.62 48 24 48z"/>'
      '</svg>';

  @override
  Widget build(BuildContext context) {
    // Google's dark and light themes (fill, 1px stroke, text).
    final dark = AppTheme.isDark;
    final bg = filled
        ? AppTheme.accentFill
        : dark ? const Color(0xFF131314) : const Color(0xFFFFFFFF);
    final stroke = dark ? const Color(0xFF8E918F) : const Color(0xFF747775);
    final fg = filled
        ? AppTheme.accentFg
        : dark ? const Color(0xFFE3E3E3) : const Color(0xFF1F1F1F);
    final enabled = onTap != null && !busy;

    return Semantics(
      button: true,
      label: label,
      child: DfPressable(
        onTap: enabled
            ? () {
                FocusManager.instance.primaryFocus?.unfocus();
                onTap!();
              }
            : null,
        child: AnimatedOpacity(
          duration: AppMotion.of(context, AppMotion.fast),
          opacity: enabled ? 1 : 0.6,
          child: Container(
            height: filled ? 60 : 48,
            width: double.infinity,
            padding: const EdgeInsets.only(left: 12, right: 12),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(filled ? 16 : 24),
              border: filled ? null : Border.all(color: stroke),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (filled)
                  Container(
                    width: 34,
                    height: 34,
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                    ),
                    child: SvgPicture.string(gLogoSvg, width: 20, height: 20),
                  )
                else
                  SvgPicture.string(gLogoSvg, width: 20, height: 20),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: fg,
                      fontSize: filled ? 18 : 14,
                      height: 20 / 14,
                      fontWeight:
                          filled ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
                if (busy) ...[
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: fg),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
