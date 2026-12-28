import 'package:flutter/services.dart' show MissingPluginException;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/utils/error_log.dart';

/// Sign-in tokens and the user's API keys in the system key store. On the web
/// the AES key lies beside the text: no protection from scripts.
/// Where the store does not work, [available] is false and the values stay in
/// the settings file.
class SecretStore {
  SecretStore._();

  /// Settings fields kept here (the same set a backup file never holds).
  static const fields = {
    'google_calendar_access_token',
    'google_calendar_refresh_token',
    'gemini_api_key',
  };

  /// Fields of removed features (Notion export): deleted once, never read.
  static const _legacyFields = {'notion_api_key'};
  static const _legacyCleanedKey = 'fiveam_secret_legacy_cleaned_v1';

  static const _prefix = 'fiveam_secret_';
  static const FlutterSecureStorage _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(
      resetOnError: false,
      migrateWithBackup: true,
    ),
  );

  /// Reads every field. Null when the key store does not work.
  static Future<Map<String, String>?> readAll() async {
    try {
      // In parallel: each read is a platform call (DPAPI / Keystore), and
      // settings are read before the first frame.
      final names = fields.toList();
      final values = await Future.wait(
          [for (final f in names) _storage.read(key: '$_prefix$f')]);
      final out = <String, String>{};
      for (var i = 0; i < names.length; i++) {
        final v = values[i];
        if (v != null && v.isNotEmpty) out[names[i]] = v;
      }
      if (_legacyFields.isNotEmpty) {
        final prefs = await SharedPreferences.getInstance();
        if (!(prefs.getBool(_legacyCleanedKey) ?? false)) {
          await Future.wait([
            for (final f in _legacyFields) _storage.delete(key: '$_prefix$f'),
          ]);
          await prefs.setBool(_legacyCleanedKey, true);
        }
      }
      return out;
    } catch (e) {
      ErrorLog.note('SECRET STORE READ', e);
      return null;
    }
  }

  /// Writes the given fields (null or empty deletes). False on failure.
  static Future<bool> write(Map<String, String?> values) async {
    try {
      await Future.wait([
        for (final e in values.entries)
          if (fields.contains(e.key))
            (e.value == null || e.value!.isEmpty)
                ? _storage.delete(key: '$_prefix${e.key}')
                : _storage.write(key: '$_prefix${e.key}', value: e.value!),
      ]);
      return true;
    } catch (e) {
      ErrorLog.note('SECRET STORE WRITE', e);
      return false;
    }
  }

  static const _deviceIdKey = '${_prefix}device_id';

  /// This install's id. Here and not in the prefs: Android copies the prefs
  /// to a new phone, and two phones must not share one id. Null when the key
  /// store does not work.
  static Future<String?> deviceId(String Function() make) async {
    try {
      final old = await _storage.read(key: _deviceIdKey);
      if (old != null && old.isNotEmpty) return old;
      final id = make();
      await _storage.write(key: _deviceIdKey, value: id);
      return await _storage.read(key: _deviceIdKey) ?? id;
    } catch (e) {
      ErrorLog.note('SECRET STORE DEVICE ID', e);
      return null;
    }
  }

  /// Full reset: removes every secret. False when the key store failed (the
  /// keys would come back). No plugin: nothing was stored there.
  static Future<bool> clear() async {
    try {
      await Future.wait([
        for (final f in {...fields, ..._legacyFields})
          _storage.delete(key: '$_prefix$f'),
        _storage.delete(key: _deviceIdKey),
      ]);
      return true;
    } on MissingPluginException {
      return true;
    } catch (e) {
      ErrorLog.note('SECRET STORE CLEAR', e);
      return false;
    }
  }
}
