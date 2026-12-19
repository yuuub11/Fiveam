import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'time_format.dart';

/// The last app errors on this device, for a bug report. Only the error type
/// and the first app line: the message can hold the user's own text.
class ErrorLog {
  ErrorLog._();

  /// The SharedPreferences key (per device: not in a backup file).
  static const String storageKey = 'error_log_v1';
  static const String _key = storageKey;
  static const int maxEntries = 20;

  static final List<String> _entries = [];
  static bool _loaded = false;

  /// Lines like "2026-12-05 14:03 StateError at lib/main.dart:812".
  static List<String> get entries => List.unmodifiable(_entries);

  /// The read of the stored lines; saves wait for it (see [_save]).
  static Future<void>? _loading;

  static Future<void> load() {
    if (_loaded) return _loading ?? Future.value();
    _loaded = true;
    return _loading = _read();
  }

  static Future<void> _read() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_key);
      if (raw == null) return;
      final list = jsonDecode(raw);
      if (list is List) {
        // An error recorded while this read ran stays on top; the stored
        // lines go after it (the same error only once).
        final seen = {for (final e in _entries) _what(e)};
        for (final e in list.whereType<String>()) {
          if (_entries.length >= maxEntries) break;
          if (seen.add(_what(e))) _entries.add(e);
        }
      }
    } catch (_) {}
  }

  /// A line without its time (the first 17 characters).
  static String _what(String line) =>
      line.length > 17 ? line.substring(17) : line;

  /// Records [error]. Never throws: it runs inside the error handlers.
  static void record(Object error, StackTrace? stack) {
    try {
      final line = describe(error, stack, DateTime.now());
      // The same error over and over (a broken build in a list) is kept
      // once at the top. The first 17 characters are the time.
      final what = _what(line);
      _entries.removeWhere((e) => e.length > 17 && e.substring(17) == what);
      _entries.insert(0, line);
      if (_entries.length > maxEntries) {
        _entries.removeRange(maxEntries, _entries.length);
      }
      _save();
    } catch (_) {}
  }

  /// After the stored lines are read: a save before that would replace
  /// them with the new line only.
  static void _save() {
    (_loading ?? Future<void>.value())
        .then((_) => SharedPreferences.getInstance())
        .then((p) => p.setString(_key, jsonEncode(_entries)))
        .catchError((Object _) => false);
  }

  /// One line: time, error type and where it happened in app code.
  @visibleForTesting
  static String describe(Object error, StackTrace? stack, DateTime at) {
    final when = '${at.year}-${pad2(at.month)}-${pad2(at.day)} '
        '${pad2(at.hour)}:${pad2(at.minute)}';
    return '$when ${error.runtimeType} at ${_appFrame(stack)}';
  }

  /// The first stack line in the app's own code ("lib/...:line"), or
  /// "?" when there is none (an obfuscated release build has no names).
  static String _appFrame(StackTrace? stack) {
    if (stack == null) return '?';
    final m = RegExp(r'package:daily_tracker_app/([^\s:)]+):(\d+)')
        .firstMatch(stack.toString());
    return m == null ? '?' : 'lib/${m.group(1)}:${m.group(2)}';
  }

  /// Removes every line, here and in storage (a data reset).
  static Future<void> clear() async {
    // A read still running would bring the stored lines back.
    try {
      await _loading;
    } catch (_) {}
    _entries.clear();
    _loaded = true;
    try {
      final p = await SharedPreferences.getInstance();
      await p.remove(_key);
    } catch (_) {}
  }

  /// The lines as one text, for the clipboard.
  static String asText() => _entries.join('\n');

  @visibleForTesting
  static void clearForTest() {
    _entries.clear();
    _loaded = false;
    _loading = null;
  }
}
