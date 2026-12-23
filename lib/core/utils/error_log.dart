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
  static const String _backgroundKey = '${storageKey}_background';
  static String _key = storageKey;
  static const int maxEntries = 20;

  static final List<String> _entries = [];
  static bool _loaded = false;

  /// Lines like "2026-12-05 14:03 StateError at lib/main.dart:812".
  static List<String> get entries => List.unmodifiable(_entries);

  /// The read of the stored lines; saves wait for it (see [_save]).
  static Future<void>? _loading;

  /// For a background isolate (alarms): it has its own memory, so its lines
  /// go to a key of their own. The app takes them in at its next start.
  static Future<void> loadInBackground() {
    _key = _backgroundKey;
    return load();
  }

  static Future<void> load() {
    if (_loaded) return _loading ?? Future.value();
    _loaded = true;
    return _loading = _read();
  }

  static Future<void> _read() async {
    try {
      final p = await SharedPreferences.getInstance();
      final stored = [
        ?p.getString(_key),
        if (_key != _backgroundKey) ?p.getString(_backgroundKey),
      ];
      final fromBackground = _key != _backgroundKey &&
          p.containsKey(_backgroundKey);
      for (final raw in stored.reversed) {
        final list = jsonDecode(raw);
        if (list is! List) continue;
        // An error recorded while this read ran stays on top; the stored
        // lines go after it (the same error only once).
        final seen = {for (final e in _entries) _what(e)};
        for (final e in list.whereType<String>()) {
          if (_entries.length >= maxEntries) break;
          if (seen.add(_what(e))) _entries.add(e);
        }
      }
      if (fromBackground) {
        await p.setString(_key, jsonEncode(_entries));
        await p.remove(_backgroundKey);
      }
    } catch (_) {}
  }

  static final _times = RegExp(r' x(\d+)$');

  /// A line without its time (the first 17 characters) and its count.
  static String _what(String line) =>
      (line.length > 17 ? line.substring(17) : line).replaceFirst(_times, '');

  /// A caught error that the app goes on after. [tag] says where: a fixed
  /// text, never the user's data.
  static void note(String tag, Object error, [StackTrace? stack]) {
    if (kDebugMode) debugPrint('[$tag] $error');
    record(error, stack, tag: _isNetwork(error) ? 'NETWORK' : tag);
  }

  /// No connection fails every request: one shared line, not one per place.
  static bool _isNetwork(Object e) => const {
        'SocketException',
        '_ClientSocketException',
        'ClientException',
        'TimeoutException',
        'HandshakeException',
        'AuthRetryableFetchException',
      }.contains(e.runtimeType.toString());

  /// Up to [n] lines for a letter: uncaught errors (no tag) first.
  static List<String> forLetter(int n) {
    bool caught(String e) => e.length > 17 && e[17] == '[';
    return [
      ..._entries.where((e) => !caught(e)),
      ..._entries.where(caught),
    ].take(n).toList();
  }

  /// Records [error]. Never throws: it runs inside the error handlers.
  static void record(Object error, StackTrace? stack, {String? tag}) {
    try {
      final line = describe(error, stack, DateTime.now(), tag: tag);
      // The same error over and over (a broken build in a list) is kept
      // once at the top, with a count.
      final what = _what(line);
      var times = 1;
      _entries.removeWhere((e) {
        if (e.length <= 17 || _what(e) != what) return false;
        times += int.tryParse(_times.firstMatch(e)?.group(1) ?? '') ?? 1;
        return true;
      });
      _entries.insert(0, times > 1 ? '$line x$times' : line);
      if (_entries.length > maxEntries) {
        _entries.removeRange(maxEntries, _entries.length);
      }
      _save();
    } catch (_) {}
  }

  /// After the stored lines are read: a save before that would replace
  /// them with the new line only.
  static void _save() {
    load()
        .then((_) => SharedPreferences.getInstance())
        .then((p) => p.setString(_key, jsonEncode(_entries)))
        .catchError((Object _) => false);
  }

  /// One line: time, error type and where it happened in app code.
  @visibleForTesting
  static String describe(Object error, StackTrace? stack, DateTime at,
      {String? tag}) {
    final when = '${at.year}-${pad2(at.month)}-${pad2(at.day)} '
        '${pad2(at.hour)}:${pad2(at.minute)}';
    final code = codeOf(error);
    final what = '${tag == null ? '' : '[$tag] '}${error.runtimeType}'
        '${code == null ? '' : ' ($code)'}';
    // A tag already says where.
    if (stack == null && tag != null) return '$when $what';
    return '$when $what at ${_appFrame(stack)}';
  }

  static final _safeCode = RegExp(r'^[A-Za-z0-9_.-]{1,32}$');

  /// The code of a server, database or system error (401, 23505, 13): the
  /// packages name it differently. Never the message.
  @visibleForTesting
  static String? codeOf(Object error) {
    final e = error as dynamic;
    for (final read in <Object? Function()>[
      () => e.statusCode,
      () => e.code,
      () => e.extendedResultCode,
      () => e.osError?.errorCode,
    ]) {
      try {
        final code = read()?.toString() ?? '';
        if (_safeCode.hasMatch(code)) return code;
      } catch (_) {}
    }
    return null;
  }

  /// The first stack line in the app's own code ("lib/...:line"), or
  /// "?" when there is none (an obfuscated release build has no names).
  static String _appFrame(StackTrace? stack) {
    if (stack == null) return '?';
    final m = RegExp(r'package:daily_tracker_app/([^\s:)]+):(\d+)')
        .firstMatch(stack.toString());
    if (m != null) return 'lib/${m.group(1)}:${m.group(2)}';
    // Only package code in the stack: its first line.
    final p = RegExp(r'package:([\w/.-]+\.dart):(\d+)')
        .firstMatch(stack.toString());
    return p == null ? '?' : '${p.group(1)}:${p.group(2)}';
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
      await p.remove(_backgroundKey);
    } catch (_) {}
  }

  /// The lines as one text, for the clipboard.
  static String asText() => _entries.join('\n');

  @visibleForTesting
  static void clearForTest() {
    _entries.clear();
    _key = storageKey;
    _loaded = false;
    _loading = null;
  }
}
