import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../db/record_store.dart';
import 'backup_service.dart';
import 'settings_service.dart';

/// Exports a complete JSON backup covering settings, habits, completion logs, tasks, and schedule slots.
Future<String> exportBackupJson() async {
  final curSettings = await SettingsService().getSettings();
  final prefs = await SharedPreferences.getInstance();
  final backupMap = {
    'app': 'DailyTracker_StudyOS',
    // 3.1 compact format: "collections" holds RecordStore collections as native
    // JSON arrays (no double-escaped strings); "prefs" holds SharedPreferences.
    'version': '3.1',
    'exported_at': DateTime.now().toIso8601String(),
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
      'obsidian_vault_path': curSettings.obsidianVaultPath,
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
    'collections': {
      for (final e in (await RecordStore.exportAll()).entries)
        e.key: jsonDecode(e.value),
    },
  };

  return jsonEncode(backupMap);
}
