import 'package:material_ui/material_ui.dart';

import '../../core/localization/app_strings.dart';
import '../../data/services/external_calendar_service.dart';
import '../../data/services/google_calendar_service.dart';
import '../../data/services/settings_service.dart';
import 'app_toast.dart';

/// Switches the target; for Google runs the sign-in. Returns the applied
/// target, or null when the Google sign-in did not finish.
Future<String?> applyCalendarTarget(BuildContext context, String target) async {
  final cal = GoogleCalendarService();
  if (target == 'google') {
    final connected = SettingsService().cachedSettings.googleCalendarConnected;
    if (!connected) {
      final res = await cal.signInWithOfficialGoogle();
      if (!res.isSuccess) {
        if (context.mounted && !res.isCancelled) {
          // The reason (now always a translated text) or a general one.
          final why = res.errorMessage?.trim() ?? '';
          AppToast.showError(
              context,
              why.isNotEmpty
                  ? why
                  : tr('Не вдалося увійти в Google', 'Google sign-in failed'));
        }
        return null;
      }
    } else {
      await cal.setCalendarSyncTarget('google');
    }
  } else if (target == 'device') {
    // Calendar access denied: the target did not change.
    final ok = await cal.connectDeviceCalendar();
    if (!ok) {
      if (context.mounted) {
        AppToast.showError(context,
            tr('Немає доступу до календаря телефону', 'No access to the phone calendar'));
      }
      return null;
    }
  } else {
    await cal.setCalendarSyncTarget(target);
  }
  ExternalCalendarService().reset();
  return target;
}
