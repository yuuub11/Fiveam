import 'dart:convert';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/utils/error_log.dart';
import '../db/record_store.dart';
import 'backup_service.dart';
import 'cloud_auth_service.dart';
import 'settings_service.dart';

typedef BackupExport = ({String json, int damaged});

@visibleForTesting
String? Function()? backupOwnerIdOverrideForTest;

String? currentBackupOwnerHash() {
  final userId = backupOwnerIdOverrideForTest != null
      ? backupOwnerIdOverrideForTest!()
      : CloudAuthService().user?.id;
  if (userId == null || userId.isEmpty) return null;
  return sha256.convert(utf8.encode(userId)).toString();
}

Future<String> exportBackupJson() async => (await exportBackup()).json;

Future<BackupExport> exportBackup() async {
  var damaged = 0;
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
          damaged++;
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
          if (v is! List) damaged++;
          collections[name] = v is List ? v : const [];
        } catch (e, st) {
          damaged++;
          ErrorLog.record(e, st);
          collections[name] = const [];
        }
      }
    }
  }
  final ownerHash = currentBackupOwnerHash();
  final backupMap = {
    'app': 'DailyTracker_StudyOS',
    'version': '3.1',
    'exported_at': DateTime.now().toUtc().toIso8601String(),
    'owner_hash': ?ownerHash,
    'settings': {
      'day_start_hour': curSettings.dayStartHour,
      'day_start_minute': curSettings.dayStartMinute,
      'group_code': curSettings.groupCode,
      'group_id': curSettings.groupId,
      'group_explicitly_selected': curSettings.groupExplicitlySelected,
      'samsung_calendar_sync': curSettings.googleCalendarSync,
      'google_calendar_sync': curSettings.googleCalendarSync,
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

  return (json: jsonEncode(backupMap), damaged: damaged);
}
