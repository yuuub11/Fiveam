import 'dart:async';
import '../../core/utils/error_log.dart';
import '../db/record_store.dart';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/theme/app_theme.dart';
import '../../domain/models/planner_entities.dart';
import 'backup_export.dart';
import 'backup_service.dart';
import 'alarm_service.dart';
import 'android_widget_service.dart';
import 'local_copies.dart';
import 'cloud_auth_service.dart';
import 'cloud_kv_service.dart';
import 'deep_work_service.dart';
import 'external_calendar_service.dart';
import 'google_token_manager.dart';
import 'habits_storage_service.dart';
import 'item_categories.dart';
import 'kpi_schedule_service.dart';
import 'secret_store.dart';
import 'settings_service.dart';
import 'subject_tasks_service.dart';
import 'sync_port.dart';
import 'sync_service.dart';
import 'tasks_storage_service.dart';
import 'ui_prefs_service.dart';
import 'voice_recordings.dart';

class AppDataService {
  AppDataService._();
  static final AppDataService _instance = AppDataService._();
  factory AppDataService() => _instance;

  SettingsService get _s => SettingsService();

  Future<String> exportFullBackupJson() => exportBackupJson();

  Future<BackupExport> exportFullBackup() => exportBackup();

  static const maxBackupChars = 30 * 1024 * 1024;

  Future<bool> restoreFullBackupJson(
    String jsonStr, {
    bool restampAndPush = true,
  }) async {
    final ok =
        await _restore(jsonStr, rollback: true, restampAndPush: restampAndPush);
    if (ok) {
      unawaited(SyncPort.instance
          .resyncAfterRestore()
          .catchError((Object e) => ErrorLog.note('RESTORE RESYNC', e)));
    }
    return ok;
  }

  static Map<String, String>? _collectionsOf(Map<String, dynamic> backup) {
    final found = <String, String>{};
    final prefs = backup['prefs'];
    final lists = backup['collections'];
    for (final name in RecordStore.collections) {
      final list = lists is Map ? lists[name] : null;
      if (list is List) {
        found[name] = jsonEncode(list);
        continue;
      }
      final saved = prefs is Map ? prefs[name] : null;
      final raw = saved is Map && saved['t'] == 's' ? saved['v'] : saved;
      if (raw is! String || raw.trim().isEmpty) continue;
      try {
        if (jsonDecode(raw) is! List) return null;
      } on FormatException catch (e) {
        ErrorLog.note('RESTORE BACKUP: $name is damaged', e);
        return null;
      }
      found[name] = raw;
    }
    return found;
  }

  Future<bool> _restore(
    String jsonStr, {
    required bool rollback,
    bool restampAndPush = true,
  }) async {
    String? before;
    var writing = false;
    try {
      if (rollback && jsonStr.length > maxBackupChars) return false;
      final decoded = jsonDecode(jsonStr.trim());
      if (decoded is! Map<String, dynamic>) return false;

      List<T>? parse<T>(String key, T Function(Map<String, dynamic>) f) =>
          decoded[key] is List
              ? [
                  for (final e in decoded[key] as List)
                    f(Map<String, dynamic>.from(e as Map))
                ]
              : null;
      final habits = parse('habits', StoredHabit.fromMap);
      final logs = parse('habit_logs', HabitLogRecord.fromMap);
      final tasks = parse('tasks', TaskItem.fromMap);
      final slots = parse('schedule_slots', ScheduleSlotItem.fromMap);
      if (decoded['prefs'] != null && decoded['prefs'] is! Map) return false;
      final collectionPrefs = _collectionsOf(decoded);
      if (collectionPrefs == null) return false;

      if (rollback) {
        try {
          before = await exportFullBackupJson();
        } catch (e) {
          ErrorLog.note('RESTORE BACKUP: could not snapshot current data', e);
          return false;
        }
      }
      writing = true;

      final full = decoded['prefs'] is Map;
      if (full) {
        final prefs = await SharedPreferences.getInstance();
        final filePrefs = Map<String, dynamic>.from(decoded['prefs'] as Map);
        final otherPrefs = <String, dynamic>{};
        for (final entry in filePrefs.entries) {
          if (!RecordStore.collections.contains(entry.key)) {
            otherPrefs[entry.key] = entry.value;
          }
        }
        final written = await BackupService.restore(prefs, otherPrefs);
        if (written == 0 && (collectionPrefs.isEmpty || otherPrefs.isNotEmpty)) {
          return false;
        }
        await RecordStore.restoreCollections(collectionPrefs);
        _s.forgetCache();
        await _s.reloadFromStorage();
        await UiPrefsService().init();
        await SubjectTasksService().init();
        if (restampAndPush) {
          await SubjectTasksService().restampAndPushAll();
        }
        await TasksStorageService().reloadFromStorage();
        await HabitsStorageService().reloadFromStorage();
        await ItemCategories.load();
        await ItemCategories.loadIcons();
        ItemCategories.changed.value++;
        CloudKvService.deepWorkChanged.value++;
        KpiScheduleService().changedElsewhere();
        ExternalCalendarService().reset();
        if (restampAndPush) {
          unawaited(CloudKvService().pushSettings());
          unawaited(CloudKvService().pushDeepWork());
        }
      }

      if (!full && decoded['settings'] is Map<String, dynamic>) {
        final map = decoded['settings'] as Map<String, dynamic>;
        final paletteId =
            (map['color_palette_id'] as String?) ?? 'auto';
        final accentId = (map['accent_color_id'] as String?) ?? 'auto';
        final restoredGroupCode = (map['group_code'] as String?)?.trim() ?? '';
        final restoredGroupId = (map['group_id'] as String?)?.trim() ?? '';
        final rawHidden = map['hidden_subjects'];
        final cleanHidden = rawHidden is List
            ? rawHidden
                .map((e) => e.toString().trim())
                .where((s) => s.isNotEmpty)
                .toList()
            : <String>[];
        final own = await _s.getSettings();
        final restoredSettings = UserSettings(
          dayStartHour:
              ((map['day_start_hour'] as num?)?.toInt() ?? 5).clamp(0, 23),
          dayStartMinute:
              ((map['day_start_minute'] as num?)?.toInt() ?? 0).clamp(0, 59),
          groupCode: restoredGroupCode,
          groupId: restoredGroupId,
          groupExplicitlySelected:
              restoredGroupCode.isNotEmpty && restoredGroupId.isNotEmpty,
          googleCalendarSync: (map['google_calendar_sync'] as bool?) ??
              (map['samsung_calendar_sync'] as bool?) ??
              true,
          googleCalendarConnected:
              (map['google_calendar_connected'] as bool?) ?? false,
          googleCalendarEmail: map['google_calendar_email'] as String?,
          googleCalendarAccessToken: own.googleCalendarAccessToken,
          googleCalendarRefreshToken: own.googleCalendarRefreshToken,
          googleCalendarId: (map['google_calendar_id'] as String?) ?? 'primary',
          obsidianVaultPath: own.obsidianVaultPath,
          geminiApiKey: own.geminiApiKey,
          alarmLeadMinutes:
              ((map['alarm_lead_minutes'] as num?)?.toInt() ?? 0)
                  .clamp(0, 24 * 60),
          alarmVibration: (map['alarm_vibration'] as bool?) ?? true,
          themeModeDarkAmoled: paletteId == 'amoled_pitch',
          colorPaletteId: paletteId,
          accentColorId: accentId,
          dailyGoal: SettingsService.sanitizeDailyGoal(map['daily_goal'] as String?),
          weeklyGoal: SettingsService.sanitizeWeeklyGoal(map['weekly_goal'] as String?),
          monthlyGoal: SettingsService.sanitizeMonthlyGoal(map['monthly_goal'] as String?),
          hiddenSubjects: cleanHidden,
          language: (map['language'] as String?) ?? 'uk',
          voiceOutputLanguage:
              (map['voice_output_language'] as String?) ?? 'ui',
          notificationLanguage:
              (map['notification_language'] as String?) ?? 'ui',
        );
        await _s.saveSettings(restoredSettings);
        final links = map['zoom_links'];
        if (links is Map) {
          await KpiScheduleService().saveZoomLinkBatch({
            for (final e in links.entries) e.key.toString(): e.value.toString()
          });
        }
      }

      final habitsService = HabitsStorageService();
      if (logs != null) await habitsService.saveAllLogs(logs);
      if (habits != null) await habitsService.saveAllHabits(habits);

      final tasksService = TasksStorageService();
      if (tasks != null) {
        await tasksService.saveTasks(tasks, pushToCloud: restampAndPush);
      }
      if (slots != null) {
        await tasksService.saveScheduleSlots(slots, pushToCloud: restampAndPush);
      }

      if (restampAndPush && habits == null && tasks == null && slots == null) {
        if (habitsService.allHabits.isNotEmpty) {
          await habitsService.saveAllHabits(
            habitsService.allHabits.toList(),
            pushToCloud: true,
          );
        }
        unawaited(SyncPort.instance.pushHabitYears());
        if (tasksService.allTasks.isNotEmpty) {
          await tasksService.saveTasks(
            tasksService.allTasks.toList(),
            pushToCloud: true,
          );
        }
        if (tasksService.allSlots.isNotEmpty) {
          await tasksService.saveScheduleSlots(
            tasksService.allSlots.toList(),
            pushToCloud: true,
          );
        }
      }

      if (AlarmService.isReady) {
        await AlarmService().cancelAllScheduledAlarms();
        tasksService.resyncAlarms();
        habitsService.resyncReminders();
        unawaited(SubjectTasksService().resyncAlarms());
        unawaited(AlarmService().scheduleGoalReminders());
      }

      _s.notifyChanged();
      return true;
    } catch (e) {
      ErrorLog.note('RESTORE BACKUP', e);
      if (writing && before != null) {
        final back = await _restore(
          before,
          rollback: false,
          restampAndPush: false,
        );
        debugPrint('[RESTORE BACKUP] previous data put back: $back');
      }
      return false;
    }
  }

  Future<bool> resetAllDataToPristine({bool keepCalendarEvents = false}) async {
    var secretsCleared = true;
    try {
      if (!keepCalendarEvents) {
        await TasksStorageService().deleteUpcomingCalendarEvents();
      }
      await CloudKvService().stop();
      await CloudAuthService().signOut(localOnly: true);
      final googleAccess = _s.cachedSettings.googleCalendarRefreshToken ?? '';
      if (googleAccess.isNotEmpty) {
        unawaited(GoogleTokenManager().revoke(googleAccess));
      }
      GoogleTokenManager().forgetGood();
      if (AlarmService.isReady) await AlarmService().cancelAllScheduledAlarms();
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();
      await RecordStore.clearAll();
      secretsCleared = await SecretStore.clear();
      final copiesDeleted = await LocalCopies.deleteAll();
      await VoiceRecordings.cleanOld(age: Duration.zero);
      _s.forgetCache();
      await ErrorLog.clear();
      SyncService().forgetSyncState();
      await prefs.setBool(SettingsService.cleanSlateKey, true);

      final fresh = SettingsService.freshSettings();
      await _s.saveSettings(fresh);
      await UiPrefsService().init();

      await HabitsStorageService().clearAllHabitsData();
      await TasksStorageService().clearAll();
      await SubjectTasksService().clearAllTasks();
      await KpiScheduleService().clearAllCustomData();
      await AndroidWidgetService().clearWidgetData();
      ExternalCalendarService().reset();
      ItemCategories.icons.clear();
      ItemCategories.changed.value++;
      await DeepWorkService().abortActiveSession();
      CloudKvService.deepWorkChanged.value++;

      AppTheme.applySettings(
        palette: fresh.colorPaletteId,
        accent: fresh.accentColorId,
        amoledOverride: fresh.themeModeDarkAmoled,
      );

      _s.notifyChanged();
      return secretsCleared && copiesDeleted;
    } catch (e) {
      ErrorLog.note('RESET ALL DATA', e);
      return false;
    }
  }
}
