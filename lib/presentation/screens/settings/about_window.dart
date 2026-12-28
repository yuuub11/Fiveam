import 'package:material_ui/material_ui.dart';

import '../../../core/localization/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/services/feedback_service.dart';
import '../../widgets/df_ui.dart';
import '../../widgets/study_os_svg_icons.dart';
import 'settings_window_card.dart';

class AboutWindow extends StatelessWidget {
  final bool showTitle;
  const AboutWindow({super.key, this.showTitle = true});

  @override
  Widget build(BuildContext context) {
    return SettingsWindowCard(
      showTitle: showTitle,
      title: tr('Про застосунок', 'About'),
      svg: StudyOsSvgIcons.layersSvg,
      child: DfGroup(
        children: [
          DfRow(
            body: DfRowText(
              title: tr('Версія', 'Version'),
              subtitle: FeedbackService.appVersion,
            ),
          ),
          DfRow(
            onTap: () => showLicensePage(
              context: context,
              applicationName: 'Fiveam',
              applicationVersion: FeedbackService.appVersion,
            ),
            body: DfRowText(title: tr('Ліцензії', 'Licenses')),
            trailing: StudyOsSvgIcons.icon(
              StudyOsSvgIcons.chevronRightSvg,
              color: AppTheme.text3,
              size: 16,
            ),
          ),
        ],
      ),
    );
  }
}
