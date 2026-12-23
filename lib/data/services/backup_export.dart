import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/utils/error_log.dart';
import '../db/record_store.dart';
import 'backup_service.dart';
import 'settings_service.dart';

/// Exports a complete JSON backup covering settings, habits, completion logs, tasks, and schedule slots.
Future<String> exportBackupJson() async {
  final curSettings = await SettingsService().getSettings();
  final prefs = await SharedPreferences.getInstance();
  final collections = <String, List<dynamic>>{};
  for (final name in RecordStore.collections) {
    final rows = await RecordStore.readRowStrings(name);
    if (rows != null) {
      final decoded = <dynamic>[];
      for (final raw in rows) {
        try {
          decoded.add(jsonDecode(raw));
        } catch (e, st) {
          ErrorLog.record(e, st);
        }
      }
      collections[name] = decoded;
    } else {
      final raw = await RecordStore.readJson(name);
      if (raw == null || raw.isEmpty) {
        collections[name] = const [];
      } else {
        try {
          final v = jsonDecode(raw);
          collections[name] = v is List ? v : const [];
        } catch (e, st) {
          ErrorLog.record(e, st);
          collections[name] = const [];
        }
      }
    }
  }
  final backupMap = {
    'app': 'DailyTracker_StudyOS',
    // 3.1 compact format: "collections" holds RecordStore collections as native
    // JSON arrays (no double-escaped strings); "prefs" holds SharedPreferences.
    'version': '3.1',
    'exported_at': DateTime.now().toUtc().toIso8601String(),
    'settings': {
      'day_start_hour': curSettings.dayStartHour,
      'day_start_minute': curSettings.dayStartMinute,
      'group_code': curSettings.groupCode,
      'group_id': curSettings.groupId,
      'group_explicitly_selected': curSettings.groupExplicitlySelected,
      'samsung_calendar_sync': curSettings.googleCalendarSync,
      'google_calendar_sync': curSettings.googleCalendarSync,
      'google_calendar_connected': curSettings.googleCalendarConnected,
      'google_calendar_email': curSettings.googleCalendarEmail,
      'google_calendar_id': curSettings.googleCalendarId,
      'alarm_lead_minutes': curSettings.alarmLeadMinutes,
      'alarm_vibration': curSettings.alarmVibration,
      'theme_mode_dark_amoled': curSettings.themeModeDarkAmoled,
      'color_palette_id': curSettings.colorPaletteId,
      'accent_color_id': curSettings.accentColorId,
      'daily_goal': curSettings.dailyGoal,
      'weekly_goal': curSettings.weeklyGoal,
      'monthly_goal': curSettings.monthlyGoal,
      'hidden_subjects': curSettings.hiddenSubjects,
      'language': curSettings.language,
      'voice_output_language': curSettings.voiceOutputLanguage,
    },
    'prefs': BackupService.dump(prefs),
    'collections': collections,
  };

  return jsonEncode(backupMap);
}
