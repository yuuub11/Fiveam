import 'dart:async';
import '../../widgets/personalization_panel.dart';
import '../../widgets/cupertino_wheel_time_picker.dart';
import '../../widgets/df_ui.dart';
import 'package:material_ui/material_ui.dart';
import '../../../core/localization/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../../../domain/models/planner_entities.dart';
import '../../../data/services/habits_storage_service.dart';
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
    // Night reminders: their weekday depends on the day start.
    HabitsStorageService().resyncReminders();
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
        Text(
          hhmm(_settings.dayStartHour, _settings.dayStartMinute),
          style: dfNum(size: 64, height: 1.1, letterSpacing: -2.5),
        ),
        const SizedBox(height: 4),
        Text(
          tr('О цій годині скидаються звички та план дня. Нічні справи до неї лишаються в попередньому дні.',
              'Habits and the daily plan reset at this time. Late-night items before it stay in the previous day.'),
          style: TextStyle(fontSize: 14, height: 1.45, color: AppTheme.text2),
        ),
        const SizedBox(height: 14),
        _DayBar(
            start: (_settings.dayStartHour * 60 + _settings.dayStartMinute) /
                1440),
        const SizedBox(height: 22),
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
        const SizedBox(height: 14),
        DfGroup(
          children: [
            DfRow(
              padding: const EdgeInsets.fromLTRB(16, 10, 14, 10),
              onTap: _showDayStartTimePicker,
              body: DfRowText(
                title: tr('Свій час', 'Exact time'),
                titleWeight: FontWeight.w500,
              ),
              trailing: StudyOsSvgIcons.icon(StudyOsSvgIcons.chevronRightSvg,
                  size: 19, color: AppTheme.text3),
            ),
          ],
        ),
      ],
    );
  }
}

/// 24 hours with the part that still belongs to yesterday shaded.
class _DayBar extends StatelessWidget {
  final double start;
  const _DayBar({required this.start});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Container(
            height: 34,
            color: AppTheme.surface2,
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: start == 0 ? 0.008 : start,
              heightFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: AppTheme.surface3,
                  border: Border(
                    right: BorderSide(width: 3, color: AppTheme.primaryAccent),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            for (final h in const ['00', '06', '12', '18'])
              Expanded(
                child: Text(
                  h,
                  style: dfNum(
                    size: 13,
                    weight: FontWeight.w400,
                    color: AppTheme.text2,
                  ),
                ),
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
