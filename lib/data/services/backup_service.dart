import '../../core/utils/error_log.dart';
import '../../core/utils/server_clock.dart';
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

import 'deep_work_service.dart';
import 'secret_store.dart';
import 'settings_service.dart';
import 'ai_consent.dart';
import 'corrupt_copy.dart';

class BackupService {
  BackupService._();

  static const settingsKey = SettingsService.settingsKey;

  static const secretSettingsFields = SecretStore.fields;
  static const localOnlySettingsFields = [
    ...SecretStore.fields,
    'obsidian_vault_path',
    'google_calendar_connected',
    'google_calendar_email',
    'google_calendar_id',
    'selected_calendar_id',
    'selected_calendar_name',
    'calendar_sync_target',
  ];

  static bool isBackedUpKey(String key) {
    final k = key.toLowerCase();
    if (k.startsWith('sync_') ||
        k.startsWith('cloud_kv_ts_') ||
        k.startsWith('cloud_kv_dirty_') ||
        k.startsWith('record_store_') ||
        k == DeepWorkService.deviceIdKey ||
        k.startsWith(ErrorLog.storageKey) ||
        k.startsWith(AiConsent.prefix) ||
        k == ServerClock.prefsKey ||
        k == corruptSeenKey) {
      return false;
    }
    if (k.startsWith('alarm_') ||
        k.startsWith('kpi_deadline_shown_') ||
        k.startsWith('form_draft_') ||
        k.startsWith('deep_work_active_')) {
      return false;
    }
    if (k.startsWith('dayforge_pristine_clean_') ||
        k.startsWith('clean_slate_')) {
      return false;
    }
    if (k.startsWith('sb-') ||
        k.contains('supabase') ||
        k.contains('auth-token')) {
      return false;
    }
    if (k.startsWith('cloud_kv_base_') ||
        k.startsWith('cloud_settings_sync_') ||
        k.startsWith('exact_alarm_permission_asked_') ||
        k.startsWith('google_calendar_token_good_') ||
        k.startsWith('exam_calendar_event_ids_') ||
        k.startsWith('habit_calendar_event_ids_') ||
        k.startsWith('task_calendar_event_ids_') ||
        k == 'remembered_google_accounts_list' ||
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

  static Map<String, dynamic> dump(SharedPreferences prefs) {
    final out = <String, dynamic>{};
    final keys = prefs.getKeys().where(isBackedUpKey).toList()..sort();
    for (final key in keys) {
      final v = prefs.get(key);
      if (v is String) {
        out[key] = {'t': 's', 'v': key == settingsKey ? _scrubForDump(v) : v};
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

  static String _scrubForDump(String settingsJson) {
    try {
      return _scrub(settingsJson);
    } catch (e, st) {
      ErrorLog.record(e, st);
      return '{}';
    }
  }

  static String _scrub(String settingsJson) {
    final decoded = jsonDecode(settingsJson);
    if (decoded is! Map) {
      throw const FormatException('settings value must be a JSON object');
    }
    final m = Map<String, dynamic>.from(decoded);
    for (final f in localOnlySettingsFields) {
      m.remove(f);
    }
    return jsonEncode(m);
  }

  static Future<int> restore(
    SharedPreferences prefs,
    Map<String, dynamic> data,
  ) async {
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
      if (e.key == settingsKey && v is String) {
        _scrub(v);
      }
      valid++;
    }
    if (valid == 0) return 0;

    final before = <String, Object>{
      for (final k in prefs.getKeys().where(isBackedUpKey))
        if (prefs.get(k) != null) k: prefs.get(k)!,
    };
    try {
      return await _restore(prefs, data);
    } catch (e) {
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
          var s = e.key == settingsKey ? _scrub(v) : v;
          if (e.key == settingsKey && keepTokens.isNotEmpty) {
            try {
              final m = jsonDecode(s) as Map<String, dynamic>;
              m.addAll(keepTokens);
              s = jsonEncode(m);
            } catch (e, st) {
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
