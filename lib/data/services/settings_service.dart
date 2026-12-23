import 'dart:convert';
import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../domain/models/planner_entities.dart';
import '../../core/utils/logical_date_helper.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/error_log.dart';
import '../db/record_store.dart';
import 'corrupt_copy.dart';
import 'secret_store.dart';

class SettingsService extends ChangeNotifier {
  static final SettingsService _instance = SettingsService._internal();
  factory SettingsService() => _instance;
  SettingsService._internal();

  /// Local storage key of the app settings (JSON).
  static const String settingsKey = 'app_user_settings_v1';

  /// Set after the one-time wipe in main(). A missing flag wipes all data
  /// on the next start, so every full reset must set it again.
  static const String cleanSlateKey = 'dayforge_pristine_clean_v6';
  static const String defaultDailyGoal = '';
  static const String defaultWeeklyGoal = '';
  static const String defaultMonthlyGoal = '';
  static const String _legacyDailyGoal =
      'Здати лабораторну з хімії та підготувати звіт №3';
  static const String _legacyWeeklyGoal =
      'Закрити всі лабораторні та провести 5 Deep Work сесій';
  static const String _legacyGenericDaily =
      'Сфокусуватися на головному пріоритеті дня';
  static const String _legacyGenericWeekly =
      'Досягти ключових цілей тижня та зберегти фокус';
  static const String _legacyGenericMonthly =
      'Закрити всі ключові цілі місяця та втримати дисципліну';

  static String sanitizeDailyGoal(String? raw) {
    if (raw == null ||
        raw.trim().isEmpty ||
        raw.trim() == _legacyDailyGoal ||
        raw.trim() == _legacyGenericDaily) {
      return '';
    }
    return raw.trim();
  }

  /// The prompt texts that older builds saved as if they were goals.
  static const _goalPrompts = {
    'Вкажіть ціль на цей тиждень...',
    'Set your weekly goal...',
    'Вкажіть ціль на цей місяць...',
    'Set your monthly goal...',
  };

  static String sanitizeWeeklyGoal(String? raw) {
    if (raw == null ||
        raw.trim().isEmpty ||
        _goalPrompts.contains(raw.trim()) ||
        raw.trim() == _legacyWeeklyGoal ||
        raw.trim() == _legacyGenericWeekly) {
      return '';
    }
    return raw.trim();
  }

  static String sanitizeMonthlyGoal(String? raw) {
    if (raw == null ||
        raw.trim().isEmpty ||
        _goalPrompts.contains(raw.trim()) ||
        raw.trim() == _legacyGenericMonthly) {
      return '';
    }
    return raw.trim();
  }

  /// Old builds wrote one dead value over the user's own one.
  static const _oldBuiltInSha256 =
      'ba1915ee0858e9fc87c17726db8c451ac80f619af7a1efe3849e498be119709f';

  static bool _isOldBuiltIn(String s) =>
      sha256.convert(utf8.encode(s)).toString() == _oldBuiltInSha256;

  static String? sanitizeApiKey(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty || _isOldBuiltIn(trimmed)) {
      return '';
    }
    return trimmed;
  }

  UserSettings? _cachedSettings;

  /// Interface language on first start: Ukrainian when the device is in
  /// Ukrainian, English otherwise. Tests may replace it.
  static String Function() systemLanguage = () {
    final code = PlatformDispatcher.instance.locale.languageCode.toLowerCase();
    return code == 'uk' ? 'uk' : 'en';
  };

  /// Settings of a fresh install: system theme, system language.
  static UserSettings freshSettings() {
    final lang = systemLanguage();
    return UserSettings(
      colorPaletteId: 'auto',
      language: lang,
      // Notifications and voice notes follow the interface language.
      notificationLanguage: 'ui',
      voiceOutputLanguage: 'ui',
      // Reminders come at the start time of the event.
      alarmLeadMinutes: 0,
    );
  }

  UserSettings get cachedSettings => _cachedSettings ?? UserSettings();

  // A field of the wrong type (an old or edited file) reads as missing and
  // gets its default: one bad field must not reset every setting.
  static String? _str(Map<String, dynamic> m, String k) {
    final v = m[k];
    return v is String ? v : null;
  }

  static bool? _bool(Map<String, dynamic> m, String k) {
    final v = m[k];
    return v is bool ? v : null;
  }

  static num? _num(Map<String, dynamic> m, String k) {
    final v = m[k];
    return v is num ? v : null;
  }

  Future<UserSettings> getSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final jsonStr = prefs.getString(settingsKey);
    if (jsonStr == null) {
      _cachedSettings = freshSettings();
      // The keys the background isolate reads (notification language,
      // vibration) and the memory copies (day start, theme), as after a
      // save: a reset must not keep the old day start until a restart.
      await Future.wait(_derivedWrites(prefs, _cachedSettings!));
      _applyInMemory(_cachedSettings!);
      return _cachedSettings!;
    }
    try {
      final map = jsonDecode(jsonStr) as Map<String, dynamic>;
      await _applySecrets(prefs, map);
      final rawDaily = _str(map, 'daily_goal');
      final rawWeekly = _str(map, 'weekly_goal');
      final rawMonthly = _str(map, 'monthly_goal');
      final cleanDaily = sanitizeDailyGoal(rawDaily);
      final cleanWeekly = sanitizeWeeklyGoal(rawWeekly);
      final cleanMonthly = sanitizeMonthlyGoal(rawMonthly);
      final rawHidden = map['hidden_subjects'];
      final cleanHidden = rawHidden is List
          ? rawHidden
                .map((e) => e.toString().trim())
                .where((s) => s.isNotEmpty)
                .toList()
          : <String>[];
      final paletteId = _str(map, 'color_palette_id') ?? 'auto';
      final accentId = _str(map, 'accent_color_id') ?? 'auto';

      final explicitlySelected =
          _bool(map, 'group_explicitly_selected') ?? false;
      final storedCode = _str(map, 'group_code')?.trim() ?? '';
      final storedId = _str(map, 'group_id')?.trim() ?? '';

      // Clear legacy automatic МА-62 default if the user never explicitly selected a group
      final effectiveGroupCode = explicitlySelected ? storedCode : '';
      final effectiveGroupId = explicitlySelected ? storedId : '';

      final rawApiKey = _str(map, 'gemini_api_key');
      final cleanApiKey = sanitizeApiKey(rawApiKey);

      final settings = UserSettings(
        dayStartHour: (_num(map, 'day_start_hour')?.toInt() ?? 5).clamp(0, 23),
        dayStartMinute: (_num(map, 'day_start_minute')?.toInt() ?? 0).clamp(
          0,
          59,
        ),
        groupCode: effectiveGroupCode,
        groupId: effectiveGroupId,
        groupExplicitlySelected:
            explicitlySelected && effectiveGroupCode.isNotEmpty,
        googleCalendarSync:
            _bool(map, 'google_calendar_sync') ??
            _bool(map, 'samsung_calendar_sync') ??
            true,
        calendarSyncTarget:
            _str(map, 'calendar_sync_target') ??
            ((map['google_calendar_connected'] == true ||
                    (_str(map, 'google_calendar_email') ?? '').isNotEmpty)
                ? 'google'
                : 'none'),
        googleCalendarConnected:
            _bool(map, 'google_calendar_connected') ?? false,
        googleCalendarEmail: _str(map, 'google_calendar_email'),
        googleCalendarAccessToken: _str(map, 'google_calendar_access_token'),
        googleCalendarRefreshToken: _str(map, 'google_calendar_refresh_token'),
        googleCalendarId: _str(map, 'google_calendar_id') ?? 'primary',
        obsidianVaultPath: _str(map, 'obsidian_vault_path'),
        geminiApiKey: cleanApiKey,
        alarmLeadMinutes: _num(map, 'alarm_lead_minutes')?.toInt() ?? 0,
        alarmVibration: _bool(map, 'alarm_vibration') ?? true,
        themeModeDarkAmoled: paletteId == 'amoled_pitch',
        colorPaletteId: paletteId,
        accentColorId: accentId,
        dailyGoal: cleanDaily,
        weeklyGoal: cleanWeekly,
        monthlyGoal: cleanMonthly,
        hiddenSubjects: cleanHidden,
        language: _str(map, 'language') ?? 'uk',
        // 'ru' was removed: such a setting follows the interface now.
        voiceOutputLanguage: switch (_str(map, 'voice_output_language')) {
          'uk' => 'uk',
          'en' => 'en',
          _ => 'ui',
        },
        notificationLanguage: switch (_str(map, 'notification_language')) {
          'uk' => 'uk',
          'en' => 'en',
          _ => 'ui',
        },
        selectedCalendarId: _str(map, 'selected_calendar_id'),
        selectedCalendarName: _str(map, 'selected_calendar_name'),
        customAiModel: _str(map, 'custom_ai_model'),
      );
      // Synchronize the logical day start hour and minute
      LogicalDateHelper.dayStartHour = settings.dayStartHour;
      LogicalDateHelper.dayStartMinute = settings.dayStartMinute;
      AppTheme.applySettings(
        palette: settings.colorPaletteId,
        accent: settings.accentColorId,
        amoledOverride: settings.themeModeDarkAmoled,
      );
      _cachedSettings = settings;

      // Persist migrated settings if legacy values were cleaned
      if (rawDaily == _legacyDailyGoal ||
          rawWeekly == _legacyWeeklyGoal ||
          (!explicitlySelected && storedCode.isNotEmpty) ||
          (rawApiKey != null && _isOldBuiltIn(rawApiKey.trim()))) {
        // A failed save must not reach the catch below: the text was read
        // fine, so it is not "unreadable", and the settings must stay.
        try {
          await saveSettings(settings);
        } catch (e, st) {
          ErrorLog.record(e, st);
        }
      }

      return settings;
    } catch (_) {
      // Keep the unreadable text before any save overwrites it with
      // defaults: it may hold the Google and Gemini keys. Every
      // different copy is kept, not only the first.
      try {
        await keepCorruptCopy(
          prefs,
          settingsKey,
          jsonStr,
          suffix: '_unreadable_backup',
        );
      } catch (e, st) {
        // No copy: the next save must not overwrite the text (it tries
        // the copy again first).
        ErrorLog.record(e, st);
        _unreadableNotKept = jsonStr;
      }
      // The secrets live in the key store, not in the broken text: read
      // them, so the next save keeps them. Without this the defaults have
      // no tokens and a save deletes the Google tokens and the AI keys.
      Map<String, String>? stored;
      try {
        stored = await SecretStore.readAll();
      } catch (_) {}
      if (stored != null) {
        _secretCache = {for (final f in SecretStore.fields) f: stored[f]};
      }
      _cachedSettings = UserSettings(
        language: systemLanguage(),
        googleCalendarAccessToken: stored?['google_calendar_access_token'],
        googleCalendarRefreshToken: stored?['google_calendar_refresh_token'],
        geminiApiKey: stored?['gemini_api_key'],
      );
      AppTheme.applySettings(
        palette: _cachedSettings!.colorPaletteId,
        accent: _cachedSettings!.accentColorId,
        amoledOverride: _cachedSettings!.themeModeDarkAmoled,
      );
      return _cachedSettings!;
    }
  }

  /// Secret values last read from or written to the key store: a save
  /// writes only the ones that changed.
  Map<String, String?>? _secretCache;

  /// Puts the key-store secrets into [map]. Secrets still in the settings
  /// file (older versions) move to the key store once. Without a working
  /// key store the file values stay as they are.
  Future<void> _applySecrets(
    SharedPreferences prefs,
    Map<String, dynamic> map,
  ) async {
    // Read once per run: the key store is a platform call (DPAPI /
    // Keystore) for each field, and getSettings runs often. The cache is
    // kept up to date by _storeSecrets.
    final cached = _secretCache;
    final fileHasSecrets = SecretStore.fields.any(
      (f) => map[f] is String && (map[f] as String).isNotEmpty,
    );
    if (cached != null && !fileHasSecrets) {
      for (final e in cached.entries) {
        if (e.value != null) map[e.key] = e.value;
      }
      for (final e in _memorySecrets.entries) {
        if (!(map[e.key] is String && (map[e.key] as String).isNotEmpty)) {
          map[e.key] = e.value;
        }
      }
      return;
    }
    final stored = await SecretStore.readAll();
    // Secrets the key store could not take in this run (see
    // _storeSecrets): they live in memory until a restart.
    for (final e in _memorySecrets.entries) {
      if (!(map[e.key] is String && (map[e.key] as String).isNotEmpty)) {
        map[e.key] = e.value;
      }
    }
    if (stored == null) return;
    final inFile = <String, String>{
      for (final f in SecretStore.fields)
        if (map[f] is String && (map[f] as String).isNotEmpty)
          f: map[f] as String,
    };
    if (inFile.isNotEmpty) {
      if (!await SecretStore.write(inFile)) return;
      for (final f in inFile.keys) {
        map.remove(f);
      }
      await prefs.setString(settingsKey, jsonEncode(map));
      stored.addAll(inFile);
    }
    _secretCache = {for (final f in SecretStore.fields) f: stored[f]};
    map.addAll(stored);
  }

  /// Moves the secrets of [map] to the key store (only the changed ones).
  /// They stay in [map] (the settings file) only when the key store fails.
  Future<void> _storeSecrets(Map<String, dynamic> map) async {
    final values = <String, String?>{
      for (final f in SecretStore.fields)
        f: (map[f] as String?)?.isEmpty == true ? null : map[f] as String?,
    };
    final cache = _secretCache;
    // Unknown key-store state (its read failed): write only the values we
    // have, plus explicit deletes for disconnected Calendar tokens.
    final disconnectedCalendar = map['google_calendar_connected'] == false;
    final changed = cache == null
        ? {
            for (final e in values.entries)
              if (e.value != null ||
                  (disconnectedCalendar &&
                      (e.key == 'google_calendar_access_token' ||
                          e.key == 'google_calendar_refresh_token')))
                e.key: e.value,
          }
        : {
            for (final e in values.entries)
              if (cache[e.key] != e.value) e.key: e.value,
          };
    if (changed.isNotEmpty && !await SecretStore.write(changed)) {
      // The key store failed: the tokens and keys stay in memory for this
      // run only, never in the plain settings file. The user is told
      // (sign-in and keys must be entered again after a restart).
      _memorySecrets
        ..clear()
        ..addAll({
          for (final e in values.entries)
            if (e.value != null) e.key: e.value!,
        });
      secretsNotKept.value = true;
    } else {
      _secretCache = values;
      _memorySecrets.clear();
    }
    for (final f in SecretStore.fields) {
      map.remove(f);
    }
  }

  /// The unreadable settings text when its copy could not be kept, or null.
  String? _unreadableNotKept;

  /// True when the stored settings text may be overwritten: it was
  /// readable, or its unreadable copy is kept now. Else the change stays in
  /// memory for this run and the app shows the save-failure message.
  Future<bool> _unreadableTextKept(SharedPreferences prefs) async {
    final raw = _unreadableNotKept;
    if (raw == null) return true;
    try {
      final kept = await keepCorruptCopy(
        prefs,
        settingsKey,
        raw,
        suffix: '_unreadable_backup',
      );
      if (!kept) {
        RecordStore.reportSkippedSave();
        return false;
      }
      _unreadableNotKept = null;
      return true;
    } catch (e, st) {
      ErrorLog.record(e, st);
      RecordStore.reportSkippedSave();
      return false;
    }
  }

  /// Tokens and keys the key store refused in this run (memory only).
  final Map<String, String> _memorySecrets = {};

  /// True when the key store failed to save tokens or keys in this run.
  static final ValueNotifier<bool> secretsNotKept = ValueNotifier(false);

  Future<void> saveSettings(UserSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    final hasGroup =
        settings.groupCode.trim().isNotEmpty &&
        settings.groupId.trim().isNotEmpty;
    final normalizedSettings = settings.copyWith(
      groupCode: hasGroup ? settings.groupCode.trim() : '',
      groupId: hasGroup ? settings.groupId.trim() : '',
      groupExplicitlySelected:
          hasGroup &&
          (settings.groupExplicitlySelected ||
              settings.groupCode.trim().isNotEmpty),
      geminiApiKey: sanitizeApiKey(settings.geminiApiKey),
    );
    final map = {
      'day_start_hour': normalizedSettings.dayStartHour,
      'day_start_minute': normalizedSettings.dayStartMinute,
      'group_code': normalizedSettings.groupCode,
      'group_id': normalizedSettings.groupId,
      'group_explicitly_selected': normalizedSettings.groupExplicitlySelected,
      'calendar_sync_target': normalizedSettings.calendarSyncTarget,
      'samsung_calendar_sync': normalizedSettings.googleCalendarSync,
      'google_calendar_sync': normalizedSettings.googleCalendarSync,
      'google_calendar_connected': normalizedSettings.googleCalendarConnected,
      'google_calendar_email': normalizedSettings.googleCalendarEmail,
      'google_calendar_access_token':
          normalizedSettings.googleCalendarAccessToken,
      'google_calendar_refresh_token':
          normalizedSettings.googleCalendarRefreshToken,
      'google_calendar_id': normalizedSettings.googleCalendarId,
      'obsidian_vault_path': normalizedSettings.obsidianVaultPath,
      'gemini_api_key': normalizedSettings.geminiApiKey,
      'alarm_lead_minutes': normalizedSettings.alarmLeadMinutes,
      'alarm_vibration': normalizedSettings.alarmVibration,
      'theme_mode_dark_amoled':
          normalizedSettings.colorPaletteId == 'amoled_pitch',
      'color_palette_id': normalizedSettings.colorPaletteId,
      'accent_color_id': normalizedSettings.accentColorId,
      'daily_goal': sanitizeDailyGoal(normalizedSettings.dailyGoal),
      'weekly_goal': sanitizeWeeklyGoal(normalizedSettings.weeklyGoal),
      'monthly_goal': sanitizeMonthlyGoal(normalizedSettings.monthlyGoal),
      'hidden_subjects': normalizedSettings.hiddenSubjects,
      'language': normalizedSettings.language,
      'voice_output_language': normalizedSettings.voiceOutputLanguage,
      'notification_language': normalizedSettings.notificationLanguage,
      'selected_calendar_id': normalizedSettings.selectedCalendarId,
      'selected_calendar_name': normalizedSettings.selectedCalendarName,
      'custom_ai_model':
          (normalizedSettings.customAiModel?.trim().isNotEmpty ?? false)
              ? normalizedSettings.customAiModel!.trim()
              : null,
    };
    await _storeSecrets(map);
    final keepText = !await _unreadableTextKept(prefs);
    // Three independent keys: written at the same time.
    await Future.wait([
      if (!keepText) prefs.setString(settingsKey, jsonEncode(map)),
      ..._derivedWrites(prefs, normalizedSettings),
    ]);
    _applyInMemory(normalizedSettings);
    _cachedSettings = normalizedSettings;
    notifyListeners();
  }

  /// Flat keys read by the background notification code (no settings JSON
  /// parse there): the resolved language and the global vibration switch.
  List<Future<bool>> _derivedWrites(
    SharedPreferences prefs,
    UserSettings s,
  ) => [
    prefs.setString('notification_language', s.resolvedNotificationLanguage),
    prefs.setBool('notification_vibrate', s.alarmVibration),
  ];

  void _applyInMemory(UserSettings s) {
    LogicalDateHelper.dayStartHour = s.dayStartHour;
    LogicalDateHelper.dayStartMinute = s.dayStartMinute;
    AppTheme.applySettings(
      palette: s.colorPaletteId,
      accent: s.accentColorId,
      amoledOverride: s.colorPaletteId == 'amoled_pitch',
    );
  }

  /// Reads the settings again after another part of the app wrote the
  /// stored JSON (cloud sync), without writing that JSON back: updates the
  /// flat notification keys, the day start, the theme and the listeners.
  Future<void> reloadFromStorage() async {
    _cachedSettings = null;
    final s = await getSettings();
    final prefs = await SharedPreferences.getInstance();
    await Future.wait(_derivedWrites(prefs, s));
    _applyInMemory(s);
    notifyListeners();
  }

  /// For AppDataService (backup restore, full reset): the next read
  /// loads the settings and secrets from storage again.
  void forgetCache() {
    _cachedSettings = null;
    _secretCache = null;
    _memorySecrets.clear();
  }

  /// For AppDataService: tells the screens that the settings changed.
  void notifyChanged() => notifyListeners();
}
