import 'dart:async';
import '../../widgets/personalization_panel.dart';
import '../../../data/services/ui_prefs_service.dart';
import '../../widgets/df_ui.dart';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import '../../../core/localization/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../../../domain/models/planner_entities.dart';
import '../../../data/services/settings_service.dart';
import '../../../data/services/subject_tasks_service.dart';
import '../../../data/services/alarm_service.dart';
import '../../../data/services/habits_storage_service.dart';
import '../../../data/services/tasks_storage_service.dart';
import '../../widgets/app_toast.dart';
import '../../widgets/study_os_svg_icons.dart';

/// "25 хв", "1 год", "1 год 30 хв".
String leadTimeLabel(int m) {
  if (m < 60) return tr('$m хв', '$m min');
  final h = m ~/ 60, r = m % 60;
  return r == 0 ? tr('$h год', '$h h') : tr('$h год $r хв', '$h h $r min');
}

/// Settings → Notifications: lead time, kinds, sound and vibration.
class AlarmsWindow extends StatefulWidget {
  const AlarmsWindow({super.key});

  @override
  State<AlarmsWindow> createState() => _AlarmsWindowState();
}

class _AlarmsWindowState extends State<AlarmsWindow> {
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

  @override
  Widget build(BuildContext context) {
    final lead = _settings.alarmLeadMinutes;
    final custom = lead != 0 && lead != 5;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DfLabel(tr('Коли нагадувати', 'When to remind')),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            DfChip(
              label: tr('В час події', 'At start'),
              selected: lead == 0,
              onTap: () => _setAlarmLead(0),
            ),
            DfChip(
              label: tr('За 5 хв', '5 min before'),
              selected: lead == 5,
              onTap: () => _setAlarmLead(5),
            ),
            DfChip(
              label: custom
                  ? tr('За ${leadTimeLabel(lead)}',
                      '${leadTimeLabel(lead)} before')
                  : tr('Свій час', 'Custom'),
              selected: custom,
              onTap: _pickCustomLead,
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 8, 2, 0),
          child: Text(
            lead == 0
                ? tr('Сповіщення приходить у момент початку події.',
                    'The notification arrives when the event starts.')
                : tr(
                    'Сповіщення приходить за ${leadTimeLabel(lead)} до початку і в момент початку.',
                    'Notifications arrive ${leadTimeLabel(lead)} before and at the start.'),
            style:
                TextStyle(fontSize: 14, height: 1.45, color: AppTheme.text2),
          ),
        ),
        const SizedBox(height: 22),
        DfLabel(tr('Що надсилати', 'What to send')),
        const SizedBox(height: 8),
        ListenableBuilder(
          listenable: UiPrefsService(),
          builder: (context, _) {
            final ui = UiPrefsService();
            Widget row(NotifyKind k, String uk, String en, String subUk,
                    String subEn) =>
                DfRow(
                  onTap: () => _setNotify(k, !ui.notifies(k)),
                  body:
                      DfRowText(title: tr(uk, en), subtitle: tr(subUk, subEn)),
                  trailing: DfSwitch(
                      value: ui.notifies(k),
                      onChanged: (v) => _setNotify(k, v)),
                );
            return DfGroup(
              children: [
                row(NotifyKind.plan, 'План на день', 'Daily plan',
                    'Перед початком пункту', 'Before an item starts'),
                row(NotifyKind.habits, 'Звички', 'Habits',
                    'У час нагадування звички', 'At the habit reminder time'),
                row(NotifyKind.kpiDeadlines, 'Дедлайни КПІ', 'KPI deadlines',
                    'Перед кінцевим терміном', 'Before the due date'),
                row(NotifyKind.weeklyGoal, 'Ціль на тиждень', 'Weekly goal',
                    'Щонеділі о 7:30', 'Every Sunday at 7:30'),
                row(NotifyKind.monthlyGoal, 'Ціль на місяць', 'Monthly goal',
                    '1-го числа о 7:30', 'On the 1st at 7:30'),
              ],
            );
          },
        ),
        const SizedBox(height: 22),
        const NotifyExtrasPanel(),
        const SizedBox(height: 14),
        DfGroup(
          children: [
            DfRow(
              onTap: () => _setAlarmVibration(!_settings.alarmVibration),
              body: DfRowText(
                title: tr('Вібрація телефона', 'Phone vibration'),
                subtitle: tr('Для звичок та нагадувань',
                    'For habits and reminders'),
              ),
              trailing: DfSwitch(
                value: _settings.alarmVibration,
                onChanged: _setAlarmVibration,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        DfButton(
          expand: true,
          kind: DfButtonKind.secondary,
          svg: StudyOsSvgIcons.bellSvg,
          label: tr('Перевірити сповіщення', 'Test notification'),
          onTap: () async {
            // Windows has no system notifications in this version: say so
            // instead of reporting a test that shows nothing.
            if (!kIsWeb && Platform.isWindows) {
              AppToast.showInfo(
                  context,
                  tr('На Windows сповіщення поки не показуються. Нагадування працюють на Android.',
                      'Notifications are not shown on Windows yet. Reminders work on Android.'));
              return;
            }
            // Nothing is shown when the phone blocks notifications or quiet
            // hours are on: say so instead of "sent".
            if (!await AlarmService().notificationsAllowed()) {
              if (!context.mounted) return;
              AppToast.showInfo(
                  context,
                  tr('Сповіщення вимкнено в налаштуваннях телефону',
                      'Notifications are off in the phone settings'));
              return;
            }
            if (await fiveamQuietNow()) {
              if (!context.mounted) return;
              AppToast.showInfo(
                  context,
                  tr('Зараз тихі години: сповіщення не показується',
                      'Quiet hours are on now: no notification is shown'));
              return;
            }
            if (!context.mounted) return;
            AppToast.showSuccess(
                context, tr('Тестове сповіщення надіслано', 'Test sent'));
            await AlarmService().triggerDesktopAlarm(
              tr('Тестове сповіщення Fiveam', 'Fiveam test notification'),
            );
          },
        ),
      ],
    );
  }

  Future<void> _setAlarmLead(int minutes) async {
    final upd = _settings.copyWith(alarmLeadMinutes: minutes);
    await _settingsService.saveSettings(upd);
    // Plan reminders already set move to the new lead time.
    TasksStorageService().resyncAlarms();
    if (mounted) setState(() {});
  }

  Future<void> _setNotify(NotifyKind k, bool v) async {
    await UiPrefsService().setNotify(k, v);
    if (!AlarmService.isReady) return;
    // Reminders planned before the change follow the switch at once:
    // off cancels them, on plans them again.
    switch (k) {
      case NotifyKind.weeklyGoal:
      case NotifyKind.monthlyGoal:
        await AlarmService().scheduleGoalReminders();
      case NotifyKind.plan:
        TasksStorageService().resyncAlarms();
      case NotifyKind.kpiDeadlines:
        TasksStorageService().resyncAlarms();
        unawaited(SubjectTasksService().resyncAlarms());
      case NotifyKind.habits:
        HabitsStorageService().resyncReminders();
    }
  }

  Future<void> _setAlarmVibration(bool v) async {
    final upd = _settings.copyWith(alarmVibration: v);
    await _settingsService.saveSettings(upd);
    if (mounted) setState(() {});
  }

  /// Any lead time from 1 minute to 24 hours.
  Future<void> _pickCustomLead() async {
    final current = _settings.alarmLeadMinutes;
    final ctrl = TextEditingController(
        text: current == 0 || current == 5 ? '' : '$current');
    final shake = GlobalKey<DfShakeState>();
    final picked = await showDfSheet<int>(
      context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSheet) {
        void submit() {
          final v = int.tryParse(ctrl.text.trim());
          if (v == null || v < 1 || v > 1440) {
            shake.currentState?.shake();
            return;
          }
          Navigator.pop(ctx, v);
        }

        return DfSheetBody(
          title: tr('Свій час нагадування', 'Custom reminder time'),
          subtitle: tr('За скільки хвилин до початку (1–1440)',
              'Minutes before the start (1–1440)'),
          children: [
            DfShake(
              key: shake,
              child: TextField(
                controller: ctrl,
                autofocus: true,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                onSubmitted: (_) => submit(),
                style: dfNum(size: 17),
                decoration: InputDecoration(
                  hintText: '15',
                  suffixText: tr('хв', 'min'),
                ),
              ),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final m in const [10, 15, 30, 60, 120, 1440])
                  DfChip(
                    label: leadTimeLabel(m),
                    selected: ctrl.text == '$m',
                    onTap: () => setSheet(() => ctrl.text = '$m'),
                  ),
              ],
            ),
            DfButton(
              label: tr('Зберегти', 'Save'),
              expand: true,
              onTap: submit,
            ),
          ],
        );
      }),
    );
    disposeAfterClose([ctrl]);
    if (picked != null) await _setAlarmLead(picked);
  }
}
