import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/utils/error_log.dart';

/// The cloud session in the system key store: the settings file goes into the
/// Android backup, the key store does not. An old session is moved once; where
/// the store fails, the old place is used.
class SecureSessionStorage extends LocalStorage {
  SecureSessionStorage(this.key, {FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(
                resetOnError: false,
                migrateWithBackup: true,
              ),
            );

  /// The key Supabase uses itself: `sb-<project>-auth-token`.
  final String key;
  final FlutterSecureStorage _storage;
  late SharedPreferences _prefs;
  bool _secure = true;
  String? _session;

  String get _tsKey => '${key}_ts';
  String get _prefsTsKey => '${key}_prefs_ts';

  int _nextTimestamp() => DateTime.now().microsecondsSinceEpoch;

  /// The key Supabase gives the session of the project at [url].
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
  Future<String?> accessToken() async =>
      _secure ? _session : _prefs.getString(key);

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
        // The key store stopped working: keep the user signed in.
        ErrorLog.note('SESSION STORE', e);
        _secure = false;
        // Best-effort delete stale secure entry so recovery won't resurrect it.
        try {
          await _storage.delete(key: key);
          await _storage.delete(key: _tsKey);
        } catch (_) {}
      }
    }
    await _prefs.setString(key, persistSessionString);
    await _prefs.setInt(_prefsTsKey, ts);
  }

  @override
  Future<void> removePersistedSession() async {
    _session = null;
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
