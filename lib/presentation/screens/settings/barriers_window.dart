import 'dart:async';
import '../../widgets/df_ui.dart';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import '../../../core/localization/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/services/deep_work_service.dart';
import '../../../data/services/alarm_service.dart';
import '../../widgets/study_os_svg_icons.dart';
import '../../widgets/permission_dialogs.dart';
import '../../widgets/usage_access_dialog.dart';

/// Settings → Permissions (Android): notifications, battery, and the two
/// Deep Work permissions. Reads them again when the user comes back from a
/// system page.
class BarriersWindow extends StatefulWidget {
  const BarriersWindow({super.key});

  @override
  State<BarriersWindow> createState() => _BarriersWindowState();
}

class _BarriersWindowState extends State<BarriersWindow> {
  final DeepWorkService _deepWorkService = DeepWorkService();
  bool _hasOverlayPermission = false;
  bool _hasUsagePermission = false;
  bool _notificationsAllowed = true;
  bool _batteryUnrestricted = true;
  AppLifecycleListener? _life;

  @override
  void initState() {
    super.initState();
    // Back from a system settings page: show the new state.
    _life = AppLifecycleListener(onResume: () {
      unawaited(_refreshReminderPermissions());
      unawaited(_loadDeepWorkPermissions());
    });
    unawaited(_refreshReminderPermissions());
    unawaited(_loadDeepWorkPermissions());
  }

  @override
  void dispose() {
    _life?.dispose();
    super.dispose();
  }

  Future<void> _loadDeepWorkPermissions() async {
    if (kIsWeb || !Platform.isAndroid) return;
    final overlay = await _deepWorkService.checkOverlayPermission();
    final usage = await _deepWorkService.checkUsageStatsPermission();
    if (mounted) {
      setState(() {
        _hasOverlayPermission = overlay;
        _hasUsagePermission = usage;
      });
    }
  }

  /// Notification and battery state, read again when the user comes
  /// back from the system pages (see _life).
  Future<void> _refreshReminderPermissions() async {
    final allowed = await AlarmService().notificationsAllowed();
    final battery = await _deepWorkService.checkBatteryUnrestricted();
    if (mounted) {
      setState(() {
        _notificationsAllowed = allowed;
        _batteryUnrestricted = battery;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget perm(String title, String sub, bool granted, VoidCallback onTap) =>
        DfRow(
          leading: DfIconTile(
            granted
                ? StudyOsSvgIcons.checkSvg
                : StudyOsSvgIcons.alertTriangleSvg,
            color: granted ? AppTheme.success : AppTheme.warning,
          ),
          body: DfRowText(title: title, subtitle: sub),
          trailing: granted
              ? DfPill(tr('Надано', 'Granted'),
                  dot: true, color: AppTheme.success)
              : DfButton(
                  label: tr('Надати', 'Grant'), small: true, onTap: onTap),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 0, 2, 12),
          child: Text(
            tr('Щоб нагадування приходили, навіть коли телефон спить.',
                'So reminders arrive, even when the phone sleeps.'),
            style:
                TextStyle(fontSize: 13.5, height: 1.4, color: AppTheme.text2),
          ),
        ),
        DfGroup(
          children: [
            perm(
              tr('Сповіщення', 'Notifications'),
              tr('Без них нагадування не зʼявляться',
                  'Without them no reminder shows'),
              _notificationsAllowed,
              () async {
                // A dialog or the system page; back in the app this
                // screen reads the new state (_life).
                await AlarmService().askNotificationsAgain();
                await _refreshReminderPermissions();
              },
            ),
            perm(
              tr('Без обмежень батареї', 'Battery: unrestricted'),
              tr('Samsung не присипляє Fiveam у фоні',
                  'The phone does not put Fiveam to sleep'),
              _batteryUnrestricted,
              () async {
                await _deepWorkService.openBatterySettings();
              },
            ),
          ],
        ),
        const SizedBox(height: 20),
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 0, 2, 12),
          child: Text(
            tr('Потрібні, щоб Deep Work показував екран блокування поверх інших додатків.',
                'Needed so Deep Work can show its lock screen over other apps.'),
            style:
                TextStyle(fontSize: 13.5, height: 1.4, color: AppTheme.text2),
          ),
        ),
        DfGroup(
          children: [
            perm(
              tr('Поверх інших вікон', 'Display over other apps'),
              tr('Екран блокування під час сесії',
                  'Lock screen during a session'),
              _hasOverlayPermission,
              () async {
                if (!await confirmOverlay(context)) return;
                await _deepWorkService.requestOverlayPermission();
                final val = await _deepWorkService.checkOverlayPermission();
                if (mounted) setState(() => _hasOverlayPermission = val);
              },
            ),
            perm(
              tr('Статистика використання', 'Usage access'),
              tr('Бачити, який додаток відкрито', 'See which app is open'),
              _hasUsagePermission,
              () async {
                if (!await confirmUsageAccess(context)) return;
                await _deepWorkService.requestUsageStatsPermission();
                final val = await _deepWorkService.checkUsageStatsPermission();
                if (mounted) setState(() => _hasUsagePermission = val);
              },
            ),
          ],
        ),
      ],
    );
  }

}
