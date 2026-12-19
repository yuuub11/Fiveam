import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
// window_manager 0.7 legacy API (finds the app window also while it is
// hidden or inactive); a no-op stand-in on web. See app_window.dart.
// ignore_for_file: deprecated_member_use
import '../../core/platform/app_window.dart';

/// The app icon shown by the OS. The user's choice is stored in
/// [UiPrefsService.appIcon]; this service only reads and changes the icon
/// on the device.
class AppIconService {
  static final AppIconService _instance = AppIconService._internal();
  factory AppIconService() => _instance;
  AppIconService._internal();

  /// The Android side handles icons on the same channel as Deep Work.
  static const MethodChannel _channel =
      MethodChannel('com.dailytracker/deep_work');

  /// Switches the app icon: dark | light | accent.
  /// Android: the launcher icon. Windows: the window and taskbar icon.
  Future<bool> apply(String name) async {
    // The three known icons only, on every platform.
    if (kIsWeb || !const {'dark', 'light', 'accent'}.contains(name)) {
      return false;
    }
    if (Platform.isWindows) {
      try {
        await windowManager.setIcon('assets/icons/app_icon_$name.ico');
        return true;
      } catch (_) {
        return false;
      }
    }
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('setAppIcon', {'name': name}) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// The icon the Android launcher shows now (dark | light | accent), or
  /// null where it cannot be read.
  Future<String?> current() async {
    if (kIsWeb || !Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<String>('getAppIcon');
    } catch (_) {
      return null;
    }
  }
}
