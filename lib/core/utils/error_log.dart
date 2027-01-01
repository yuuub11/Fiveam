import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' show ClientException;
import 'package:shared_preferences/shared_preferences.dart';
import 'time_format.dart';

class ErrorLog {
  ErrorLog._();

  static const String storageKey = 'error_log_v1';
  static const String backgroundKey = '${storageKey}_background';
  static String _key = storageKey;
  static const int maxEntries = 20;

  static final List<String> _entries = [];
  static bool _loaded = false;

  static List<String> get entries => List.unmodifiable(_entries);

  static Future<void>? _loading;
  static Future<void> _saving = Future<void>.value();
  static int _gen = 0;

  static Future<void> loadInBackground() {
    _key = backgroundKey;
    return load();
  }

  static Future<void> load() {
    if (_loaded) return _loading ?? Future.value();
    _loaded = true;
    return _loading = _read();
  }

  static Future<void> flush() async {
    await _loading;
    await _saving;
  }

  static Future<void> refreshFromBackground() async {
    if (_key == backgroundKey) return;
    await load();
    try {
      final p = await SharedPreferences.getInstance();
      await p.reload();
      final bgRaw = p.getString(backgroundKey);
      if (bgRaw == null || bgRaw.isEmpty) return;
      final list = _decodeList(bgRaw);
      final seen = {for (final e in _entries) _what(e)};
      var merged = false;
      for (final e in list.whereType<String>().toList().reversed) {
        if (seen.add(_what(e))) {
          _entries.insert(0, e);
          merged = true;
        }
      }
      if (_entries.length > maxEntries) {
        _entries.removeRange(maxEntries, _entries.length);
      }
      if (merged) {
        await p.setString(_key, jsonEncode(_entries));
      }
      await p.remove(backgroundKey);
    } catch (e) {
      _printOnly(e);
    }
  }

  static Future<void> _read() async {
    try {
      final p = await SharedPreferences.getInstance();
      final stored = [
        ?p.getString(_key),
        if (_key != backgroundKey) ?p.getString(backgroundKey),
      ];
      final fromBackground = _key != backgroundKey &&
          p.containsKey(backgroundKey);
      for (final raw in stored.reversed) {
        final list = _decodeList(raw);
        final seen = {for (final e in _entries) _what(e)};
        for (final e in list.whereType<String>()) {
          if (_entries.length >= maxEntries) break;
          if (seen.add(_what(e))) _entries.add(e);
        }
      }
      if (fromBackground) {
        await p.setString(_key, jsonEncode(_entries));
        await p.remove(backgroundKey);
      }
    } catch (e) {
      _printOnly(e);
    }
  }

  static List _decodeList(String raw) {
    try {
      final list = jsonDecode(raw);
      return list is List ? list : const [];
    } on FormatException catch (e) {
      _printOnly(e);
      return const [];
    }
  }

  static void _printOnly(Object error) {
    if (kDebugMode) debugPrint('[ERROR LOG] $error');
  }

  static final _times = RegExp(r' x(\d+)$');

  static String _what(String line) =>
      (line.length > 17 ? line.substring(17) : line).replaceFirst(_times, '');

  static void note(String tag, Object error, [StackTrace? stack]) {
    if (kDebugMode) debugPrint('[$tag] $error');
    record(error, stack, tag: _isNetwork(error) ? 'NETWORK' : tag);
  }

  static bool _isNetwork(Object e) {
    if (e is SocketException ||
        e is TimeoutException ||
        e is HandshakeException ||
        e is HttpException ||
        e is ClientException) {
      return true;
    }
    return const {
      'SocketException',
      '_ClientSocketException',
      'ClientException',
      'TimeoutException',
      'HandshakeException',
      'HttpException',
      'AuthRetryableFetchException',
    }.contains(e.runtimeType.toString());
  }

  static List<String> forLetter(int n) {
    bool caught(String e) => e.length > 17 && e[17] == '[';
    return [
      ..._entries.where((e) => !caught(e)),
      ..._entries.where(caught),
    ].take(n).toList();
  }

  static void record(Object error, StackTrace? stack, {String? tag}) {
    try {
      final line = describe(error, stack, DateTime.now(), tag: tag);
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
    } catch (e) {
      _printOnly(e);
    }
  }

  static void _save() {
    final gen = _gen;
    _saving = _saving
        .then((_) => load())
        .then((_) async {
          if (gen != _gen) return;
          final p = await SharedPreferences.getInstance();
          if (gen != _gen) return;
          await p.setString(_key, jsonEncode(_entries));
        })
        .then((_) {}, onError: (Object _) {});
  }

  @visibleForTesting
  static String describe(Object error, StackTrace? stack, DateTime at,
      {String? tag}) {
    final when = '${at.year}-${pad2(at.month)}-${pad2(at.day)} '
        '${pad2(at.hour)}:${pad2(at.minute)}';
    final code = codeOf(error);
    final what = '${tag == null ? '' : '[$tag] '}${error.runtimeType}'
        '${code == null ? '' : ' ($code)'}';
    if (stack == null && tag != null) return '$when $what';
    return '$when $what at ${_appFrame(stack)}';
  }

  static final _safeCode = RegExp(r'^[A-Za-z0-9_.-]{1,32}$');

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
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  static String _appFrame(StackTrace? stack) {
    if (stack == null) return '?';
    final m = RegExp(r'package:daily_tracker_app/([^\s:)]+):(\d+)')
        .firstMatch(stack.toString());
    if (m != null) return 'lib/${m.group(1)}:${m.group(2)}';
    final p = RegExp(r'package:([\w/.-]+\.dart):(\d+)')
        .firstMatch(stack.toString());
    return p == null ? '?' : '${p.group(1)}:${p.group(2)}';
  }

  static Future<void> clear() async {
    _gen++;
    await _loading;
    _entries.clear();
    _loaded = true;
    try {
      final p = await SharedPreferences.getInstance();
      await p.remove(_key);
      await p.remove(backgroundKey);
    } catch (e) {
      _printOnly(e);
    }
  }

  static String asText() => _entries.join('\n');

  @visibleForTesting
  static void clearForTest() {
    _gen++;
    _entries.clear();
    _key = storageKey;
    _loaded = false;
    _loading = null;
    _saving = Future<void>.value();
  }
}
