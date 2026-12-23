// Web stand-in for the parts of `package:window_manager/legacy.dart` that
// the app uses (see app_window.dart). Web has no desktop window, so every
// call does nothing.
import 'dart:ui' show Brightness, Color, Size;

class WindowOptions {
  const WindowOptions({
    this.size,
    this.center,
    this.minimumSize,
    this.backgroundColor,
    this.skipTaskbar,
    this.title,
  });

  final Size? size;
  final bool? center;
  final Size? minimumSize;
  final Color? backgroundColor;
  final bool? skipTaskbar;
  final String? title;
}

class _NoWindow {
  Future<void> ensureInitialized() async {}
  Future<void> waitUntilReadyToShow(
      [WindowOptions? options, void Function()? callback]) async {}
  Future<void> show({bool inactive = false}) async {}
  Future<void> focus() async {}
  Future<void> setAlwaysOnTop(bool isAlwaysOnTop) async {}
  Future<void> setTitle(String title) async {}
  Future<void> setIcon(String iconPath) async {}
  Future<void> setBrightness(Brightness brightness) async {}
}

final windowManager = _NoWindow();
