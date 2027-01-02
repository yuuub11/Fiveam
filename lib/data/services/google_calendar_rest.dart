import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../core/utils/run_limited.dart';
import 'device_calendar_gateway.dart' show EventRemovedByUser;
import 'google_token_manager.dart';
import 'settings_service.dart';
import '../../core/utils/error_log.dart';

class GoogleCalendarRest {
  static GoogleCalendarRest _instance = GoogleCalendarRest._internal();
  factory GoogleCalendarRest() => _instance;
  GoogleCalendarRest._internal({http.Client? client})
      : _http = client ?? http.Client();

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

  Future<String?> _token({bool forceRefresh = false, String? rejected}) {
    final t = _tokenForTest;
    if (t != null) return t(forceRefresh);
    return GoogleTokenManager()
        .getValidAccessToken(forceRefresh: forceRefresh, rejected: rejected);
  }

  static final RegExp _digitsOnlyRe = RegExp(r'^\d+$');

  static bool isGoogleEventId(String? id) {
    final s = id?.trim() ?? '';
    return s.isNotEmpty && !_digitsOnlyRe.hasMatch(s);
  }

  static Map<String, String> _headers(String token) => {
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      };

  static String _resolvedCalendarId() {
    final raw = (SettingsService().cachedSettings.googleCalendarId ?? '').trim();
    if (raw.isEmpty || _digitsOnlyRe.hasMatch(raw)) return 'primary';
    return raw;
  }

  static Uri _eventUri([String? id]) {
    final cal = Uri.encodeComponent(_resolvedCalendarId());
    return Uri.parse(id == null
        ? '$eventsBase/$cal/events?conferenceDataVersion=1'
        : '$eventsBase/$cal/events/${Uri.encodeComponent(id)}'
            '?conferenceDataVersion=1');
  }

  Future<String?> upsert({
    required String token,
    required String fixedId,
    String? knownId,
    required Map<String, dynamic> payload,
    Map<String, dynamic> createOnly = const {},
    bool restore = true,
  }) async {
    Future<http.Response> write(String bearer) =>
        _write(bearer, fixedId, knownId, payload, createOnly, restore);
    try {
      var bearer = token;
      var res = await write(bearer);
      for (final wait in const [1, 3]) {
        if (!isRateLimited(res.statusCode, res.body)) break;
        await Future<void>.delayed(Duration(seconds: wait) * backoffScale);
        res = await write(bearer);
      }
      if (res.statusCode == 401) {
        final fresh = await _token(forceRefresh: true, rejected: bearer);
        if (fresh != null && fresh.isNotEmpty && fresh != bearer) {
          bearer = fresh;
          res = await write(bearer);
        }
      }
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final decoded = jsonDecode(res.body);
        if (!restore && decoded is Map && decoded['status'] == 'cancelled') {
          throw const EventRemovedByUser();
        }
        if (decoded is Map && decoded['id'] != null) {
          return decoded['id'].toString();
        }
      } else {
        ErrorLog.note(
          'GOOGLE CALENDAR HTTP ${res.statusCode}',
          StateError('http'),
        );
      }
    } on EventRemovedByUser {
      rethrow;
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
    bool restore,
  ) async {
    final headers = _headers(bearer);
    final status = {if (restore) 'status': 'confirmed'};
    if (isGoogleEventId(knownId)) {
      final r = await _http
          .patch(_eventUri(knownId!.trim()),
              headers: headers,
              body: jsonEncode({...payload, ...status}))
          .timeout(_timeout);
      if (r.statusCode == 410 && !restore) throw const EventRemovedByUser();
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
      r = await _http
          .patch(_eventUri(fixedId),
              headers: headers,
              body: jsonEncode({...payload, ...createOnly, ...status}))
          .timeout(_timeout);
    }
    return r;
  }

  static bool isRateLimited(int status, String body) =>
      status == 429 ||
      (status == 403 &&
          (body.contains('rateLimitExceeded') ||
              body.contains('userRateLimitExceeded')));

  @visibleForTesting
  static int backoffScale = 1;

  Future<String?> findAt({
    required String token,
    required DateTime start,
    required bool Function(String title) mine,
  }) async {
    try {
      final from = start.toUtc();
      final cal = Uri.encodeComponent(_resolvedCalendarId());
      final uri = Uri.parse('$eventsBase/$cal/events?singleEvents=true'
          '&timeMin=${from.toIso8601String()}'
          '&timeMax=${from.add(const Duration(minutes: 1)).toIso8601String()}'
          '&maxResults=50&fields=items(id,summary,start)');
      final res = await _http
          .get(uri, headers: {'Authorization': 'Bearer $token'})
          .timeout(_timeout);
      if (res.statusCode != 200) {
        ErrorLog.note(
          'GOOGLE CALENDAR SEARCH HTTP ${res.statusCode}',
          StateError('http'),
        );
        return null;
      }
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

  static Map<String, dynamic> tagFor(String tag) => {
        'private': {'fiveam': tag}
      };

  Future<int> deleteTagged(String tag) async {
    try {
      var token = await _token();
      if (token == null || token.isEmpty) return -1;
      var refreshed = false;
      final cal = Uri.encodeComponent(_resolvedCalendarId());
      final uri = Uri.parse('$eventsBase/$cal/events'
          '?privateExtendedProperty=${Uri.encodeQueryComponent('fiveam=$tag')}'
          '&maxResults=250&fields=items(id)');
      var n = 0;
      for (var round = 0; round < 40; round++) {
        var res = await _http
            .get(uri, headers: {'Authorization': 'Bearer $token'})
            .timeout(_timeout);
        if (res.statusCode == 401 && !refreshed) {
          refreshed = true;
          token = await _token(forceRefresh: true, rejected: token);
          if (token == null || token.isEmpty) return -1;
          res = await _http
              .get(uri, headers: {'Authorization': 'Bearer $token'})
              .timeout(_timeout);
        }
        if (res.statusCode != 200) {
          ErrorLog.note(
            'GOOGLE CALENDAR DELETE TAGGED HTTP ${res.statusCode}',
            StateError('http'),
          );
          return -1;
        }
        final items = (jsonDecode(res.body)['items'] as List?) ?? const [];
        if (items.isEmpty) return n;
        var gone = 0;
        await runLimited(items, 4, (e) async {
          final id = (e as Map)['id']?.toString();
          if (id != null && await delete(id, token: token)) gone++;
        });
        n += gone;
        if (gone == 0) return -1;
      }
      return -1;
    } catch (e) {
      ErrorLog.note('GOOGLE REST DELETE TAGGED', e);
      return -1;
    }
  }

  Future<bool> delete(String eventId, {String? token}) async {
    if (!isGoogleEventId(eventId)) return false;
    try {
      final cal = Uri.encodeComponent(_resolvedCalendarId());
      final uri = Uri.parse(
          '$eventsBase/$cal/events/${Uri.encodeComponent(eventId.trim())}');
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
        if (res.statusCode != 401 || refreshed) {
          ErrorLog.note(
            'GOOGLE CALENDAR DELETE HTTP ${res.statusCode}',
            StateError('http'),
          );
          break;
        }
        refreshed = true;
        bearer = await _token(forceRefresh: true, rejected: bearer);
      }
    } catch (e) {
      ErrorLog.note('GOOGLE REST DELETE', e);
    }
    return false;
  }
}
