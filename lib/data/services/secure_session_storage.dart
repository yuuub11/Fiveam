import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/utils/error_log.dart';
import 'settings_service.dart';

class SecureSessionStorage extends LocalStorage {
  SecureSessionStorage(this.key, {FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(
                resetOnError: false,
                migrateWithBackup: true,
              ),
            );

  final String key;
  final FlutterSecureStorage _storage;
  late SharedPreferences _prefs;
  bool _secure = true;
  String? _session;
  String? _memFallback;

  @visibleForTesting
  static bool? isAndroidForTest;

  static bool get _isAndroid =>
      isAndroidForTest ?? (!kIsWeb && Platform.isAndroid);

  String get _tsKey => '${key}_ts';
  String get _prefsTsKey => '${key}_prefs_ts';

  int _nextTimestamp() => DateTime.now().microsecondsSinceEpoch;

  static String keyFor(String url) =>
      'sb-${Uri.parse(url).host.split('.').first}-auth-token';

  @visibleForTesting
  bool get usesKeyStore => _secure;

  @override
  Future<void> initialize() async {
    _prefs = await SharedPreferences.getInstance();
    try {
      _session = await _storage.read(key: key);
      final old = _prefs.getString(key);
      if (old != null) {
        final secureTs =
            int.tryParse(await _storage.read(key: _tsKey) ?? '') ?? 0;
        final prefsTs = _prefs.getInt(_prefsTsKey) ?? 0;
        if (_session == null || prefsTs > secureTs) {
          final ts = prefsTs > 0 ? prefsTs : _nextTimestamp();
          await _storage.write(key: key, value: old);
          await _storage.write(key: _tsKey, value: ts.toString());
          _session = old;
        }
        await _prefs.remove(key);
        await _prefs.remove(_prefsTsKey);
      }
    } catch (e) {
      ErrorLog.note('SESSION STORE', e);
      _secure = false;
    }
  }

  @override
  Future<bool> hasAccessToken() async => (await accessToken()) != null;

  @override
  Future<String?> accessToken() async {
    if (_secure) return _session;
    if (_isAndroid) return _memFallback;
    return _prefs.getString(key);
  }

  @override
  Future<void> persistSession(String persistSessionString) async {
    final ts = _nextTimestamp();
    if (_secure) {
      try {
        await _storage.write(key: key, value: persistSessionString);
        await _storage.write(key: _tsKey, value: ts.toString());
        _session = persistSessionString;
        return;
      } catch (e) {
        ErrorLog.note('SESSION STORE', e);
        _secure = false;
        try {
          await _storage.delete(key: key);
          await _storage.delete(key: _tsKey);
        } catch (e, st) {
          ErrorLog.note('SESSION STORE', e, st);
        }
      }
    }
    if (_isAndroid) {
      _memFallback = persistSessionString;
      SettingsService.secretsNotKept.value = true;
      return;
    }
    await _prefs.setString(key, persistSessionString);
    await _prefs.setInt(_prefsTsKey, ts);
  }

  @override
  Future<void> removePersistedSession() async {
    _session = null;
    _memFallback = null;
    await _prefs.remove(key);
    await _prefs.remove(_prefsTsKey);
    try {
      await _storage.delete(key: key);
      await _storage.delete(key: _tsKey);
    } catch (e) {
      ErrorLog.note('SESSION STORE', e);
    }
  }
}
