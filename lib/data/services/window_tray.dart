import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/localization/app_strings.dart';
import '../../core/utils/error_log.dart';

class WindowTray {
  WindowTray._();

  static const channel = MethodChannel('com.dailytracker/window');
  static const hintShownKey = 'tray_hint_shown_v1';

  static bool get _here => !kIsWeb && Platform.isWindows;

  static Future<void> setUp() async {
    if (!_here) return;
    try {
      channel.setMethodCallHandler((call) async {
        if (call.method != 'trayHintShown') return;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(hintShownKey, true);
      });
      final prefs = await SharedPreferences.getInstance();
      await channel.invokeMethod('setTray', {
        'open': tr('Відкрити Fiveam', 'Open Fiveam'),
        'quit': tr('Вийти', 'Quit'),
        'hint': prefs.getBool(hintShownKey) ?? false
            ? ''
            : tr('Fiveam працює далі. Щоб закрити зовсім, натисніть значок правою кнопкою і виберіть «Вийти».',
                'Fiveam is still running. To close it, right-click the icon and choose Quit.'),
      });
    } catch (e) {
      ErrorLog.note('TRAY', e);
    }
  }

  static Future<void> showWindow() async {
    if (!_here) return;
    try {
      await channel.invokeMethod('show');
    } catch (e) {
      ErrorLog.note('TRAY', e);
    }
  }
}
