import '../../core/utils/error_log.dart';
import '../../core/utils/server_clock.dart';
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

import 'deep_work_service.dart';
import 'secret_store.dart';
import 'settings_service.dart';
import 'ai_consent.dart';
import 'corrupt_copy.dart';

/// Full backup of the app's local storage (format 3.0). Left out: sign-in
/// state and tokens, sync bookkeeping, downloaded caches.
class BackupService {
  BackupService._();

  static const settingsKey = SettingsService.settingsKey;

  /// Settings fields that never go into a backup file (it is plain text)
  /// and that a restore keeps from this device: sign-in tokens and the
  /// user's own API keys.
  static const secretSettingsFields = SecretStore.fields;
  static const localOnlySettingsFields = [
    ...SecretStore.fields,
    'obsidian_vault_path',
  ];

  static bool isBackedUpKey(String key) {
    final k = key.toLowerCase();
    if (k.startsWith('sync_') ||
        k.startsWith('cloud_kv_ts_') ||
        k.startsWith('cloud_kv_dirty_') ||
        k.startsWith('record_store_') ||
        k == DeepWorkService.deviceIdKey ||
        // Errors of this device: of no use on another one.
        k.startsWith(ErrorLog.storageKey) ||
        // A yes to an AI service is given on each device.
        k.startsWith(AiConsent.prefix) ||
        // How far the clock of this device is off.
        k == ServerClock.prefsKey ||
        k == corruptSeenKey) {
      return false;
    }
    // State of this device right now: planned alarms, "already shown"
    // marks and a running Deep Work session. Restored elsewhere they would
    // start a lock screen or ring for alarms that are not planned there.
    if (k.startsWith('alarm_') ||
        k.startsWith('kpi_deadline_shown_') ||
        k.startsWith('form_draft_') ||
        k.startsWith('deep_work_active_')) {
      return false;
    }
    // One-time wipe flags belong to this install. A file without them
    // would make the next start wipe the restored data.
    if (k.startsWith('dayforge_pristine_clean_') ||
        k.startsWith('clean_slate_')) {
      return false;
    }
    if (k.startsWith('sb-') ||
        k.contains('supabase') ||
        k.contains('auth-token')) {
      return false;
    }
    // Facts about this device and its accounts, not user data.
    if (k.startsWith('cloud_kv_base_') ||
        k.startsWith('cloud_settings_sync_') ||
        k.startsWith('exact_alarm_permission_asked_') ||
        k.startsWith('google_calendar_token_good_') ||
        k.startsWith('exam_calendar_event_ids_') ||
        k.startsWith('habit_calendar_event_ids_') ||
        k.startsWith('task_calendar_event_ids_') ||
        k == 'remembered_google_accounts_list' ||
        // Sync state of this device (older versions kept it in prefs).
        k == 'sync_hashes_v1' ||
        k == 'sync_pull_cursor_v1' ||
        k == 'sync_tombstones_v1' ||
        RegExp(r'_backup(_\d+)?$').hasMatch(k)) {
      return false;
    }
    if (k.startsWith('kpi_schedule_cache') ||
        k.startsWith('kpi_exams_cache') ||
        k.startsWith('kpi_groups_directory_cache') ||
        k.startsWith('kpi_current_week_number_cached') ||
        k.startsWith('calendar_events_cache') ||
        k.endsWith('_fetched_at')) {
      return false;
    }
    return true;
  }

  /// `{key: {"t": type, "v": value}}`; type is s, i, d, b or l (string list).
  static Map<String, dynamic> dump(SharedPreferences prefs) {
    final out = <String, dynamic>{};
    final keys = prefs.getKeys().where(isBackedUpKey).toList()..sort();
    for (final key in keys) {
      final v = prefs.get(key);
      if (v is String) {
        out[key] = {'t': 's', 'v': key == settingsKey ? _scrub(v) : v};
      } else if (v is bool) {
        out[key] = {'t': 'b', 'v': v};
      } else if (v is int) {
        out[key] = {'t': 'i', 'v': v};
      } else if (v is double) {
        out[key] = {'t': 'd', 'v': v};
      } else if (v is List) {
        out[key] = {'t': 'l', 'v': v.map((e) => '$e').toList()};
      }
    }
    return out;
  }

  static String _scrub(String settingsJson) {
    try {
      final m = jsonDecode(settingsJson);
      if (m is Map) {
        for (final f in localOnlySettingsFields) {
          m.remove(f);
        }
        return jsonEncode(m);
      }
    } catch (e, st) {
      // Not silent: kept in the error log (type and place only). Fail closed
      // so corrupt settings JSON can never leak secrets into an export.
      ErrorLog.record(e, st);
      return '{}';
    }
    return '{}';
  }

  /// Replaces the backed-up keys with [data] (from [dump]). Sign-in, sync
  /// and cache keys stay as they are. Settings keep this device's Google
  /// tokens. Returns the number of keys written.
  static Future<int> restore(
    SharedPreferences prefs,
    Map<String, dynamic> data,
  ) async {
    // Checked before any key is removed: a damaged entry would be skipped
    // after its old value is gone.
    var valid = 0;
    for (final e in data.entries) {
      if (!isBackedUpKey(e.key)) continue;
      final item = e.value;
      final v = item is Map ? item['v'] : null;
      final ok = item is Map &&
          switch (item['t']) {
            's' => v is String,
            'b' => v is bool,
            'i' => v is int,
            'd' => v is num,
            'l' => v is List,
            _ => false,
          };
      if (!ok) return 0;
      valid++;
    }
    if (valid == 0) return 0;

    // Copy of what is there now: a failure while writing puts it back.
    final before = <String, Object>{
      for (final k in prefs.getKeys().where(isBackedUpKey))
        if (prefs.get(k) != null) k: prefs.get(k)!,
    };
    try {
      return await _restore(prefs, data);
    } catch (e) {
      // Each step of the way back on its own: one failed key must not stop
      // the rest, or hide the error that started it (rethrown below).
      Future<void> step(Future<Object?> Function() f) async {
        try {
          await f();
        } catch (err, st) {
          ErrorLog.record(err, st);
        }
      }

      for (final k in prefs.getKeys().where(isBackedUpKey).toList()) {
        await step(() => prefs.remove(k));
      }
      for (final e in before.entries) {
        final v = e.value;
        await step(() async {
          if (v is String) {
            await prefs.setString(e.key, v);
          } else if (v is bool) {
            await prefs.setBool(e.key, v);
          } else if (v is int) {
            await prefs.setInt(e.key, v);
          } else if (v is double) {
            await prefs.setDouble(e.key, v);
          } else if (v is List) {
            await prefs.setStringList(e.key, v.map((x) => '$x').toList());
          }
          return null;
        });
      }
      rethrow;
    }
  }

  static Future<int> _restore(
    SharedPreferences prefs,
    Map<String, dynamic> data,
  ) async {
    final keepTokens = <String, dynamic>{};
    final current = prefs.getString(settingsKey);
    if (current != null) {
      try {
        final m = jsonDecode(current);
        if (m is Map) {
          for (final f in localOnlySettingsFields) {
            if (m[f] != null) keepTokens[f] = m[f];
          }
        }
      } catch (e, st) {
        // Not silent: kept in the error log (type and place only).
        ErrorLog.record(e, st);
      }
    }

    for (final key in prefs.getKeys().where(isBackedUpKey).toList()) {
      await prefs.remove(key);
    }
    var written = 0;
    for (final e in data.entries) {
      if (!isBackedUpKey(e.key)) continue;
      final item = e.value;
      if (item is! Map) continue;
      final v = item['v'];
      switch (item['t']) {
        case 's':
          if (v is! String) continue;
          // Tokens and keys never come from a file (an old or edited one
          // may hold some): this device keeps its own.
          var s = e.key == settingsKey ? _scrub(v) : v;
          if (e.key == settingsKey && keepTokens.isNotEmpty) {
            try {
              final m = jsonDecode(s) as Map<String, dynamic>;
              m.addAll(keepTokens);
              s = jsonEncode(m);
            } catch (e, st) {
              // Not silent: kept in the error log (type and place only).
              // Unreadable settings in the file: this device keeps its own
              // (with its sign-in), not text without the tokens.
              ErrorLog.record(e, st);
              if (current == null) continue;
              s = current;
            }
          }
          await prefs.setString(e.key, s);
        case 'b':
          if (v is! bool) continue;
          await prefs.setBool(e.key, v);
        case 'i':
          if (v is! int) continue;
          await prefs.setInt(e.key, v);
        case 'd':
          if (v is! num) continue;
          await prefs.setDouble(e.key, v.toDouble());
        case 'l':
          if (v is! List) continue;
          await prefs.setStringList(e.key, v.map((x) => '$x').toList());
        default:
          continue;
      }
      written++;
    }
    return written;
  }
}
