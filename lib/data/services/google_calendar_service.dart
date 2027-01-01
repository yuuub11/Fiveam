import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/localization/app_strings.dart';
import '../../domain/models/google_calendar_event_item.dart';
import '../../domain/models/planner_entities.dart';
import '../../domain/models/habit.dart';
import '../../domain/models/google_account_item.dart';
import '../../domain/models/schedule_slot.dart';
import '../../core/utils/run_limited.dart';
import 'settings_service.dart';
import '../../core/utils/time_format.dart';
import '../../core/utils/logical_date_helper.dart';
import 'device_calendar_gateway.dart';
import 'calendar_outbox.dart';
import 'google_calendar_rest.dart';
import 'google_mobile_sign_in.dart';
import 'google_sign_in_flow.dart';
import 'google_token_manager.dart';
import 'phone_calendar_service.dart';
import 'external_calendar_service.dart';
import 'phone_event_ids.dart';
import '../../core/utils/error_log.dart';

export 'device_calendar_gateway.dart' show DeviceCalendarInfo;
export 'google_sign_in_flow.dart' show GoogleAuthResult;

class GoogleCalendarService {
  static final GoogleCalendarService _instance =
      GoogleCalendarService._internal();
  factory GoogleCalendarService() => _instance;
  GoogleCalendarService._internal();

  PhoneCalendarService get _phone => PhoneCalendarService();
  DeviceCalendarGateway get _gateway => DeviceCalendarGateway.instance;

  bool get isSyncEnabled =>
      SettingsService().cachedSettings.isCalendarSyncEnabled;

  bool get isConnected =>
      SettingsService().cachedSettings.googleCalendarConnected;

  String? get connectedEmail =>
      SettingsService().cachedSettings.googleCalendarEmail;

  Future<bool> hasCalendarPermissions() => _phone.hasCalendarPermissions();

  static const String rememberedAccountsKey =
      'remembered_google_accounts_list';

  Future<List<GoogleAccountItem>> getRememberedGoogleAccounts() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(rememberedAccountsKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        final list = <GoogleAccountItem>[
          if (decoded is List)
            for (final e in decoded)
              if (e is Map) ?_accountOrNull(e),
        ];
        if (list.isNotEmpty) return list;
      }
    } catch (e) {
      ErrorLog.note('GET REMEMBERED GOOGLE ACCOUNTS', e);
    }

    final currEmail = connectedEmail;
    if (currEmail != null &&
        currEmail.trim().isNotEmpty &&
        currEmail.contains('@')) {
      final defaultItem = GoogleAccountItem(
        email: currEmail.trim(),
        displayName: currEmail.trim().split('@').first,
        isDeviceAccount: true,
      );
      await _saveRememberedAccounts([defaultItem]);
      return [defaultItem];
    }

    return [];
  }

  Future<void> rememberGoogleAccount(GoogleAccountItem account) async {
    final current = await getRememberedGoogleAccounts();
    final updated = <GoogleAccountItem>[];
    bool found = false;
    for (final a in current) {
      if (a.email.trim().toLowerCase() == account.email.trim().toLowerCase()) {
        updated.add(account);
        found = true;
      } else {
        updated.add(a);
      }
    }
    if (!found) {
      updated.add(account);
    }
    await _saveRememberedAccounts(updated);
  }

  static GoogleAccountItem? _accountOrNull(Map e) {
    try {
      return GoogleAccountItem.fromJson(Map<String, dynamic>.from(e));
    } catch (_) {
      return null;
    }
  }

  Future<void> _saveRememberedAccounts(List<GoogleAccountItem> accounts) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = jsonEncode(accounts.map((a) => a.toJson()).toList());
      await prefs.setString(rememberedAccountsKey, encoded);
    } catch (e) {
      ErrorLog.note('SAVE REMEMBERED GOOGLE ACCOUNTS', e);
    }
  }

  Future<GoogleAuthResult> signInWithOfficialGoogle(
          {bool chooseAccount = false}) =>
      GoogleSignInFlow().signIn(
          connect: connectGoogleCalendar, chooseAccount: chooseAccount);

  static String authResultPage(
          {required bool ok, required String title, required String text}) =>
      GoogleSignInFlow.authResultPage(ok: ok, title: title, text: text);

  static String explainSignInError(Object e) =>
      GoogleSignInFlow.explainSignInError(e);

  static String oauthRandomToken(int bytes) =>
      GoogleSignInFlow.oauthRandomToken(bytes);

  static String pkceChallenge(String verifier) =>
      GoogleSignInFlow.pkceChallenge(verifier);

  Future<void> signOutOfficialGoogle() async {
    if (PhoneCalendarService.supported) {
      try {
        await GoogleMobileSignIn.signOut();
      } catch (e) {
        ErrorLog.note('GOOGLE SIGN OUT', e);
      }
    }
    await disconnectGoogleCalendar();
  }

  @visibleForTesting
  static String? refreshTokenAfterSignIn({
    required String? oldEmail,
    required String? oldRefreshToken,
    required String email,
    required String? newRefreshToken,
  }) {
    final fresh = newRefreshToken?.trim() ?? '';
    if (fresh.isNotEmpty) return fresh;
    final same = (oldEmail ?? '').trim().toLowerCase() ==
        email.trim().toLowerCase();
    return same ? oldRefreshToken : null;
  }

  Future<bool> connectGoogleCalendar({
    String? email,
    String? displayName,
    String? accessToken,
    String? refreshToken,
  }) async {
    final settingsService = SettingsService();
    String? targetEmail = email?.trim();

    if ((targetEmail == null || targetEmail.isEmpty) &&
        PhoneCalendarService.supported) {
      final googleCal = await findPrimaryGoogleCalendar();
      if (googleCal != null) {
        targetEmail = (googleCal.accountName ?? '').trim();
        if (targetEmail.isEmpty) targetEmail = googleCal.name.trim();
      }
    }

    final resolvedEmail = targetEmail?.trim() ?? '';
    if (resolvedEmail.isEmpty || !resolvedEmail.contains('@')) {
      if (kDebugMode) {
        debugPrint(
            '[CONNECT GOOGLE CALENDAR] Rejected invalid email (len=${resolvedEmail.length})');
      }
      return false;
    }

    var matchingCal =
        await findGoogleCalendar(targetAccountEmail: resolvedEmail);

    if (matchingCal == null && PhoneCalendarService.supported) {
      final created = await _gateway.createCalendar('Fiveam',
          colorHex: '#6366F1', accountName: resolvedEmail);
      if (created != null) {
        matchingCal =
            await findGoogleCalendar(targetAccountEmail: resolvedEmail);
      }
    }

    final before = settingsService.cachedSettings;
    final oldEmail = (before.googleCalendarEmail ?? '').trim().toLowerCase();
    if (oldEmail.isNotEmpty && oldEmail != resolvedEmail.toLowerCase()) {
      await _forgetAccountQueues();
      await ExternalCalendarService().forgetDone();
    }
    final updated = before.copyWith(
      calendarSyncTarget: 'google',
      googleCalendarConnected: true,
      googleCalendarSync: true,
      googleCalendarEmail: resolvedEmail,
      googleCalendarAccessToken: accessToken?.trim(),
      googleCalendarRefreshToken: refreshTokenAfterSignIn(
        oldEmail: before.googleCalendarEmail,
        oldRefreshToken: before.googleCalendarRefreshToken,
        email: resolvedEmail,
        newRefreshToken: refreshToken,
      ),
      googleCalendarId: matchingCal?.id ?? 'primary',
      selectedCalendarId: matchingCal?.id,
      selectedCalendarName: matchingCal?.name,
    );
    await settingsService.saveSettings(updated);
    final fresh = accessToken?.trim() ?? '';
    if (fresh.isNotEmpty) {
      GoogleTokenManager().markGood(fresh, const Duration(minutes: 45));
    }

    await rememberGoogleAccount(GoogleAccountItem(
      email: resolvedEmail,
      displayName: (displayName != null && displayName.trim().isNotEmpty)
          ? displayName.trim()
          : resolvedEmail.split('@').first,
      isDeviceAccount: true,
    ));

    return true;
  }

  Future<bool> connectDeviceCalendar() async {
    final settingsService = SettingsService();
    final hasPerm = await hasCalendarPermissions();
    if (!hasPerm) return false;
    final devCal = await findDeviceSystemCalendar();
    final updated = settingsService.cachedSettings.copyWith(
      calendarSyncTarget: 'device',
      googleCalendarSync: true,
      selectedCalendarId: devCal?.id,
      selectedCalendarName:
          devCal?.name ?? tr('Календар телефону', 'Phone calendar'),
    );
    await settingsService.saveSettings(updated);
    return true;
  }

  Future<void> setCalendarSyncTarget(String target) async {
    final settingsService = SettingsService();
    if (target == 'device') {
      await connectDeviceCalendar();
    } else if (target == 'none') {
      final updated = settingsService.cachedSettings.copyWith(
        calendarSyncTarget: 'none',
        googleCalendarSync: false,
      );
      await settingsService.saveSettings(updated);
    } else if (target == 'google') {
      final updated = settingsService.cachedSettings.copyWith(
        calendarSyncTarget: 'google',
        googleCalendarSync: true,
      );
      await settingsService.saveSettings(updated);
    }
  }

  Future<void> disconnectGoogleCalendar() async {
    final settingsService = SettingsService();
    final refresh = settingsService.cachedSettings.googleCalendarRefreshToken;
    if (refresh != null && refresh.isNotEmpty) {
      unawaited(GoogleTokenManager().revoke(refresh));
    }
    final updated = settingsService.cachedSettings.copyWith(
      calendarSyncTarget: 'none',
      googleCalendarConnected: false,
      googleCalendarSync: false,
      googleCalendarEmail: null,
      googleCalendarAccessToken: null,
      googleCalendarRefreshToken: null,
      googleCalendarId: 'primary',
      selectedCalendarId: null,
      selectedCalendarName: null,
    );
    await settingsService.saveSettings(updated);
    GoogleTokenManager().forgetGood();
    try {
      await _forgetAccountQueues();
    } catch (e, st) {
      ErrorLog.note('CALENDAR DISCONNECT', e, st);
    }
  }

  Future<void> _forgetAccountQueues() async {
    CalendarOutbox.shared.clear();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(pendingTagsKey);
  }

  Future<String?> getValidAccessToken({bool forceRefresh = false}) =>
      GoogleTokenManager().getValidAccessToken(forceRefresh: forceRefresh);

  Future<DeviceCalendarInfo?> findDeviceSystemCalendar() =>
      _phone.findDeviceSystemCalendar();

  Future<DeviceCalendarInfo?> findGoogleCalendar(
          {String? targetAccountEmail}) =>
      _phone.findGoogleCalendar(targetAccountEmail: targetAccountEmail);

  Future<DeviceCalendarInfo?> findActiveCalendar() =>
      _phone.findActiveCalendar();

  Future<DeviceCalendarInfo?> findPrimaryGoogleCalendar(
          {String? targetAccountEmail}) =>
      _phone.findPrimaryGoogleCalendar(
          targetAccountEmail: targetAccountEmail);

  static (DateTime, DateTime) _slotStartEnd(ScheduleSlotItem slot) {
    final startParts = slot.startTime.split(':');
    final endParts = slot.endTime.split(':');
    final startH = int.tryParse(startParts[0]) ?? 9;
    final startM =
        int.tryParse(startParts.length > 1 ? startParts[1] : '0') ?? 0;
    final endH = int.tryParse(endParts[0]) ?? (startH + 1);
    final endM = int.tryParse(endParts.length > 1 ? endParts[1] : '0') ?? 0;
    return slotTimes(slotDate(slot.logicalDate), startH, startM, endH, endM);
  }

  @visibleForTesting
  static Map<String, dynamic> slotPayload(
      ScheduleSlotItem slot, int leadMinutes) {
    final (start, end) = _slotStartEnd(slot);
    final overrides = <Map<String, dynamic>>[];
    if (slot.alarmEnabled) {
      if (leadMinutes > 0) {
        overrides.add({'method': 'popup', 'minutes': leadMinutes});
      }
      overrides.add({'method': 'popup', 'minutes': 0});
    }
    final note = (slot.description ?? '').trim();
    return {
      'summary': slot.title.trim(),
      'description': [
        if (note.isNotEmpty) note,
        if (slot.category.isNotEmpty) slot.category,
        'Fiveam Google Calendar Sync',
      ].join('\n'),
      'start': {'dateTime': toRfc3339(start)},
      'end': {'dateTime': toRfc3339(end)},
      'reminders': {
        'useDefault': false,
        'overrides': overrides,
      },
      'location': (slot.location ?? '').trim(),
      'attendees': [
        for (final g in slot.guests) {'email': g},
      ],
      'colorId': GoogleCalendarEventItem.googleColorIdFor(slot.colorId),
    };
  }

  @visibleForTesting
  static Map<String, dynamic> slotCreateOnly(ScheduleSlotItem slot) =>
      slot.addMeet
          ? {
              'conferenceData': {
                'createRequest': {
                  'requestId': 'fiveam-${slot.id}',
                  'conferenceSolutionKey': {'type': 'hangoutsMeet'},
                },
              },
            }
          : const {};

  Future<String?> createOrUpdateSlotEvent({
    required ScheduleSlotItem slot,
    int leadMinutes = 10,
    bool restore = false,
    Future<DeviceCalendarInfo?> Function()? phoneTarget,
  }) async {
    final settings = SettingsService().cachedSettings;
    if (!settings.googleCalendarSync || settings.calendarSyncTarget == 'none') {
      return null;
    }
    final isGoogle = settings.calendarSyncTarget == 'google';
    final oldId = slot.calendarEventId?.trim() ?? '';
    final oldIsGoogle = GoogleCalendarRest.isGoogleEventId(oldId);

    if (isGoogle) {
      final token = await getValidAccessToken();
      if (token != null && token.isNotEmpty) {
        final id = await GoogleCalendarRest().upsert(
          token: token,
          fixedId: restEventIdFor('slot', slot.id),
          knownId: oldIsGoogle ? oldId : null,
          payload: slotPayload(slot, leadMinutes),
          createOnly: slotCreateOnly(slot),
          restore: restore,
        );
        if (id != null &&
            oldId.isNotEmpty &&
            !oldIsGoogle &&
            PhoneCalendarService.supported) {
          try {
            await _deletePhoneCopy(oldId, slot.id, slot.logicalDate,
                title: slot.title);
          } catch (e) {
            ErrorLog.note('CALENDAR: Old phone copy not deleted', e);
          }
        }
        return id;
      }
      if (oldIsGoogle) return null;
    }

    if (!PhoneCalendarService.supported) return null;
    try {
      final target = await (phoneTarget ?? _slotPhoneTarget)();
      if (target == null) return null;

      final (start, end) = _slotStartEnd(slot);
      final note = (slot.description ?? '').trim();
      final place = (slot.location ?? '').trim();
      final description = StringBuffer();
      if (note.isNotEmpty) description.writeln(note);
      description
        ..writeln('${tr("Категорія", "Category")}: ${slot.category}')
        ..writeln('${tr("Час", "Time")}: ${slot.startTime} - ${slot.endTime}')
        ..writeln(
            isGoogle ? 'Fiveam Google Calendar Sync' : 'Fiveam Calendar Sync');
      final draft = DeviceEventDraft(
        calendarId: target.id,
        title: slot.title.trim(),
        description: description.toString(),
        location: place.isNotEmpty ? place : null,
        start: start,
        end: end,
        reminders: slot.alarmEnabled
            ? {if (leadMinutes > 0) leadMinutes, 0}.toList()
            : const [],
      );
      final old = await PhoneEventIds.shared.find(_gateway,
          slotId: slot.id,
          day: slot.logicalDate,
          synced: oldId,
          title: slot.title,
          start: start);
      if (!old.ok) return null;
      final id =
          await _gateway.saveEvent(draft, eventId: old.id, restore: restore);
      if (id != null) {
        await PhoneEventIds.shared.put(slot.id, id, slot.logicalDate);
      }
      return id;
    } on EventRemovedByUser {
      rethrow;
    } catch (e) {
      ErrorLog.note('CALENDAR SYNC SLOT', e);
      return null;
    }
  }

  Future<DeviceCalendarInfo?> _slotPhoneTarget() async {
    final settings = SettingsService().cachedSettings;
    final isGoogle = settings.calendarSyncTarget == 'google';
    if (!await hasCalendarPermissions()) {
      debugPrint('[CALENDAR] Permissions not granted for sync.');
      return null;
    }
    final target = isGoogle
        ? await findGoogleCalendar(targetAccountEmail: connectedEmail)
        : await findDeviceSystemCalendar();
    if (target == null) {
      debugPrint(
          '[CALENDAR] Target calendar not found for target mode: ${settings.calendarSyncTarget}');
      return null;
    }
    if (isGoogle && PhoneCalendarService.isSamsungCalendar(target)) {
      debugPrint('[CALENDAR] BLOCKED: Samsung calendar in Google mode.');
      return null;
    }
    return target;
  }

  @visibleForTesting
  static (DateTime, DateTime) slotTimes(
      DateTime day, int startH, int startM, int endH, int endM) {
    final shift = LogicalDateHelper.isBeforeDayStart(startH, startM) ? 1 : 0;
    final start =
        DateTime(day.year, day.month, day.day + shift, startH, startM);
    var end = DateTime(day.year, day.month, day.day + shift, endH, endM);
    if (!end.isAfter(start)) {
      end = (shift == 0 && LogicalDateHelper.isBeforeDayStart(endH, endM))
          ? DateTime(day.year, day.month, day.day + 1, endH, endM)
          : start.add(const Duration(minutes: 60));
    }
    return (start, end);
  }

  bool canDeleteEventId(String? calendarEventId) {
    final id = calendarEventId?.trim() ?? '';
    if (id.isEmpty) return false;
    if (GoogleCalendarRest.isGoogleEventId(id)) {
      final s = SettingsService().cachedSettings;
      return s.googleCalendarConnected && s.calendarSyncTarget == 'google';
    }
    return PhoneCalendarService.supported;
  }

  Future<bool> _deletePhoneCopy(String synced, String slotId, String day,
      {String? title}) async {
    final ids = PhoneEventIds.shared;
    final found = await ids.find(_gateway,
        slotId: slotId, day: day, synced: synced, title: title);
    if (!found.ok) return false;
    if (found.id case final id? when !await _gateway.deleteEvent(id)) {
      return false;
    }
    await ids.remove(slotId);
    return true;
  }

  Future<bool> deleteSlotEvent({
    required String? calendarEventId,
    required String slotId,
    required String day,
  }) async {
    final id = calendarEventId?.trim() ?? '';
    if (id.isEmpty) return false;
    if (GoogleCalendarRest.isGoogleEventId(id)) {
      final s = SettingsService().cachedSettings;
      if (s.googleCalendarConnected && s.calendarSyncTarget == 'google') {
        return GoogleCalendarRest().delete(id);
      }
      return false;
    }
    if (!PhoneCalendarService.supported) return false;
    try {
      if (!await hasCalendarPermissions()) return false;
      return await _deletePhoneCopy(id, slotId, day);
    } catch (e) {
      ErrorLog.note('GOOGLE CALENDAR DELETE', e);
      return false;
    }
  }

  Future<bool> deleteTaskEvent({
    required String eventId,
    required String slotId,
  }) async {
    if (!canDeleteEventId(eventId)) return false;
    if (GoogleCalendarRest.isGoogleEventId(eventId)) {
      return GoogleCalendarRest().delete(eventId);
    }
    try {
      if (!await hasCalendarPermissions()) return false;
      final ids = PhoneEventIds.shared;
      final found =
          await ids.findMade(_gateway, slotId: slotId, saved: eventId.trim());
      if (!found.ok) return false;
      if (found.id case final id? when !await _gateway.deleteEvent(id)) {
        return false;
      }
      await ids.remove(slotId);
      return true;
    } catch (e) {
      ErrorLog.note('TASK EVENT DELETE', e);
      return false;
    }
  }

  Future<Map<String, String>> syncDailySlots({
    required List<ScheduleSlotItem> slots,
    int leadMinutes = 10,
    bool Function(String slotId)? restores,
    void Function(ScheduleSlotItem slot)? onRemoved,
  }) async {
    if (!isSyncEnabled) return {};

    final idMap = <String, String>{};
    Future<DeviceCalendarInfo?>? target;
    Future<DeviceCalendarInfo?> sharedTarget() => target ??= _slotPhoneTarget();
    await runLimited(slots, 4, (slot) async {
      try {
        final eventId = await createOrUpdateSlotEvent(
            slot: slot,
            leadMinutes: leadMinutes,
            restore: restores?.call(slot.id) ?? false,
            phoneTarget: sharedTarget);
        if (eventId != null && eventId.isNotEmpty) {
          idMap[slot.id] = eventId;
        }
      } on EventRemovedByUser {
        onRemoved?.call(slot);
      }
    });
    return idMap;
  }

  Future<String?> syncExamEvent({
    required KpiExam exam,
    int leadMinutes = 10,
    String? calendarId,
    Map<String, String>? sharedIds,
  }) async {
    if (!PhoneCalendarService.supported) return null;
    try {
      var targetId = calendarId;
      if (targetId == null) {
        if (!await hasCalendarPermissions()) return null;
        targetId = (await findActiveCalendar())?.id;
      }
      if (targetId == null) return null;

      final (start, end) = _examTimes(exam);
      final draft = DeviceEventDraft(
        calendarId: targetId,
        title: _examTitle(exam),
        description: _examDescription(exam),
        location: exam.room,
        start: start,
        end: end,
        reminders: {if (leadMinutes > 0) leadMinutes, 0}.toList(),
      );

      final prefs = await SharedPreferences.getInstance();
      final ids = sharedIds ?? _examEventIdMap(prefs);
      var knownId = ids[exam.id];
      if (GoogleCalendarRest.isGoogleEventId(knownId)) knownId = null;
      if (knownId == null) {
        final same = await _gateway.events([targetId], start,
            start.add(const Duration(minutes: 1)));
        for (final ev in same ?? const <DeviceEventInfo>[]) {
          if (_isExamTitle(ev.title, exam) &&
              ev.start.isAtSameMomentAs(start)) {
            knownId = ev.id;
            break;
          }
        }
      }
      final newId = await _gateway.saveEvent(draft, eventId: knownId);
      if (newId != null) {
        ids[exam.id] = newId;
        if (sharedIds == null) {
          await prefs.setString(
              examEventIdsKey, jsonEncode(capExamEventIds(ids)));
        }
        return newId;
      }
    } catch (e) {
      ErrorLog.note('GOOGLE CALENDAR SYNC EXAM', e);
    }
    return null;
  }

  static const String examEventIdsKey = 'exam_calendar_event_ids_v1';

  Future<void> deleteExamEvent(String examId) => _deleteExamEvents([examId]);

  Future<void> deleteAllExamEvents() => _deleteExamEvents(null);

  Future<void> _deleteExamEvents(List<String>? examIds) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final ids = _examEventIdMap(prefs);
      final gone = [
        for (final e in ids.entries)
          if (examIds == null || examIds.contains(e.key)) e,
      ];
      if (gone.isEmpty) return;
      final phone =
          PhoneCalendarService.supported && await hasCalendarPermissions();
      for (final e in gone) {
        final ok = GoogleCalendarRest.isGoogleEventId(e.value)
            ? await GoogleCalendarRest().delete(e.value)
            : phone && await _gateway.deleteEvent(e.value);
        if (ok) ids.remove(e.key);
      }
      await prefs.setString(examEventIdsKey, jsonEncode(ids));
    } catch (e) {
      ErrorLog.note('DELETE EXAM EVENT', e);
    }
  }

  static const pendingTagsKey = 'google_pending_tag_deletes_v1';

  static const pendingPhoneKey = 'phone_pending_habit_deletes_v1';

  Future<bool> _deletePhoneHabitEvents(String habitId) async {
    final prefs = await SharedPreferences.getInstance();
    final ids = _idMap(prefs, habitEventIdsKey);
    final mine = [
      for (final k in ids.keys)
        if (k.lastIndexOf('_') == habitId.length && k.startsWith(habitId)) k,
    ];
    if (mine.isEmpty) return true;
    if (PhoneCalendarService.supported) {
      if (!await hasCalendarPermissions()) return false;
      for (final k in mine) {
        if (await _gateway.deleteEvent(ids[k]!)) ids.remove(k);
      }
    } else {
      mine.forEach(ids.remove);
    }
    await prefs.setString(
        habitEventIdsKey, jsonEncode(pruneHabitEventIds(ids)));
    return !mine.any(ids.containsKey);
  }

  Future<void> _retryPhoneDeletes() async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(pendingPhoneKey) ?? const <String>[];
    if (list.isEmpty) return;
    final done = {
      for (final id in list)
        if (await _deletePhoneHabitEvents(id)) id,
    };
    final now = prefs.getStringList(pendingPhoneKey) ?? const <String>[];
    await prefs.setStringList(
        pendingPhoneKey, [for (final id in now) if (!done.contains(id)) id]);
  }

  Future<void> _addPendingTag(String tag) async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(pendingTagsKey) ?? <String>[];
    if (!list.contains(tag)) {
      await prefs.setStringList(pendingTagsKey, [...list, tag]);
    }
  }

  Future<void> retryPendingTagDeletes() async {
    try {
      await _retryPhoneDeletes();
      final settings = SettingsService().cachedSettings;
      if (!settings.googleCalendarSync ||
          settings.calendarSyncTarget != 'google' ||
          !isConnected) {
        return;
      }
      final prefs = await SharedPreferences.getInstance();
      final list = prefs.getStringList(pendingTagsKey) ?? const <String>[];
      if (list.isEmpty) return;
      final done = <String>{};
      for (final tag in list) {
        if (await GoogleCalendarRest().deleteTagged(tag) >= 0) done.add(tag);
      }
      final now = prefs.getStringList(pendingTagsKey) ?? const <String>[];
      await prefs.setStringList(
          pendingTagsKey, [for (final t in now) if (!done.contains(t)) t]);
    } catch (e) {
      ErrorLog.note('DELETE HABIT EVENTS RETRY', e);
    }
  }

  Future<void> deleteHabitEvents(String habitId) async {
    try {
      final settings = SettingsService().cachedSettings;
      if (settings.googleCalendarSync &&
          settings.calendarSyncTarget == 'google' &&
          isConnected) {
        if (await GoogleCalendarRest().deleteTagged('habit:$habitId') < 0) {
          await _addPendingTag('habit:$habitId');
        }
      }
      if (!await _deletePhoneHabitEvents(habitId)) {
        final prefs = await SharedPreferences.getInstance();
        final list = prefs.getStringList(pendingPhoneKey) ?? const <String>[];
        if (!list.contains(habitId)) {
          await prefs.setStringList(pendingPhoneKey, [...list, habitId]);
        }
      }
    } catch (e) {
      ErrorLog.note('DELETE HABIT EVENTS', e);
    }
  }

  @visibleForTesting
  static String restEventIdFor(String kind, String id) =>
      sha256.convert(utf8.encode('fiveam_${kind}_$id')).toString();

  static const String habitEventIdsKey = 'habit_calendar_event_ids_v1';

  @visibleForTesting
  static DateTime slotDate(String key) {
    final p = key.split('-');
    if (p.length == 3) {
      final y = int.tryParse(p[0]), m = int.tryParse(p[1]), d = int.tryParse(p[2]);
      if (y != null && m != null && d != null) return DateTime(y, m, d);
    }
    return LogicalDateHelper.currentLogicalDate();
  }

  Map<String, String> _examEventIdMap(SharedPreferences prefs) =>
      _idMap(prefs, examEventIdsKey);

  Map<String, String> _idMap(SharedPreferences prefs, String storeKey) {
    try {
      final raw = prefs.getString(storeKey);
      if (raw == null) return {};
      return (jsonDecode(raw) as Map<String, dynamic>)
          .map((k, v) => MapEntry(k, v.toString()));
    } catch (_) {
      return {};
    }
  }

  Future<int> syncAllExams({
    required List<KpiExam> exams,
    int leadMinutes = 10,
  }) async {
    if (exams.isEmpty) return 0;
    final inGoogle = await _syncExamsRest(exams, leadMinutes);
    if (inGoogle > 0 || !PhoneCalendarService.supported) return inGoogle;
    if (!await hasCalendarPermissions()) return 0;
    final calendarId = (await findActiveCalendar())?.id;
    if (calendarId == null) return 0;
    int synced = 0;
    final prefs = await SharedPreferences.getInstance();
    final ids = _examEventIdMap(prefs);
    await runLimited(exams, 4, (exam) async {
      final id = await syncExamEvent(
          exam: exam,
          leadMinutes: leadMinutes,
          calendarId: calendarId,
          sharedIds: ids);
      if (id != null) synced++;
    });
    await prefs.setString(
        examEventIdsKey, jsonEncode(capExamEventIds(ids)));
    return synced;
  }

  Future<int> _syncExamsRest(List<KpiExam> exams, int leadMinutes) async {
    final settings = SettingsService().cachedSettings;
    if (!settings.googleCalendarSync ||
        settings.calendarSyncTarget != 'google') {
      return 0;
    }
    final token = await getValidAccessToken();
    if (token == null || token.isEmpty) return 0;
    final prefs = await SharedPreferences.getInstance();
    final ids = _examEventIdMap(prefs);
    var synced = 0;
    await runLimited(exams, 4, (exam) async {
      final (start, end) = _examTimes(exam);
      final oldId = ids[exam.id];
      final onPhone =
          oldId != null && !GoogleCalendarRest.isGoogleEventId(oldId);
      final found = onPhone || oldId == null
          ? await GoogleCalendarRest().findAt(
              token: token,
              start: start,
              mine: (title) => _isExamTitle(title, exam),
            )
          : null;
      final knownId = onPhone ? found : oldId ?? found;
      final id = await GoogleCalendarRest().upsert(
        token: token,
        fixedId: restEventIdFor('exam', exam.id),
        knownId: knownId,
        payload: {
          'summary': _examTitle(exam),
          'description': _examDescription(exam),
          'location': exam.room ?? '',
          'start': {'dateTime': toRfc3339(start)},
          'end': {'dateTime': toRfc3339(end)},
          'reminders': {
            'useDefault': false,
            'overrides': [
              for (final m in {if (leadMinutes > 0) leadMinutes, 0})
                {'method': 'popup', 'minutes': m},
            ],
          },
        },
      );
      if (id == null) return;
      if (onPhone &&
          found == null &&
          PhoneCalendarService.supported &&
          await hasCalendarPermissions()) {
        await _gateway.deleteEvent(oldId);
      }
      ids[exam.id] = id;
      synced++;
    });
    await prefs.setString(examEventIdsKey, jsonEncode(capExamEventIds(ids)));
    return synced;
  }

  static String _examTitle(KpiExam exam) =>
      '${_examType(exam.type)}: ${exam.subject}';

  static String _examType(String type) {
    final t = type.toLowerCase();
    if (t.contains('конс') || t.contains('consult')) {
      return tr('Консультація', 'Consultation');
    }
    if (t.contains('залік') || t.contains('credit')) {
      return tr('Залік', 'Credit test');
    }
    if (t.contains('іспит') || t.contains('екзам') || t.contains('exam')) {
      return tr('Екзамен', 'Exam');
    }
    return type;
  }

  static bool _isExamTitle(String title, KpiExam exam) => RegExp(
        '^(?:🎓 )?(?:Екзамен|Іспит|Залік|Консультація|Exam|Credit test|'
        'Consultation|${RegExp.escape(exam.type)}): '
        '${RegExp.escape(exam.subject)}\$',
        unicode: true,
      ).hasMatch(title.trim());

  static (DateTime, DateTime) _examTimes(KpiExam exam) {
    final parts = (exam.time ?? '10:00').split(':');
    final hour = int.tryParse(parts[0]) ?? 10;
    final minute = parts.length > 1 ? (int.tryParse(parts[1]) ?? 0) : 0;
    final start = DateTime(
        exam.date.year, exam.date.month, exam.date.day, hour, minute);
    return (start, start.add(const Duration(hours: 2)));
  }

  static String _examDescription(KpiExam exam) => [
        '${_examType(exam.type)}: ${exam.subject}',
        if ((exam.lecturerName ?? '').isNotEmpty)
          '${tr('Викладач', 'Lecturer')}: ${exam.lecturerName}',
        if ((exam.room ?? '').isNotEmpty)
          '${tr('Аудиторія', 'Room')}: ${exam.room}',
        if ((exam.zoomUrl ?? '').isNotEmpty)
          '${tr('Посилання', 'Link')}: ${exam.zoomUrl}',
      ].join('\n');

  @visibleForTesting
  static Map<String, String> capExamEventIds(
    Map<String, String> ids, {
    int maxEntries = 100,
  }) {
    if (ids.length <= maxEntries) return Map<String, String>.from(ids);
    final keys = ids.keys.skip(ids.length - maxEntries);
    return {for (final k in keys) k: ids[k]!};
  }

  @visibleForTesting
  static Map<String, String> pruneHabitEventIds(
    Map<String, String> ids, {
    DateTime? now,
  }) {
    final cutoff = LogicalDateHelper.addDays(
      now ?? LogicalDateHelper.currentLogicalDate(),
      -90,
    );
    final out = <String, String>{};
    for (final e in ids.entries) {
      final idx = e.key.lastIndexOf('_');
      final datePart = idx >= 0 ? e.key.substring(idx + 1) : '';
      final parsed = LogicalDateHelper.parseStrict(datePart);
      if (parsed == null || !parsed.isBefore(cutoff)) {
        out[e.key] = e.value;
      }
    }
    return out;
  }

  @visibleForTesting
  static (DateTime, DateTime) habitTimes(DateTime day, int h, int m) {
    final shift = LogicalDateHelper.isBeforeDayStart(h, m) ? 1 : 0;
    final start = DateTime(day.year, day.month, day.day + shift, h, m);
    return (start, start.add(const Duration(minutes: 30)));
  }

  Future<String?> createHabitEvent({
    required StoredHabit habit,
    DateTime? date,
    String? time,
  }) async {
    final settings = SettingsService().cachedSettings;
    if (!settings.googleCalendarSync || settings.calendarSyncTarget == 'none') {
      return null;
    }
    final eventDate = date ?? LogicalDateHelper.currentLogicalDate();
    final parts = (time ?? '09:00').split(':');
    final h = int.tryParse(parts[0]) ?? 9;
    final m = int.tryParse(parts.length > 1 ? parts[1] : '0') ?? 0;
    final (start, end) = habitTimes(eventDate, h, m);

    final isGoogle = settings.calendarSyncTarget == 'google';
    final eventTitle = habit.title.trim();
    final key = '${habit.id}_${LogicalDateHelper.formatKey(eventDate)}';
    final category = habit.category.isNotEmpty
        ? '${tr('Категорія', 'Category')}: ${habit.category}'
        : null;

    if (isGoogle) {
      final token = await getValidAccessToken();
      if (token != null && token.isNotEmpty) {
        final id = await GoogleCalendarRest().upsert(
          token: token,
          fixedId: restEventIdFor('habit', key),
          payload: {
            'summary': eventTitle,
            'description': [?category, 'Fiveam Habit Tracker'].join('\n'),
            'extendedProperties': GoogleCalendarRest.tagFor('habit:${habit.id}'),
            'start': {'dateTime': toRfc3339(start)},
            'end': {'dateTime': toRfc3339(end)},
            'reminders': {
              'useDefault': false,
              'overrides': [
                {'method': 'popup', 'minutes': 10},
                {'method': 'popup', 'minutes': 0},
              ],
            },
          },
        );
        if (id != null && PhoneCalendarService.supported) {
          try {
            final prefs = await SharedPreferences.getInstance();
            final old = _idMap(prefs, habitEventIdsKey)[key];
            if (old != null && await _gateway.deleteEvent(old)) {
              final latest = _idMap(prefs, habitEventIdsKey)..remove(key);
              await prefs.setString(habitEventIdsKey, jsonEncode(latest));
            }
          } catch (e) {
            ErrorLog.note('CALENDAR: Old habit copy not deleted', e);
          }
        }
        return id;
      }
    }

    if (!PhoneCalendarService.supported) return null;
    try {
      if (!await hasCalendarPermissions()) return null;
      final cal = isGoogle
          ? await findGoogleCalendar(targetAccountEmail: connectedEmail)
          : await findDeviceSystemCalendar();
      if (cal == null) return null;
      final draft = DeviceEventDraft(
        calendarId: cal.id,
        title: eventTitle,
        description: category,
        start: start,
        end: end,
        reminders: const [10, 0],
      );
      final prefs = await SharedPreferences.getInstance();
      final ids = _idMap(prefs, habitEventIdsKey);
      final newId = await _gateway.saveEvent(draft, eventId: ids[key]);
      if (newId != null) {
        final latest = _idMap(prefs, habitEventIdsKey);
        latest[key] = newId;
        await prefs.setString(
            habitEventIdsKey, jsonEncode(pruneHabitEventIds(latest)));
        return newId;
      }
    } catch (e) {
      ErrorLog.note('CREATE HABIT EVENT DEVICE CAL', e);
    }
    return null;
  }
}
