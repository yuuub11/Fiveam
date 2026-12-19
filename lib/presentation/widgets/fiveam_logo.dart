import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';

/// The Fiveam app logo. It takes the variant that contrasts with the theme:
/// the light tile on a dark theme, the dark tile on a light theme.
class FiveamLogo extends StatelessWidget {
  final double size;
  const FiveamLogo({super.key, this.size = 24});

  @override
  Widget build(BuildContext context) {
    final asset = AppTheme.isDark
        ? 'assets/icons/app_icon_light.png'
        : 'assets/icons/app_icon_dark.png';
    return Image.asset(
      asset,
      width: size,
      height: size,
      cacheWidth:
          (size * MediaQuery.devicePixelRatioOf(context)).round().clamp(1, 1024),
      filterQuality: FilterQuality.medium,
      semanticLabel: 'Fiveam',
    );
  }
}
