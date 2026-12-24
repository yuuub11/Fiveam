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

/// Whole-app data operations: backup export, backup restore and the full
/// reset. They touch every store, so they live here and not in
/// SettingsService (which then needs no other store).
class AppDataService {
  AppDataService._();
  static final AppDataService _instance = AppDataService._();
  factory AppDataService() => _instance;

  SettingsService get _s => SettingsService();

  /// Exports a complete JSON backup covering settings, habits, completion logs, tasks, and schedule slots.
  Future<String> exportFullBackupJson() => exportBackupJson();

  /// The largest backup text accepted (characters).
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

  Future<bool> _restore(
    String jsonStr, {
    required bool rollback,
    bool restampAndPush = true,
  }) async {
    String? before;
    var writing = false;
    try {
      // A real backup is a few MB at most; a huge file would freeze the
      // app while it is read and fill the store.
      if (jsonStr.length > maxBackupChars) return false;
      final decoded = jsonDecode(jsonStr.trim());
      if (decoded is! Map<String, dynamic>) return false;

      // Read every section first: a broken file changes nothing (no half
      // restore after the old data is already removed).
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

      // The current data, to put back if a step below fails.
      if (rollback) {
        try {
          before = await exportFullBackupJson();
        } catch (e) {
          ErrorLog.note('RESTORE BACKUP: could not snapshot current data', e);
        }
      }
      writing = true;

      // Format 3.0: every key at once; record lists go straight into
      // RecordStore.
      final full = decoded['prefs'] is Map;
      if (full) {
        final prefs = await SharedPreferences.getInstance();
        final filePrefs = Map<String, dynamic>.from(decoded['prefs'] as Map);
        final collectionPrefs = <String, String>{};
        final otherPrefs = <String, dynamic>{};
        for (final entry in filePrefs.entries) {
          if (RecordStore.collections.contains(entry.key)) {
            final v = entry.value;
            if (v is Map && v['t'] == 's' && v['v'] is String) {
              collectionPrefs[entry.key] = v['v'] as String;
            } else if (v is String) {
              collectionPrefs[entry.key] = v;
            }
          } else {
            otherPrefs[entry.key] = entry.value;
          }
        }
        if (decoded['collections'] is Map) {
          for (final entry in (decoded['collections'] as Map).entries) {
            final k = entry.key.toString();
            if (RecordStore.collections.contains(k) && entry.value is List) {
              collectionPrefs[k] = jsonEncode(entry.value);
            }
          }
        }
        final written = await BackupService.restore(prefs, otherPrefs);
        if (written == 0 && (collectionPrefs.isEmpty || otherPrefs.isNotEmpty)) {
          return false;
        }
        await RecordStore.restoreCollections(collectionPrefs);
        _s.forgetCache();
        // Also updates the flat keys the background notifications read.
        await _s.reloadFromStorage();
        await UiPrefsService().init();
        await SubjectTasksService().init();
        if (restampAndPush) {
          // The restored KPI tasks win over older cloud copies.
          await SubjectTasksService().restampAndPushAll();
        }
        // The memory copies of the stores are old now: read them again,
        // or their next save would write the old data back.
        await TasksStorageService().reloadFromStorage();
        await HabitsStorageService().reloadFromStorage();
        await ItemCategories.load();
        await ItemCategories.loadIcons();
        ItemCategories.changed.value++;
        CloudKvService.deepWorkChanged.value++;
        // Class links and custom classes, calendar marks: read again.
        KpiScheduleService().changedElsewhere();
        ExternalCalendarService().reset();
        // The restored settings and focus history go to the cloud (if cloud
        // settings sync is on); else the older cloud copy would win.
        if (restampAndPush) {
          unawaited(CloudKvService().pushSettings());
          unawaited(CloudKvService().pushDeepWork());
        }
      }

      // 1. Restore Settings (2.0 files; 3.0 restored them above)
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
        // Tokens and keys are never in a backup file: keep this device's.
        final own = await _s.getSettings();
        final restoredSettings = UserSettings(
          // The same limits as a normal settings read.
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
          // A folder path from another device (or a crafted file) is not
          // taken: this device keeps its own vault.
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
        // Class links live in the KPI service (2.0 files kept them here).
        final links = map['zoom_links'];
        if (links is Map) {
          await KpiScheduleService().saveZoomLinkBatch({
            for (final e in links.entries) e.key.toString(): e.value.toString()
          });
        }
      }

      // Habits, days, tasks and plan items are saved again for a new change
      // time, or newer cloud copies would replace them. Days first: streaks
      // are counted from them.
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

      // Formats 3.0 / 3.1 loaded the lists above. A manual restore stamps and
      // pushes them, so newer cloud copies do not replace them.
      if (restampAndPush && habits == null && tasks == null && slots == null) {
        if (habitsService.allHabits.isNotEmpty) {
          await habitsService.saveAllHabits(
            habitsService.allHabits.toList(),
            pushToCloud: true,
          );
        }
        // Restored days are merged into the cloud before the next pull can
        // take them away.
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

      // Reminders follow the restored items and notification settings.
      if (AlarmService.isReady) {
        // Reminders of items that are not in the backup go first.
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

  /// Completely wipes all custom settings, tasks, habits, and schedules
  /// leaving the application in a pristine, brand-new state.
  /// Returns false when a step failed (the caller must not say "done").
  /// [keepCalendarEvents]: the person signs out here and goes on elsewhere.
  Future<bool> resetAllDataToPristine({bool keepCalendarEvents = false}) async {
    var secretsCleared = true;
    try {
      // Google Calendar: today's and later plan items go; past ones stay.
      // Before the clear: it needs the event ids and the Google sign-in.
      if (!keepCalendarEvents) {
        await TasksStorageService().deleteUpcomingCalendarEvents();
      }
      // Cloud settings sync stops first: the cleared defaults must not be
      // sent over the settings of the user's other devices.
      await CloudKvService().stop();
      // The cloud session lives in memory too: without a sign-out the
      // signed-in user stays until the next start.
      await CloudAuthService().signOut(localOnly: true);
      // The Google token known to work is cached in memory.
      GoogleTokenManager().forgetGood();
      // Planned alarms: their ids live in prefs, so before the clear.
      if (AlarmService.isReady) await AlarmService().cancelAllScheduledAlarms();
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();
      // The record lists (SQLite on Android and Windows) go too.
      await RecordStore.clearAll();
      // Tokens and keys live in the system key store, not in prefs.
      secretsCleared = await SecretStore.clear();
      // The weekly backups and temp voice recordings hold the same data.
      final copiesDeleted = await LocalCopies.deleteAll();
      await VoiceRecordings.cleanOld(age: Duration.zero);
      _s.forgetCache();
      // The memory copy too: the next error would save the old lines again.
      await ErrorLog.clear();
      SyncService().forgetSyncState();
      // The same flag main() checks: without it the next start wipes
      // everything again, with what the user made after this reset.
      await prefs.setBool(SettingsService.cleanSlateKey, true);

      // Same defaults as a new install: app language from the system,
      // notifications and AI notes in the app language.
      final fresh = SettingsService.freshSettings();
      await _s.saveSettings(fresh);
      // Personalization lives in memory too: reload it from the cleared store.
      await UiPrefsService().init();

      await HabitsStorageService().clearAllHabitsData();
      await TasksStorageService().clearAll();
      await SubjectTasksService().clearAllTasks();
      await KpiScheduleService().clearAllCustomData();
      // Memory copies that prefs.clear() does not touch.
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
