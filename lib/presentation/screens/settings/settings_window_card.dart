import '../../widgets/df_ui.dart';
import 'package:material_ui/material_ui.dart';
import '../../../core/theme/app_theme.dart';

/// The card of one Settings section: a title row (hidden when the page
/// header already shows the same title) and the content.
class SettingsWindowCard extends StatelessWidget {
  final String title;
  final String svg;
  final Widget child;
  final bool showTitle;

  const SettingsWindowCard({
    super.key,
    required this.title,
    required this.svg,
    required this.child,
    this.showTitle = true,
  });

  @override
  Widget build(BuildContext context) {
    return DfEnter(
      offset: const Offset(22, 0),
      duration: AppMotion.of(context, const Duration(milliseconds: 280)),
      child: DfCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (showTitle) ...[
              Row(
                children: [
                  DfIconTile(svg),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      title,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.2,
                        color: AppTheme.text,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
            ],
            child,
          ],
        ),
      ),
    );
  }
}
