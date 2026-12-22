import '../../widgets/df_ui.dart';
import 'package:material_ui/material_ui.dart';
import '../../../core/theme/app_theme.dart';

/// One Settings section: a label (hidden when the page header already shows
/// the same title) and the content.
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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showTitle) ...[DfLabel(title), const SizedBox(height: 8)],
          child,
        ],
      ),
    );
  }
}
