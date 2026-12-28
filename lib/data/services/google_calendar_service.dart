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
import 'phone_event_ids.dart';
import '../../core/utils/error_log.dart';

export 'device_calendar_gateway.dart' show DeviceCalendarInfo;
export 'google_sign_in_flow.dart' show GoogleAuthResult;

/// Writes plan items, exams and habits to the calendar and joins the parts:
/// [GoogleSignInFlow], [GoogleTokenManager], [GoogleCalendarRest],
/// [PhoneCalendarService], [DeviceCalendarGateway].
class GoogleCalendarService {
  static final GoogleCalendarService _instance =
      GoogleCalendarService._internal();
  factory GoogleCalendarService() => _instance;
  GoogleCalendarService._internal();

  PhoneCalendarService get _phone => PhoneCalendarService();
  DeviceCalendarGateway get _gateway => DeviceCalendarGateway.instance;

  /// Whether Google Calendar synchronization is enabled by the user
  /// On only with a target chosen: a fresh install has the switch on and
  /// the target "none".
  bool get isSyncEnabled =>
      SettingsService().cachedSettings.isCalendarSyncEnabled;

  /// Whether a Google Calendar account is connected
  bool get isConnected =>
      SettingsService().cachedSettings.googleCalendarConnected;

  /// User's connected Google account email
  String? get connectedEmail =>
      SettingsService().cachedSettings.googleCalendarEmail;

  /// Check / request calendar permissions on Android / iOS
  Future<bool> hasCalendarPermissions() => _phone.hasCalendarPermissions();

  static const String rememberedAccountsKey =
      'remembered_google_accounts_list';

  /// Loads cached remembered Google accounts from SharedPreferences.
  /// If empty, includes currently connected user account (if any), otherwise returns empty list.
  Future<List<GoogleAccountItem>> getRememberedGoogleAccounts() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(rememberedAccountsKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        // One bad entry is skipped; it no longer empties the whole list.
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

  /// Adds or updates an account in the remembered list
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

  /// Google sign-in (account chooser, web popup or desktop browser). A
  /// success connects the account.
  Future<GoogleAuthResult> signInWithOfficialGoogle(
          {bool chooseAccount = false}) =>
      GoogleSignInFlow().signIn(
          connect: connectGoogleCalendar, chooseAccount: chooseAccount);

  /// The page the browser shows after desktop sign-in. Also used by the
  /// cloud sign-in (CloudAuthService).
  static String authResultPage(
          {required bool ok, required String title, required String text}) =>
      GoogleSignInFlow.authResultPage(ok: ok, title: title, text: text);

  /// Turns raw Google sign-in errors into a reason the user can act on.
  static String explainSignInError(Object e) =>
      GoogleSignInFlow.explainSignInError(e);

  /// URL-safe random string from a secure source (OAuth state, PKCE).
  static String oauthRandomToken(int bytes) =>
      GoogleSignInFlow.oauthRandomToken(bytes);

  /// PKCE S256 challenge for [verifier] (RFC 7636).
  static String pkceChallenge(String verifier) =>
      GoogleSignInFlow.pkceChallenge(verifier);

  /// Disconnect and sign out from Google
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

  /// The refresh token to store after a sign-in of [email]. Google does not
  /// always send one: then the saved token of the same account stays.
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

  /// Connect Google Calendar account and bind to the specific device calendar
  Future<bool> connectGoogleCalendar({
    String? email,
    String? displayName,
    String? accessToken,
    String? refreshToken,
  }) async {
    final settingsService = SettingsService();
    String? targetEmail = email?.trim();

    // On mobile: attempt to discover device Google Calendar account if email not explicitly supplied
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
      debugPrint(
          '[CONNECT GOOGLE CALENDAR] Rejected invalid email: "$resolvedEmail"');
      return false;
    }

    // Discover the exact matching Google calendar (do not route via target=='device').
    var matchingCal =
        await findGoogleCalendar(targetAccountEmail: resolvedEmail);

    // If on mobile and no matching calendar exists yet, attempt to create a Fiveam calendar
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
    // Just issued by Google: no test request needed for a while.
    final fresh = accessToken?.trim() ?? '';
    if (fresh.isNotEmpty) {
      GoogleTokenManager().markGood(fresh, const Duration(minutes: 45));
    }

    // Save to remembered accounts list
    await rememberGoogleAccount(GoogleAccountItem(
      email: resolvedEmail,
      displayName: (displayName != null && displayName.trim().isNotEmpty)
          ? displayName.trim()
          : resolvedEmail.split('@').first,
      isDeviceAccount: true,
    ));

    return true;
  }

  /// Connects to the local device / Samsung calendar in 1 click (NO email required!).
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

  /// Sets calendar sync target explicitly: 'device', 'google', or 'none'.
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

  /// Disconnect Google Calendar
  Future<void> disconnectGoogleCalendar() async {
    final settingsService = SettingsService();
    // Only the desktop token is revoked: Android and web share the Google
    // sign-in, so that would end the cloud account's grant too.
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
    } catch (_) {}
  }

  /// Changes that wait for the old account must not reach the next one.
  Future<void> _forgetAccountQueues() async {
    CalendarOutbox.shared.clear();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(pendingTagsKey);
  }

  /// A valid Google Calendar access token (see [GoogleTokenManager]).
  Future<String?> getValidAccessToken({bool forceRefresh = false}) =>
      GoogleTokenManager().getValidAccessToken(forceRefresh: forceRefresh);

  /// The local phone / Samsung calendar.
  Future<DeviceCalendarInfo?> findDeviceSystemCalendar() =>
      _phone.findDeviceSystemCalendar();

  /// STRICTLY a Google calendar on the phone, never a Samsung one.
  Future<DeviceCalendarInfo?> findGoogleCalendar(
          {String? targetAccountEmail}) =>
      _phone.findGoogleCalendar(targetAccountEmail: targetAccountEmail);

  /// The calendar of the target chosen in Settings.
  Future<DeviceCalendarInfo?> findActiveCalendar() =>
      _phone.findActiveCalendar();

  /// The phone Google calendar (the phone calendar in 'device' mode).
  Future<DeviceCalendarInfo?> findPrimaryGoogleCalendar(
          {String? targetAccountEmail}) =>
      _phone.findPrimaryGoogleCalendar(
          targetAccountEmail: targetAccountEmail);

  /// Start and end of a plan item (see [slotTimes]).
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

  /// The Google event body of a plan item. Every field the app edits is
  /// sent, also when empty: an update (PATCH) then clears a location,
  /// guests or a colour the user removed.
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
      // The user's text first; the marker tells Fiveam's own events apart.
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
      // Extra app colours go as the nearest Google colour; null clears.
      'colorId': GoogleCalendarEventItem.googleColorIdFor(slot.colorId),
    };
  }

  /// Sent only when the event is made: a Meet link is made once.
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
          // The phone copy made earlier without a token: Google has the
          // item now, so the copy goes.
          try {
            await _deletePhoneCopy(oldId, slot.id, slot.logicalDate,
                title: slot.title);
          } catch (e) {
            ErrorLog.note('CALENDAR: Old phone copy not deleted', e);
          }
        }
        return id;
      }
      // The event is on Google already: the phone cannot update it, and a
      // new phone event would be a second one.
      if (oldIsGoogle) return null;
    }

    if (!PhoneCalendarService.supported) return null;
    try {
      final target = await (phoneTarget ?? _slotPhoneTarget)();
      if (target == null) return null;

      final (start, end) = _slotStartEnd(slot);
      // The user's text first, as in the Google payload (slotPayload).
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
        // Null clears the place when the user removed it.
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

  /// The phone calendar a slot is written to: permission, calendar for the
  /// sync target, and the Samsung guard. Null (with a log) when none fits.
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
    // Hard check: never write to a Samsung calendar in Google mode.
    if (isGoogle && PhoneCalendarService.isSamsungCalendar(target)) {
      debugPrint('[CALENDAR] BLOCKED: Samsung calendar in Google mode.');
      return null;
    }
    return target;
  }

  /// Real start and end of a plan item on logical day [day]: 01:30 is the next
  /// calendar day, 23:00-01:00 ends there. A wrong end gives one hour.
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

  /// True if [calendarEventId] can ever be deleted under the current target and platform.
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

  /// Deletes a slot event: a Google event over REST (Google mode only), a
  /// phone event (a number) in the phone calendar. True also when this phone
  /// has no event of the item.
  Future<bool> deleteSlotEvent({
    required String? calendarEventId,
    required String slotId,
    required String day,
  }) async {
    final id = calendarEventId?.trim() ?? '';
    if (id.isEmpty) return false;
    if (GoogleCalendarRest.isGoogleEventId(id)) {
      final s = SettingsService().cachedSettings;
      // Connected is enough: the token manager gets a token (refresh or
      // silent sign-in) also when none is stored yet.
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
    // The phone calendar is looked up once, and only when a slot needs it
    // (Google REST slots do not).
    Future<DeviceCalendarInfo?>? target;
    Future<DeviceCalendarInfo?> sharedTarget() => target ??= _slotPhoneTarget();
    // A few at a time: much faster than one by one, and Google does not
    // rate-limit it.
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

  /// Writes an exam to the phone calendar. [sharedIds]: the id map of a batch,
  /// so parallel exams do not overwrite each other's ids.
  Future<String?> syncExamEvent({
    required KpiExam exam,
    int leadMinutes = 10,
    String? calendarId,
    Map<String, String>? sharedIds,
  }) async {
    if (!PhoneCalendarService.supported) return null;
    try {
      // [calendarId] given: the caller checked access and found the
      // calendar once for many exams.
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

      // The event made before (kept per exam) is updated, not added again.
      // When the user deleted it, a new one is made.
      final prefs = await SharedPreferences.getInstance();
      final ids = sharedIds ?? _examEventIdMap(prefs);
      // No id here (another device, or a reinstall): an event with the same
      // title and start in this calendar is the one made before. It is
      // updated instead of adding a second copy.
      var knownId = ids[exam.id];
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
              _examEventIdsKey, jsonEncode(capExamEventIds(ids)));
        }
        return newId;
      }
    } catch (e) {
      ErrorLog.note('GOOGLE CALENDAR SYNC EXAM', e);
    }
    return null;
  }

  static const String _examEventIdsKey = 'exam_calendar_event_ids_v1';

  /// Removes the calendar event of a deleted exam (phone calendar).
  Future<void> deleteExamEvent(String examId) => _deleteExamEvents([examId]);

  /// Removes the events of every exam sent to the calendar (the KPI group was
  /// changed or cleared).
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
        // A failed delete keeps its id: the next try finds the event.
        final ok = GoogleCalendarRest.isGoogleEventId(e.value)
            ? await GoogleCalendarRest().delete(e.value)
            : phone && await _gateway.deleteEvent(e.value);
        if (ok) ids.remove(e.key);
      }
      await prefs.setString(_examEventIdsKey, jsonEncode(ids));
    } catch (e) {
      ErrorLog.note('DELETE EXAM EVENT', e);
    }
  }

  static const pendingTagsKey = 'google_pending_tag_deletes_v1';

  /// Deleted habits whose phone events are still in the calendar (no access
  /// to it at that time).
  static const _pendingPhoneKey = 'phone_pending_habit_deletes_v1';

  /// True when no phone event of [habitId] is left.
  Future<bool> _deletePhoneHabitEvents(String habitId) async {
    final prefs = await SharedPreferences.getInstance();
    final ids = _idMap(prefs, _habitEventIdsKey);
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
      // No phone calendar here: forget the ids, they cannot be used.
      mine.forEach(ids.remove);
    }
    await prefs.setString(
        _habitEventIdsKey, jsonEncode(pruneHabitEventIds(ids)));
    return !mine.any(ids.containsKey);
  }

  /// Tries again the phone deletes that had no calendar access (app start).
  Future<void> _retryPhoneDeletes() async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_pendingPhoneKey) ?? const <String>[];
    if (list.isEmpty) return;
    final done = {
      for (final id in list)
        if (await _deletePhoneHabitEvents(id)) id,
    };
    final now = prefs.getStringList(_pendingPhoneKey) ?? const <String>[];
    await prefs.setStringList(
        _pendingPhoneKey, [for (final id in now) if (!done.contains(id)) id]);
  }

  Future<void> _addPendingTag(String tag) async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(pendingTagsKey) ?? <String>[];
    if (!list.contains(tag)) {
      await prefs.setStringList(pendingTagsKey, [...list, tag]);
    }
  }

  /// Tries again the Google deletes of habit events that failed (app start).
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
      // Read again: a tag added during the deletes must stay in the list.
      final now = prefs.getStringList(pendingTagsKey) ?? const <String>[];
      await prefs.setStringList(
          pendingTagsKey, [for (final t in now) if (!done.contains(t)) t]);
    } catch (e) {
      ErrorLog.note('DELETE HABIT EVENTS RETRY', e);
    }
  }

  /// Removes every calendar event of a deleted habit: Google events by
  /// their tag (made on any device), phone events by the saved ids.
  Future<void> deleteHabitEvents(String habitId) async {
    try {
      final settings = SettingsService().cachedSettings;
      if (settings.googleCalendarSync &&
          settings.calendarSyncTarget == 'google' &&
          isConnected) {
        // Failed (no network, Google busy): kept and tried again later, or
        // the habit's events stayed in Google for good.
        if (await GoogleCalendarRest().deleteTagged('habit:$habitId') < 0) {
          await _addPendingTag('habit:$habitId');
        }
      }
      if (!await _deletePhoneHabitEvents(habitId)) {
        final prefs = await SharedPreferences.getInstance();
        final list = prefs.getStringList(_pendingPhoneKey) ?? const <String>[];
        if (!list.contains(habitId)) {
          await prefs.setStringList(_pendingPhoneKey, [...list, habitId]);
        }
      }
    } catch (e) {
      ErrorLog.note('DELETE HABIT EVENTS', e);
    }
  }

  /// Fixed Google event id for an app item. Google allows a-v and 0-9
  /// (base32hex), 5 to 1024 characters; sha256 hex fits.
  @visibleForTesting
  static String restEventIdFor(String kind, String id) =>
      sha256.convert(utf8.encode('fiveam_${kind}_$id')).toString();

  static const String _habitEventIdsKey = 'habit_calendar_event_ids_v1';

  /// The day of a plan item ("yyyy-MM-dd"). Empty or broken text gives the
  /// current logical day (05:00 start), never the calendar day.
  @visibleForTesting
  static DateTime slotDate(String key) {
    final p = key.split('-');
    if (p.length == 3) {
      final y = int.tryParse(p[0]), m = int.tryParse(p[1]), d = int.tryParse(p[2]);
      if (y != null && m != null && d != null) return DateTime(y, m, d);
    }
    return LogicalDateHelper.currentLogicalDate();
  }

  /// Exam id -> device calendar event id, from the last sync.
  Map<String, String> _examEventIdMap(SharedPreferences prefs) =>
      _idMap(prefs, _examEventIdsKey);

  /// A stored "app item -> calendar event id" map.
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

  /// Syncs all exams in a session to Google Calendar.
  Future<int> syncAllExams({
    required List<KpiExam> exams,
    int leadMinutes = 10,
  }) async {
    if (exams.isEmpty) return 0;
    if (!PhoneCalendarService.supported) {
      return _syncExamsRest(exams, leadMinutes);
    }
    // Access and the calendar once, not once per exam.
    if (!await hasCalendarPermissions()) return 0;
    final calendarId = (await findActiveCalendar())?.id;
    if (calendarId == null) return 0;
    int synced = 0;
    // One map for the whole batch: read once, saved once at the end.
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
        _examEventIdsKey, jsonEncode(capExamEventIds(ids)));
    return synced;
  }

  /// Exams into Google Calendar over the network (Windows, web).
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
      // No id here: the phone may have made this event already.
      final knownId = ids[exam.id] ??
          await GoogleCalendarRest().findAt(
            token: token,
            start: start,
            mine: (title) => _isExamTitle(title, exam),
          );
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
      ids[exam.id] = id;
      synced++;
    });
    await prefs.setString(_examEventIdsKey, jsonEncode(capExamEventIds(ids)));
    return synced;
  }

  static String _examTitle(KpiExam exam) =>
      '${_examType(exam.type)}: ${exam.subject}';

  /// The stored type is Ukrainian: shown in the app language.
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

  /// A title this app gave to [exam]: in any language, also the older one
  /// with an emoji.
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

  /// Caps the stored exam calendar event ID map to the newest [maxEntries]
  /// so SharedPreferences never grows without bound over years of semesters.
  @visibleForTesting
  static Map<String, String> capExamEventIds(
    Map<String, String> ids, {
    int maxEntries = 100,
  }) {
    if (ids.length <= maxEntries) return Map<String, String>.from(ids);
    final keys = ids.keys.skip(ids.length - maxEntries);
    return {for (final k in keys) k: ids[k]!};
  }

  /// Drops habit calendar event ID entries older than 90 days so
  /// SharedPreferences does not accumulate thousands of past day keys.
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

  /// Start and end of a habit event at [h]:[m] on logical day [day]. The
  /// logical day starts at 05:00, so a habit at 01:30 is on the next
  /// calendar day. A habit event lasts 30 minutes.
  @visibleForTesting
  static (DateTime, DateTime) habitTimes(DateTime day, int h, int m) {
    final shift = LogicalDateHelper.isBeforeDayStart(h, m) ? 1 : 0;
    final start = DateTime(day.year, day.month, day.day + shift, h, m);
    return (start, start.add(const Duration(minutes: 30)));
  }

  /// Creates a calendar event directly from a habit item in Google Calendar.
  /// Does NOT prepend [План] or any prefix — uses exact habit title.
  /// One event per habit and logical day: a second tap updates it.
  Future<String?> createHabitEvent({
    required StoredHabit habit,
    DateTime? date,
    String? time,
  }) async {
    final settings = SettingsService().cachedSettings;
    if (!settings.googleCalendarSync || settings.calendarSyncTarget == 'none') {
      return null;
    }
    // The logical day (05:00 start): at 02:00 the event goes on "today".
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

    // 1. Google REST. A failed attempt makes no phone copy (see
    // createOrUpdateSlotEvent).
    if (isGoogle) {
      final token = await getValidAccessToken();
      if (token != null && token.isNotEmpty) {
        final id = await GoogleCalendarRest().upsert(
          token: token,
          fixedId: restEventIdFor('habit', key),
          payload: {
            'summary': eventTitle,
            'description': [?category, 'Fiveam Habit Tracker'].join('\n'),
            // Found by this tag when the habit is deleted, on any device.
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
          // The phone copy made earlier without a token goes.
          try {
            final prefs = await SharedPreferences.getInstance();
            final old = _idMap(prefs, _habitEventIdsKey)[key];
            if (old != null && await _gateway.deleteEvent(old)) {
              final latest = _idMap(prefs, _habitEventIdsKey)..remove(key);
              await prefs.setString(_habitEventIdsKey, jsonEncode(latest));
            }
          } catch (e) {
            ErrorLog.note('CALENDAR: Old habit copy not deleted', e);
          }
        }
        return id;
      }
    }

    // 2. Phone calendar.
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
      // The event made before for this habit and day is updated; one the
      // user deleted is made again.
      final prefs = await SharedPreferences.getInstance();
      final ids = _idMap(prefs, _habitEventIdsKey);
      final newId = await _gateway.saveEvent(draft, eventId: ids[key]);
      if (newId != null) {
        // Read again: a delete during the save above changed the map, and
        // writing the old copy back would bring its ids back.
        final latest = _idMap(prefs, _habitEventIdsKey);
        latest[key] = newId;
        await prefs.setString(
            _habitEventIdsKey, jsonEncode(pruneHabitEventIds(latest)));
        return newId;
      }
    } catch (e) {
      ErrorLog.note('CREATE HABIT EVENT DEVICE CAL', e);
    }
    return null;
  }
}
