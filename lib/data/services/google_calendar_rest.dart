import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../core/utils/run_limited.dart';
import 'google_token_manager.dart';
import '../../core/utils/error_log.dart';

/// Writes app items (plan items, habits) to the primary Google Calendar
/// over the REST API. Tokens come from [GoogleTokenManager].
class GoogleCalendarRest {
  static GoogleCalendarRest _instance = GoogleCalendarRest._internal();
  factory GoogleCalendarRest() => _instance;
  GoogleCalendarRest._internal({http.Client? client})
      : _http = client ?? http.Client();

  /// Tests: requests go to [client]; tokens come from [token].
  @visibleForTesting
  static void useClientForTest(http.Client client,
      {Future<String?> Function(bool forceRefresh)? token}) {
    _instance = GoogleCalendarRest._internal(client: client)
      .._tokenForTest = token;
  }

  @visibleForTesting
  static void resetForTest() => _instance = GoogleCalendarRest._internal();

  final http.Client _http;
  Future<String?> Function(bool forceRefresh)? _tokenForTest;

  static const String eventsBase =
      'https://www.googleapis.com/calendar/v3/calendars';
  static const Duration _timeout = Duration(seconds: 12);

  static void _log(String message) {
    if (kDebugMode) debugPrint(message);
  }

  /// [rejected]: the bearer that got a 401 (see getValidAccessToken).
  Future<String?> _token({bool forceRefresh = false, String? rejected}) {
    final t = _tokenForTest;
    if (t != null) return t(forceRefresh);
    return GoogleTokenManager()
        .getValidAccessToken(forceRefresh: forceRefresh, rejected: rejected);
  }

  static final RegExp _digitsOnlyRe = RegExp(r'^\d+$');

  /// A Google event id. A number is a phone-calendar event, which Google
  /// does not know.
  static bool isGoogleEventId(String? id) {
    final s = id?.trim() ?? '';
    return s.isNotEmpty && !_digitsOnlyRe.hasMatch(s);
  }

  static Map<String, String> _headers(String token) => {
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      };

  /// conferenceDataVersion=1 on every write: without it Google ignores a
  /// Meet request in the body.
  static Uri _eventUri([String? id]) => Uri.parse(id == null
      ? '$eventsBase/primary/events?conferenceDataVersion=1'
      : '$eventsBase/primary/events/${Uri.encodeComponent(id)}'
          '?conferenceDataVersion=1');

  /// Creates or updates an event on the primary calendar. Returns its id, or
  /// null on failure.
  /// [payload]: the full event; an empty value clears the field. [knownId]:
  /// the saved id. [fixedId]: for a new event, so a retry gives 409, not a
  /// second event. [createOnly]: sent only with a new event (Meet).
  Future<String?> upsert({
    required String token,
    required String fixedId,
    String? knownId,
    required Map<String, dynamic> payload,
    Map<String, dynamic> createOnly = const {},
  }) async {
    try {
      var bearer = token;
      var res = await _write(bearer, fixedId, knownId, payload, createOnly);
      // Too many requests: wait and try again (1 s, then 3 s). The fixed
      // id keeps a repeat from making a second event.
      for (final wait in const [1, 3]) {
        if (!isRateLimited(res.statusCode, res.body)) break;
        await Future<void>.delayed(Duration(seconds: wait) * backoffScale);
        res = await _write(bearer, fixedId, knownId, payload, createOnly);
      }
      if (res.statusCode == 401) {
        final fresh = await _token(forceRefresh: true, rejected: bearer);
        if (fresh != null && fresh.isNotEmpty && fresh != bearer) {
          bearer = fresh;
          res = await _write(bearer, fixedId, knownId, payload, createOnly);
        }
      }
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map && decoded['id'] != null) {
          return decoded['id'].toString();
        }
      } else {
        _log('[GOOGLE REST CALENDAR ERROR] HTTP ${res.statusCode}');
      }
    } catch (e) {
      ErrorLog.note('GOOGLE REST CALENDAR EXCEPTION', e);
    }
    return null;
  }

  Future<http.Response> _write(
    String bearer,
    String fixedId,
    String? knownId,
    Map<String, dynamic> payload,
    Map<String, dynamic> createOnly,
  ) async {
    final headers = _headers(bearer);
    if (isGoogleEventId(knownId)) {
      // 'confirmed': an event the user deleted in Google Calendar stays
      // as "cancelled"; an edit in the app shows it again.
      final r = await _http
          .patch(_eventUri(knownId!.trim()),
              headers: headers,
              body: jsonEncode({...payload, 'status': 'confirmed'}))
          .timeout(_timeout);
      // Gone for good: make it again.
      if (r.statusCode != 404 && r.statusCode != 410) return r;
    }
    final create = <String, dynamic>{
      for (final e in {...payload, ...createOnly}.entries)
        if (e.value != null) e.key: e.value,
      'id': fixedId,
    };
    var r = await _http
        .post(_eventUri(), headers: headers, body: jsonEncode(create))
        .timeout(_timeout);
    if (r.statusCode == 409) {
      // Made before (maybe deleted since): update and restore it.
      r = await _http
          .patch(_eventUri(fixedId),
              headers: headers,
              body: jsonEncode(
                  {...payload, ...createOnly, 'status': 'confirmed'}))
          .timeout(_timeout);
    }
    return r;
  }

  /// 429, or 403 with a rate-limit reason: Google asks to slow down.
  static bool isRateLimited(int status, String body) =>
      status == 429 ||
      (status == 403 &&
          (body.contains('rateLimitExceeded') ||
              body.contains('userRateLimitExceeded')));

  /// Tests set 0 to skip the waits.
  @visibleForTesting
  static int backoffScale = 1;

  /// The id of a primary-calendar event that starts at [start] and passes
  /// [mine] (its title); null when there is none.
  Future<String?> findAt({
    required String token,
    required DateTime start,
    required bool Function(String title) mine,
  }) async {
    try {
      final from = start.toUtc();
      final uri = Uri.parse('$eventsBase/primary/events?singleEvents=true'
          '&timeMin=${from.toIso8601String()}'
          '&timeMax=${from.add(const Duration(minutes: 1)).toIso8601String()}'
          '&maxResults=50&fields=items(id,summary,start)');
      final res = await _http
          .get(uri, headers: {'Authorization': 'Bearer $token'})
          .timeout(_timeout);
      if (res.statusCode != 200) return null;
      for (final e in (jsonDecode(res.body)['items'] as List?) ?? const []) {
        if (e is! Map) continue;
        final at = DateTime.tryParse('${(e['start'] as Map?)?['dateTime']}');
        if (at == null || !at.isAtSameMomentAs(start)) continue;
        if (mine('${e['summary'] ?? ''}')) {
          return e['id']?.toString();
        }
      }
    } catch (e) {
      ErrorLog.note('GOOGLE EVENT SEARCH', e);
    }
    return null;
  }

  /// Private tag an app event carries (`habit:<id>`): every device finds
  /// and deletes the same events by it, not by a local id list.
  static Map<String, dynamic> tagFor(String tag) => {
        'private': {'fiveam': tag}
      };

  /// Deletes every primary-calendar event with the private tag [tag].
  /// Returns how many were deleted, or -1 when the list failed.
  Future<int> deleteTagged(String tag) async {
    try {
      var token = await _token();
      if (token == null || token.isEmpty) return -1;
      var refreshed = false;
      final uri = Uri.parse('$eventsBase/primary/events'
          '?privateExtendedProperty=${Uri.encodeQueryComponent('fiveam=$tag')}'
          '&maxResults=250&fields=items(id)');
      var n = 0;
      // A habit can have more than 250 events (one page): the first page is
      // read again after each round of deletes, until it is empty.
      for (var round = 0; round < 40; round++) {
        var res = await _http
            .get(uri, headers: {'Authorization': 'Bearer $token'})
            .timeout(_timeout);
        // An expired token: one refresh, as upsert and delete do.
        if (res.statusCode == 401 && !refreshed) {
          refreshed = true;
          token = await _token(forceRefresh: true, rejected: token);
          if (token == null || token.isEmpty) return -1;
          res = await _http
              .get(uri, headers: {'Authorization': 'Bearer $token'})
              .timeout(_timeout);
        }
        if (res.statusCode != 200) return -1;
        final items = (jsonDecode(res.body)['items'] as List?) ?? const [];
        if (items.isEmpty) return n;
        var gone = 0;
        // Four at a time, as the slot sync: a habit with hundreds of events
        // was one request after another.
        await runLimited(items, 4, (e) async {
          final id = (e as Map)['id']?.toString();
          if (id != null && await delete(id, token: token)) gone++;
        });
        n += gone;
        // Nothing could be deleted: stop, or the same page comes forever.
        if (gone == 0) return -1;
        // A short page does not prove the end (Google may return fewer
        // items than asked): the loop ends on an empty page.
      }
      // Still events after 40 rounds: not done, tried again later.
      return -1;
    } catch (e) {
      ErrorLog.note('GOOGLE REST DELETE TAGGED', e);
      return -1;
    }
  }

  /// Deletes a Google event of the primary calendar. True also when it was
  /// already gone. One retry with a fresh token after a 401.
  /// 429: waits 1 s, then 3 s. [token]: a token the caller already has.
  Future<bool> delete(String eventId, {String? token}) async {
    if (!isGoogleEventId(eventId)) return false;
    try {
      final uri = Uri.parse(
          '$eventsBase/primary/events/${Uri.encodeComponent(eventId.trim())}');
      var bearer = token ?? await _token();
      var refreshed = false;
      final waits = [1, 3];
      while (bearer != null && bearer.isNotEmpty) {
        final res = await _http
            .delete(uri, headers: {'Authorization': 'Bearer $bearer'})
            .timeout(_timeout);
        if (res.statusCode >= 200 && res.statusCode < 300) return true;
        if (res.statusCode == 404 || res.statusCode == 410) return true;
        if (isRateLimited(res.statusCode, res.body) && waits.isNotEmpty) {
          await Future<void>.delayed(
              Duration(seconds: waits.removeAt(0)) * backoffScale);
          continue;
        }
        if (res.statusCode != 401 || refreshed) break;
        refreshed = true;
        bearer = await _token(forceRefresh: true, rejected: bearer);
      }
    } catch (e) {
      ErrorLog.note('GOOGLE REST DELETE', e);
    }
    return false;
  }
}
