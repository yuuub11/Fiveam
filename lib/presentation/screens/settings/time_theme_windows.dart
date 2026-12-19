import 'dart:async';
import '../../widgets/personalization_panel.dart';
import '../../widgets/cupertino_wheel_time_picker.dart';
import '../../widgets/df_ui.dart';
import 'package:material_ui/material_ui.dart';
import '../../../core/localization/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../../../domain/models/planner_entities.dart';
import '../../../data/services/settings_service.dart';
import '../../../data/services/tasks_storage_service.dart';
import '../../widgets/app_toast.dart';
import '../../widgets/theme_picker_sheet.dart';
import '../../widgets/study_os_svg_icons.dart';
import '../../../core/utils/time_format.dart';

/// Settings → Logical day: when a day starts (05:00 by default).
class TimeWindow extends StatefulWidget {
  const TimeWindow({super.key});

  @override
  State<TimeWindow> createState() => _TimeWindowState();
}

class _TimeWindowState extends State<TimeWindow> {
  final SettingsService _settingsService = SettingsService();
  UserSettings get _settings => _settingsService.cachedSettings;

  @override
  void initState() {
    super.initState();
    _settingsService.addListener(_onSettings);
  }

  @override
  void dispose() {
    _settingsService.removeListener(_onSettings);
    super.dispose();
  }

  void _onSettings() {
    if (mounted) setState(() {});
  }

  Future<void> _updateDayStartTime(int hour, int minute) async {
    final oldMinutes = _settings.dayStartHour * 60 + _settings.dayStartMinute;
    final updated =
        _settings.copyWith(dayStartHour: hour, dayStartMinute: minute);
    await _settingsService.saveSettings(updated);
    // Plan items between the old and the new start keep their moment (they
    // moved by a day before, with their calendar events and reminders).
    await TasksStorageService()
        .keepSlotMomentsForDayStart(oldMinutes, hour * 60 + minute);
    if (!mounted) return;
    final timeStr =
        hhmm(hour, minute);
    AppToast.showSuccess(
      context,
      tr('Початок логічної доби змінено на $timeStr',
          'Logical day start changed to $timeStr'),
    );
  }

  Future<void> _showDayStartTimePicker() async {
    final t = await CupertinoWheelTimePicker.show(
      context,
      initialTime: TimeOfDay(
          hour: _settings.dayStartHour, minute: _settings.dayStartMinute),
      title: tr('Початок доби', 'Day starts at'),
    );
    if (t != null) await _updateDayStartTime(t.hour, t.minute);
  }

  @override
  Widget build(BuildContext context) {
    const presets = [(0, 0), (1, 0), (2, 0), (3, 0), (5, 0)];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 0, 2, 12),
          child: Text(
            tr('О цій годині скидаються звички та план дня. Нічні справи до неї лишаються в попередньому дні.',
                'Habits and the daily plan reset at this time. Late-night items before it stay in the previous day.'),
            style:
                TextStyle(fontSize: 13.5, height: 1.4, color: AppTheme.text2),
          ),
        ),
        DfGroup(
          children: [
            DfRow(
              onTap: _showDayStartTimePicker,
              leading: const DfIconTile(StudyOsSvgIcons.clockHourSvg),
              body: DfRowText(
                title: tr('Початок доби', 'Day starts at'),
                subtitle: tr('Натисніть, щоб вибрати точний час',
                    'Tap to pick the exact time'),
              ),
              trailing: Text(
                hhmm(_settings.dayStartHour, _settings.dayStartMinute),
                style: dfNum(size: 17),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        DfLabel(tr('Швидкий вибір', 'Presets')),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final p in presets)
              DfChip(
                label: hhmm(p.$1, p.$2),
                selected: _settings.dayStartHour == p.$1 &&
                    _settings.dayStartMinute == p.$2,
                onTap: () => _updateDayStartTime(p.$1, p.$2),
              ),
          ],
        ),
      ],
    );
  }
}

/// Settings → Look: palette, accent and Personalization.
class ThemeWindow extends StatelessWidget {
  const ThemeWindow({super.key});

  @override
  Widget build(BuildContext context) {
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ThemePickerPanel(compact: true),
        SizedBox(height: 22),
        SizedBox(height: 8),
        PersonalizationPanel(),
      ],
    );
  }
}
