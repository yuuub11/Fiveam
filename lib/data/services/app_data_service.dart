import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../../core/utils/error_log.dart';
import '../../core/utils/year_bits.dart';
import '../db/record_store.dart';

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
import 'gemini_voice_service.dart';
import 'google_mobile_sign_in.dart';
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

enum BackupRestoreStatus {
  ok,
  invalidFormat,
  tooLarge,
  storageErrorRolledBack,
  storageErrorRollbackFailed,
}

class AppDataService {
  AppDataService._();
  static final AppDataService _instance = AppDataService._();
  factory AppDataService() => _instance;

  SettingsService get _s => SettingsService();

  Future<String> exportFullBackupJson() => exportBackupJson();

  Future<BackupExport> exportFullBackup() => exportBackup();

  static const maxBackupChars = 30 * 1024 * 1024;

  Future<BackupRestoreStatus> restoreFullBackupJsonDetailed(
    String raw, {
    bool restampAndPush = true,
    bool stripCalendarEventIds = false,
  }) async {
    final status = await SyncService().runPausedForRestore(
      () => CloudKvService().runSuppressed(
        () => _restore(
          raw,
          rollback: true,
          restampAndPush: restampAndPush,
          stripCalendarEventIds: stripCalendarEventIds,
        ),
      ),
    );
    if (status == BackupRestoreStatus.ok) {
      unawaited(SyncPort.instance
          .resyncAfterRestore()
          .catchError((Object e) => ErrorLog.note('RESTORE RESYNC', e)));
    }
    return status;
  }

  Future<bool> restoreFullBackupJson(
    String jsonStr, {
    bool restampAndPush = true,
  }) async =>
      await restoreFullBackupJsonDetailed(
        jsonStr,
        restampAndPush: restampAndPush,
      ) ==
      BackupRestoreStatus.ok;

  static bool _validateCollection(String name, List<dynamic> list) {
    for (final item in list) {
      if (item is! Map) return false;
      final map = Map<String, dynamic>.from(item);
      try {
        switch (name) {
          case RecordStore.tasks:
            TaskItem.fromMap(map);
          case RecordStore.slots:
            ScheduleSlotItem.fromMap(map);
          case RecordStore.habits:
            StoredHabit.fromMap(map);
          case RecordStore.habitLogs:
            HabitLogRecord.fromMap(map);
          case RecordStore.subjectTasks:
            SubjectTask.fromMap(map);
          case RecordStore.deepWorkSessions:
            DeepWorkSession.fromMap(map);
          case RecordStore.habitYears:
            final habitId = map['habit_id'] ?? map['habitId'];
            final year = map['year'];
            final bits = map['bits'];
            if (habitId is! String ||
                habitId.isEmpty ||
                year is! int ||
                bits is! String ||
                YearBits.decode(bits) == null) {
              return false;
            }
          default:
            return false;
        }
      } catch (_) {
        return false;
      }
    }
    return true;
  }

  static List<dynamic> _stripCalendarEventIds(List<dynamic> list) => [
        for (final item in list)
          if (item is Map)
            (Map<String, dynamic>.from(item)
              ..remove('calendarEventId')
              ..remove('calendar_event_id'))
          else
            item,
      ];

  static Map<String, String>? _collectionsOf(
    Map<String, dynamic> backup, {
    required bool stripCalendarEventIds,
  }) {
    final found = <String, String>{};
    final prefs = backup['prefs'];
    final lists = backup['collections'];
    if (lists != null && lists is! Map) return null;
    for (final name in RecordStore.collections) {
      if (lists is Map && lists.containsKey(name)) {
        final list = lists[name];
        if (list is! List) return null;
        if (!_validateCollection(name, list)) return null;
        final normalized =
            stripCalendarEventIds ? _stripCalendarEventIds(list) : list;
        found[name] = jsonEncode(normalized);
        continue;
      }
      final saved = prefs is Map ? prefs[name] : null;
      final raw = saved is Map && saved['t'] == 's' ? saved['v'] : saved;
      if (raw is! String || raw.trim().isEmpty) continue;
      Object? decoded;
      try {
        decoded = jsonDecode(raw);
      } on FormatException catch (e) {
        ErrorLog.note('RESTORE BACKUP: $name is damaged', e);
        return null;
      }
      if (decoded is! List) return null;
      if (!_validateCollection(name, decoded)) return null;
      final normalized =
          stripCalendarEventIds ? _stripCalendarEventIds(decoded) : decoded;
      found[name] = jsonEncode(normalized);
    }
    return found;
  }

  static int? _countValidOtherPrefs(Map<String, dynamic> otherPrefs) {
    var valid = 0;
    for (final e in otherPrefs.entries) {
      if (!BackupService.isBackedUpKey(e.key)) continue;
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
      if (!ok) return null;
      if (e.key == BackupService.settingsKey && v is String) {
        final parsed = jsonDecode(v);
        if (parsed is! Map) {
          throw const FormatException('settings value must be a JSON object');
        }
      }
      valid++;
    }
    return valid;
  }

  Future<BackupRestoreStatus> _rollbackRestore(String? before) async {
    if (before == null) {
      ErrorLog.note('RESTORE ROLLBACK FAILED', StateError('no snapshot'));
      return BackupRestoreStatus.storageErrorRollbackFailed;
    }
    final back = await _restore(
      before,
      rollback: false,
      restampAndPush: false,
    );
    debugPrint('[RESTORE BACKUP] previous data put back: $back');
    if (back == BackupRestoreStatus.ok) {
      return BackupRestoreStatus.storageErrorRolledBack;
    }
    ErrorLog.note(
      'RESTORE ROLLBACK FAILED',
      StateError('rollback returned $back'),
    );
    return BackupRestoreStatus.storageErrorRollbackFailed;
  }

  Future<BackupRestoreStatus> _restore(
    String jsonStr, {
    required bool rollback,
    bool restampAndPush = true,
    bool stripCalendarEventIds = false,
  }) async {
    String? before;
    var writing = false;
    try {
      if (rollback && jsonStr.length > maxBackupChars) {
        return BackupRestoreStatus.tooLarge;
      }
      final decoded = jsonDecode(jsonStr.trim());
      if (decoded is! Map<String, dynamic>) {
        return BackupRestoreStatus.invalidFormat;
      }

      for (final k in const ['habits', 'habit_logs', 'tasks', 'schedule_slots']) {
        if (decoded[k] != null && decoded[k] is! List) {
          return BackupRestoreStatus.invalidFormat;
        }
      }
      if (decoded['prefs'] != null && decoded['prefs'] is! Map) {
        return BackupRestoreStatus.invalidFormat;
      }
      if (decoded['collections'] != null && decoded['collections'] is! Map) {
        return BackupRestoreStatus.invalidFormat;
      }
      if (decoded['settings'] != null &&
          decoded['settings'] is! Map<String, dynamic>) {
        return BackupRestoreStatus.invalidFormat;
      }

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
      var slots = parse('schedule_slots', ScheduleSlotItem.fromMap);

      final backupOwnerHash = decoded['owner_hash'];
      final currentOwnerHash = currentBackupOwnerHash();
      final crossAccount = backupOwnerHash is String &&
          backupOwnerHash.isNotEmpty &&
          currentOwnerHash != null &&
          backupOwnerHash != currentOwnerHash;
      final shouldStripCalendarIds = stripCalendarEventIds || crossAccount;
      if (shouldStripCalendarIds && slots != null) {
        slots = [
          for (final s in slots)
            ScheduleSlotItem.fromMap(
              Map<String, dynamic>.from(s.toMap())..remove('calendarEventId'),
            ),
        ];
      }

      final collectionPrefs = _collectionsOf(
        decoded,
        stripCalendarEventIds: shouldStripCalendarIds,
      );
      if (collectionPrefs == null) {
        return BackupRestoreStatus.invalidFormat;
      }

      final full = decoded['prefs'] is Map;
      final otherPrefs = <String, dynamic>{};
      var validOtherPrefs = 0;
      if (full) {
        final filePrefs = Map<String, dynamic>.from(decoded['prefs'] as Map);
        for (final entry in filePrefs.entries) {
          if (!RecordStore.collections.contains(entry.key)) {
            otherPrefs[entry.key] = entry.value;
          }
        }
        final checked = _countValidOtherPrefs(otherPrefs);
        if (checked == null) {
          return BackupRestoreStatus.invalidFormat;
        }
        validOtherPrefs = checked;
      }

      final hasRecognizedSection = validOtherPrefs > 0 ||
          collectionPrefs.isNotEmpty ||
          decoded['settings'] is Map<String, dynamic> ||
          habits != null ||
          logs != null ||
          tasks != null ||
          slots != null;
      if (!hasRecognizedSection) {
        return BackupRestoreStatus.invalidFormat;
      }
      if (full &&
          validOtherPrefs == 0 &&
          (collectionPrefs.isEmpty || otherPrefs.isNotEmpty)) {
        return BackupRestoreStatus.invalidFormat;
      }

      if (rollback) {
        try {
          before = await exportFullBackupJson();
        } catch (e) {
          ErrorLog.note('RESTORE BACKUP: could not snapshot current data', e);
          return BackupRestoreStatus.storageErrorRolledBack;
        }
      }
      writing = true;

      if (full) {
        final prefs = await SharedPreferences.getInstance();
        final written = await BackupService.restore(prefs, otherPrefs);
        if (written == 0 && (collectionPrefs.isEmpty || otherPrefs.isNotEmpty)) {
          return await _rollbackRestore(before);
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
        await ExternalCalendarService().loadDone();
        if (restampAndPush) {
          unawaited(CloudKvService().pushSettings());
          unawaited(CloudKvService().pushDeepWork());
        }
      } else if (collectionPrefs.isNotEmpty) {
        await RecordStore.restoreCollections(collectionPrefs);
        await SubjectTasksService().init();
        if (restampAndPush) {
          await SubjectTasksService().restampAndPushAll();
        }
        await TasksStorageService().reloadFromStorage();
        await HabitsStorageService().reloadFromStorage();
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
          calendarSyncTarget: own.calendarSyncTarget,
          googleCalendarConnected: own.googleCalendarConnected,
          googleCalendarEmail: own.googleCalendarEmail,
          googleCalendarAccessToken: own.googleCalendarAccessToken,
          googleCalendarRefreshToken: own.googleCalendarRefreshToken,
          googleCalendarId: own.googleCalendarId,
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

      if (restampAndPush) {
        if (habits == null && tasks == null && slots == null) {
          if (habitsService.allHabits.isNotEmpty) {
            await habitsService.saveAllHabits(
              habitsService.allHabits.toList(),
              pushToCloud: true,
            );
          }
          for (final h in habitsService.allHabits) {
            await SyncPort.instance.pushHabit(h);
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
        } else if (habits != null || logs != null) {
          for (final h in habitsService.allHabits) {
            await SyncPort.instance.pushHabit(h);
          }
          unawaited(SyncPort.instance.pushHabitYears());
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
      return BackupRestoreStatus.ok;
    } on FormatException catch (e) {
      ErrorLog.note('RESTORE BACKUP', e);
      if (!writing) return BackupRestoreStatus.invalidFormat;
      return _rollbackRestore(before);
    } catch (e) {
      ErrorLog.note('RESTORE BACKUP', e);
      if (!writing) return BackupRestoreStatus.invalidFormat;
      return _rollbackRestore(before);
    }
  }

  Future<bool> resetAllDataToPristine({bool keepCalendarEvents = false}) async {
    var secretsCleared = true;
    try {
      String? refreshToken;
      try {
        refreshToken = (await _s.getSettings()).googleCalendarRefreshToken;
      } catch (e) {
        ErrorLog.note('RESET READ TOKEN', e);
      }
      if (!keepCalendarEvents) {
        await TasksStorageService().deleteUpcomingCalendarEvents();
      }
      await CloudKvService().stop();
      await CloudAuthService().signOut(localOnly: true);
      if (refreshToken != null && refreshToken.isNotEmpty) {
        try {
          await GoogleTokenManager()
              .revoke(refreshToken)
              .timeout(const Duration(seconds: 5));
        } catch (e) {
          ErrorLog.note('RESET REVOKE GOOGLE', e);
        }
      }
      if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
        try {
          await GoogleMobileSignIn.signOut()
              .timeout(const Duration(seconds: 5));
        } catch (e) {
          ErrorLog.note('RESET GOOGLE SIGN-OUT', e);
        }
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
      GeminiVoiceService.clearLimits();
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
