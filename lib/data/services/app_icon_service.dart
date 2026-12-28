import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
// ignore_for_file: deprecated_member_use
import '../../core/platform/app_window.dart';

class AppIconService {
  static final AppIconService _instance = AppIconService._internal();
  factory AppIconService() => _instance;
  AppIconService._internal();

  static const MethodChannel _channel =
      MethodChannel('com.dailytracker/deep_work');

  Future<bool> apply(String name) async {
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

  Future<String?> current() async {
    if (kIsWeb || !Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<String>('getAppIcon');
    } catch (_) {
      return null;
    }
  }
}
