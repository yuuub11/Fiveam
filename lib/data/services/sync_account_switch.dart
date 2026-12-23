import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/utils/json_list.dart';
import '../../core/utils/year_bits.dart';
import '../../domain/models/planner_entities.dart';
import '../db/record_store.dart';
import 'backup_export.dart';
import 'android_widget_service.dart';
import 'cloud_kv_service.dart';
import 'external_calendar_service.dart';
import 'google_calendar_service.dart';
import 'google_token_manager.dart';
import 'deep_work_service.dart';
import 'habits_storage_service.dart';
import 'item_categories.dart';
import 'kpi_schedule_service.dart';
import 'secret_store.dart';
import 'settings_service.dart';
import 'subject_tasks_service.dart';
import 'tasks_storage_service.dart';
import '../../core/utils/error_log.dart';
import 'ai_consent.dart';
import 'calendar_outbox.dart';
import 'local_copies.dart';
import 'voice_recordings.dart';

/// The local side of an account change on one device: the previous
/// account's tasks, plan, habits and focus history must not go into the
/// new account. Settings stay. SyncService clears its own sync state.
class AccountSwitch {
  AccountSwitch._();

  /// The backup key of an account change in progress: set after its backup
  /// is stored, removed when the new account is saved as the last one.
  static const pendingKey = 'account_switch_pending_v1';

  /// Adds the records of a backup made at an account change. The newest copy
  /// of each record wins, habit days are only added, records deleted since
  /// ([isDeleted]) stay deleted. Returns how many records changed.
  static Future<int> mergeBackup(
    String json,
    bool Function(String kind, String id) isDeleted,
  ) async {
    final decoded = jsonDecode(json);
    final all = decoded is Map ? decoded['collections'] : null;
    if (all is! Map) throw const FormatException('no collections');
    List<T> read<T>(String coll, T Function(Map<String, dynamic>) f) =>
        decodeEach(all[coll] ?? const [], f, onSkip: (_) {});

    final tasks = TasksStorageService();
    final habits = HabitsStorageService();
    var n = await tasks.applyRemoteTasks([
      for (final t in read(RecordStore.tasks, TaskItem.fromMap))
        if (!isDeleted('task', t.id)) t,
    ]);
    n += await tasks.applyRemoteSlots([
      for (final s in read(RecordStore.slots, ScheduleSlotItem.fromMap))
        if (!isDeleted('slot', s.id)) s,
    ]);
    n += await SubjectTasksService().applyRemoteTasks([
      for (final t in read(RecordStore.subjectTasks, SubjectTask.fromMap))
        if (!isDeleted('subject', t.id)) t,
    ]);
    n += await habits.applyRemoteHabits([
      for (final h in read(RecordStore.habits, StoredHabit.fromMap))
        if (!isDeleted('habit', h.id)) h,
    ]);
    final years = <(String, int, String)>[];
    for (final row in read(RecordStore.habitYears, (m) => m)) {
      if (row
          case {
            'habit_id': final String id,
            'year': final int year,
            'bits': final String bits,
          } when !isDeleted('habit', id)) {
        final add = YearBits.decode(bits);
        final here = YearBits.decode(habits.yearBitsOf(id, year));
        if (add == null || here == null) continue;
        for (var i = 0; i < add.length; i++) {
          add[i] |= here[i];
        }
        years.add((id, year, YearBits.encode(add)));
      }
    }
    n += await habits.applyRemoteYears(years);

    // Focus sessions are kept on the device only: add the missing ones.
    final here = _rows(await RecordStore.readJson(RecordStore.deepWorkSessions));
    final known = {for (final s in here) '${s['id']}'};
    final missing = [
      for (final s in read(RecordStore.deepWorkSessions, (m) => m))
        if (s['id'] != null && known.add('${s['id']}')) s,
    ];
    if (missing.isNotEmpty) {
      String ended(Map s) => '${s['ended_at'] ?? ''}';
      await RecordStore.writeList(
        RecordStore.deepWorkSessions,
        [...here, ...missing]..sort((a, b) => ended(b).compareTo(ended(a))),
      );
      CloudKvService.deepWorkChanged.value++;
    }
    return n + missing.length;
  }

  static List<Map<String, dynamic>> _rows(String? json) =>
      decodeEach(jsonDecode(json ?? '[]'), (m) => m, onSkip: (_) {});

  /// Keeps a full backup of the local data under [backupKey], then clears
  /// the stores. False when the backup failed: then nothing is cleared and
  /// sync must not start (it would mix the two accounts).
  static Future<bool> backupAndClearLocal(SharedPreferences p,
      String backupKey, void Function(String) log) async {
    // The app was killed during the wipe: the stored backup is the real one, a
    // new export would read half-cleared stores.
    if (p.getString(pendingKey) == backupKey) {
      log('[SYNC] finishing an account change that was cut off');
    } else {
      try {
        await RecordStore.writeText(
          backupKey,
          await exportBackupJson(),
        );
        await RecordStore.removeTexts(
          (k) =>
              k.startsWith('sync_account_switch_backup_v1_') && k != backupKey,
        );
        await p.setString(pendingKey, backupKey);
      } catch (e) {
      // No copy: the wipe would lose the edits for good. Keep the data, do
      // not sync now; the next start tries again.
        ErrorLog.note('SYNC: backup before the account change failed', e);
        RecordStore.reportSkippedSave();
        return false;
      }
    }
    // The desktop calendar token ends at Google too, not only here.
    final token = (await SettingsService().getSettings())
        .googleCalendarRefreshToken;
    if (token != null && token.isNotEmpty) {
      unawaited(GoogleTokenManager().revoke(token));
    }
    // A running session belongs to the previous account: no XP for this one.
    await DeepWorkService().abortActiveSession();
    // Independent stores and keys: cleared at the same time.
    final userKvKeys = <Future<bool>>[
      p.remove(DeepWorkService.xpKey),
      p.remove(DeepWorkService.xpLedgerKey),
      p.remove('goals'),
      p.remove('group_code'),
      p.remove('group_id'),
      p.remove('group_explicitly_selected'),
      p.remove('hidden_subjects'),
      p.remove('kpi_zoom_links_v1'),
      p.remove('kpi_custom_lessons_v1'),
      p.remove('sync_unparsed_since_v1'),
      p.remove(ItemCategories.iconsKey),
      p.remove(ItemCategories.oldKey),
      p.remove(ExternalCalendarService.hiddenKey),
      p.remove(GoogleCalendarService.pendingTagsKey),
      p.remove(GoogleCalendarService.rememberedAccountsKey),
    ];
    for (final k in p.getKeys().toList()) {
      if (k.startsWith('item_categories_') ||
          k.startsWith('form_draft_') ||
          k.startsWith(AiConsent.prefix) ||
          k.startsWith('kpi_custom_exams_v1_')) {
        userKvKeys.add(p.remove(k));
      }
    }
    // Scrub user-owned fields stored inside app_user_settings_v1.
    final rawSettings = p.getString(SettingsService.settingsKey);
    if (rawSettings != null && rawSettings.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawSettings);
        if (decoded is Map) {
          final m = Map<String, dynamic>.from(decoded);
          for (final field in const [
            'daily_goal',
            'weekly_goal',
            'monthly_goal',
            'group_code',
            'group_id',
            'group_explicitly_selected',
            'hidden_subjects',
            'gemini_api_key',
            'google_calendar_access_token',
            'google_calendar_refresh_token',
            'google_calendar_email',
            'google_calendar_connected',
            'google_calendar_sync',
            'samsung_calendar_sync',
            'calendar_sync_target',
            'google_calendar_id',
            'selected_calendar_id',
            'selected_calendar_name',
            'obsidian_vault_path',
            'custom_ai_model',
          ]) {
            m.remove(field);
          }
          userKvKeys.add(p.setString(SettingsService.settingsKey, jsonEncode(m)));
        }
      } catch (_) {}
    }
    ItemCategories.icons.clear();
    ItemCategories.changed.value++;
    await Future.wait([
      TasksStorageService().clearAll(),
      HabitsStorageService().clearAllHabitsData(),
      SubjectTasksService().clearAllTasks(),
      KpiScheduleService().clearAllCustomData(),
      RecordStore.writeList(DeepWorkService.sessionsKey, const []),
      RecordStore.writeText('sync_unparsed_since_v1', '{}'),
      SecretStore.write(const {
        'gemini_api_key': null,
        'google_calendar_access_token': null,
        'google_calendar_refresh_token': null,
      }),
      ...userKvKeys,
    ]);
    // Copies, recordings and unsent calendar changes of the previous account.
    CalendarOutbox.shared.clear();
    await RecordStore.removeTexts((k) => RegExp(r'_backup(_\d+)?$').hasMatch(k));
    await LocalCopies.deleteAll();
    await VoiceRecordings.cleanOld(age: Duration.zero);
    await ErrorLog.clear();
    SettingsService().forgetCache();
    // The cached calendar events and the tested token go with the account.
    GoogleTokenManager().forgetGood();
    ExternalCalendarService().reset();
    // Settings and Deep Work stamps belong to the previous account.
    await CloudKvService.forgetSyncMarks(p);
    // Reads the scrubbed settings and tells the screens and the widget.
    await SettingsService().reloadFromStorage();
    AndroidWidgetService().requestUpdate();
    return true;
  }
}
