import '../../core/utils/time_format.dart';
import '../db/record_store.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/models/google_calendar_event_item.dart';
import '../../core/localization/app_strings.dart';
import 'device_calendar_gateway.dart';
import 'google_token_manager.dart';
import 'phone_calendar_service.dart';
import 'settings_service.dart';
import '../../core/utils/logical_date_helper.dart';
import '../../core/utils/error_log.dart';

/// Where the Plan calendar reads and writes events.
enum CalendarSource { none, google, device }

/// Why the calendar has no events to show.
enum CalendarIssue { none, off, needsSignIn, noPermission, unsupported, error }

/// One calendar of the connected account (Google or phone).
class CalendarInfo {
  final String id;
  final String name;
  final int? color;
  final bool readOnly;
  const CalendarInfo(this.id, this.name, this.color, this.readOnly);
}

/// Google refused the access token while loading events (HTTP 401).
class _AuthExpired implements Exception {
  const _AuthExpired();
}

class ExternalCalendarService extends ChangeNotifier {
  static final ExternalCalendarService _instance =
      ExternalCalendarService._internal();
  factory ExternalCalendarService() => _instance;
  ExternalCalendarService._internal();

  static const _api = 'https://www.googleapis.com/calendar/v3';
  static const _timeout = Duration(seconds: 12);

  DeviceCalendarGateway get _device => DeviceCalendarGateway.instance;
  PhoneCalendarService get _phone => PhoneCalendarService();

  /// Events by day key (yyyy-mm-dd). A multi-day event is in each of its days.
  final Map<String, List<GoogleCalendarEventItem>> _byDay = {};
  final Set<String> _loadedMonths = {};
  bool loading = false;
  int _loadsRunning = 0;
  CalendarIssue issue = CalendarIssue.none;

  /// Calendars of the connected account; filled on the first load.
  List<CalendarInfo> calendars = const [];
  String _calendarsFor = '';

  /// Device calendars from the last read (cleared in [reset]).
  List<DeviceCalendarInfo>? _deviceCals;

  /// One client for all requests: pages and months reuse the connection
  /// instead of a new TCP+TLS handshake each time.
  late final http.Client _defaultHttp = http.Client();
  http.Client get _http => httpForTest ?? _defaultHttp;

  /// Tests: a fake HTTP client for the Google requests.
  @visibleForTesting
  static http.Client? httpForTest;

  /// Tests: the Google token source (true = a fresh token after a 401).
  @visibleForTesting
  static Future<String?> Function(bool fresh)? tokenForTest;

  /// Calendars the user switched off in Settings (by id, per source).
  Set<String> _hidden = {};
  bool _hiddenLoaded = false;
  static const hiddenKey = 'hidden_calendar_ids_v1';

  static bool get _mobile => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  /// Follows the calendar chosen in Settings → Sync (not the auto-add switch).
  CalendarSource get source {
    switch (SettingsService().cachedSettings.calendarSyncTarget) {
      case 'google':
        return CalendarSource.google;
      case 'device':
        return CalendarSource.device;
    }
    return CalendarSource.none;
  }


  static String _monthKey(DateTime d) => '${d.year}-${d.month}';

  /// Days kept around the range on screen: the cache held every month ever
  /// opened (an event per day it covers) for the whole run.
  static const _keepAround = Duration(days: 93);

  void _pruneFar(DateTime from, DateTime to) {
    final lo = from.subtract(_keepAround), hi = to.add(_keepAround);
    bool far(DateTime d) => d.isBefore(lo) || !d.isBefore(hi);
    _byDay.removeWhere((k, _) {
      final d = DateTime.tryParse(k);
      return d == null || far(d);
    });
    _loadedMonths.removeWhere((k) {
      final p = k.split('-');
      if (p.length != 2) return true;
      final y = int.tryParse(p[0]), m = int.tryParse(p[1]);
      if (y == null || m == null) return true;
      // The whole month must be inside the kept window.
      return far(DateTime(y, m)) || far(DateTime(y, m + 1, 0));
    });
    _loadedAt.removeWhere((k, _) => !_loadedMonths.contains(k));
  }

  List<GoogleCalendarEventItem> eventsOn(DateTime day) =>
      _byDay[LogicalDateHelper.formatKey(day)] ?? const [];

  /// Drops the cache (source changed, account changed, manual refresh).
  static const _cacheKey = 'calendar_events_cache_v1';
  bool _diskCacheRead = false;

  /// Events of the last load, kept on the device so the plan and the
  /// calendar show them at once on the next start. Tagged with the source
  /// and account, so another account never sees them.
  String get _cacheOwner =>
      '${source.name}:${SettingsService().cachedSettings.googleCalendarEmail ?? ''}';

  Future<void> _loadDiskCache() async {
    if (_diskCacheRead) return;
    _diskCacheRead = true;
    if (_byDay.isNotEmpty || source == CalendarSource.none) return;
    try {
      // In RecordStore: up to five months of events, saved after each load.
      final raw = await RecordStore.readText(_cacheKey);
      if (raw == null) return;
      final m = jsonDecode(raw) as Map<String, dynamic>;
      if (m['owner'] != _cacheOwner) return;
      await _loadHidden();
      for (final e in (m['days'] as Map<String, dynamic>).entries) {
        _byDay[e.key] = [
          for (final x in e.value as List)
            GoogleCalendarEventItem.fromCacheJson(
                Map<String, dynamic>.from(x as Map))
        ];
      }
      if (_byDay.isNotEmpty) notifyListeners();
    } catch (e) {
      ErrorLog.note('CALENDAR CACHE READ', e);
    }
  }

  Future<void> _saveDiskCache() async {
    try {
      // Only the months near today go to disk (the first screen); months
      // the user scrolled to stay in memory. The stored text no longer
      // grows with every month ever opened.
      final now = DateTime.now();
      final fromKey = LogicalDateHelper.formatKey(DateTime(now.year, now.month - 2, 1));
      final toKey = LogicalDateHelper.formatKey(DateTime(now.year, now.month + 3, 1));
      final days = {
        for (final e in _byDay.entries)
          if (e.key.compareTo(fromKey) >= 0 && e.key.compareTo(toKey) < 0)
            e.key: [for (final x in e.value) x.toCacheJson()]
      };
      if (days.isEmpty) {
        // Nothing to show (the last calendar was hidden): no old events on
        // the next start.
        await RecordStore.writeText(_cacheKey, null);
        return;
      }
      await RecordStore.writeText(
          _cacheKey,
          jsonEncode({
            'owner': _cacheOwner,
            'days': days,
          }));
    } catch (e) {
      ErrorLog.note('CALENDAR CACHE SAVE', e);
    }
  }

  void reset() {
    _generation++;
    _diskCacheRead = true; // another account or source: no old events
    unawaited(RecordStore.writeText(_cacheKey, null).catchError(
        (Object e) => ErrorLog.note('CALENDAR CACHE CLEAR', e)));
    _byDay.clear();
    _loadedMonths.clear();
    _loadedAt.clear();
    _draftIds.clear();
    calendars = const [];
    _calendarsFor = '';
    _deviceCals = null;
    // Read again from storage: a reset or another account has other marks.
    _hidden = {};
    _hiddenLoaded = false;
    _done = {};
    _doneLoaded = false;
    issue = CalendarIssue.none;
    notifyListeners();
  }

  bool isHidden(String calendarId) => _hidden.contains(calendarId);

  Future<void> _loadHidden() async {
    if (_hiddenLoaded) return;
    final prefs = await SharedPreferences.getInstance();
    _hidden = (prefs.getStringList(hiddenKey) ?? const []).toSet();
    _hiddenLoaded = true;
  }

  /// Shows or hides one calendar in the app and reloads events.
  Future<void> setCalendarVisible(String calendarId, bool visible) async {
    await _loadHidden();
    visible ? _hidden.remove(calendarId) : _hidden.add(calendarId);
    _generation++;
    // Tell the UI first: the switch moves before the save and the reload.
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(hiddenKey, _hidden.toList());
    if (!visible) {
      // Hiding needs no network: drop that calendar's events here.
      for (final list in _byDay.values) {
        list.removeWhere((e) => e.calendarId == calendarId);
      }
      _byDay.removeWhere((_, list) => list.isEmpty);
      unawaited(_saveDiskCache());
      notifyListeners();
      return;
    }
    // Showing it again: its events must be loaded.
    _byDay.clear();
    _loadedMonths.clear();
    notifyListeners();
    await ensureMonth(LogicalDateHelper.currentLogicalDate(), force: true);
  }

  /// Loads the list of calendars (for the Settings screen).
  Future<List<CalendarInfo>> loadCalendars() async {
    // Offline or a server error must not throw into the Settings screen:
    // it shows the list it has.
    try {
      await _loadHidden();
      final src = source;
      if (src == CalendarSource.google) {
        final headers = await _googleHeaders();
        // A refused token (401) is refreshed once.
        if (headers != null && !await _googleCalendars(headers)) {
          final fresh = await _googleHeaders(fresh: true, rejected: headers);
          if (fresh != null) await _googleCalendars(fresh);
        }
      } else if (src == CalendarSource.device && _mobile) {
        await _deviceCalendars();
      }
    } catch (e) {
      ErrorLog.note('EXTERNAL CALENDAR LIST', e);
    }
    return calendars;
  }

  /// When each month was last loaded in full.
  final Map<String, DateTime> _loadedAt = {};
  @visibleForTesting
  static Duration freshFor = const Duration(minutes: 5);

  Future<void> ensureMonth(DateTime anyDay, {bool force = false}) async {
    // First call: show the events saved on the device at once; the network
    // load below then replaces them (deleted events disappear then).
    await _loadDiskCache();
    final m = DateTime(anyDay.year, anyDay.month, 1);
    final prev = DateTime(m.year, m.month - 1, 1);
    final next = DateTime(m.year, m.month + 1, 1);
    final after = DateTime(m.year, m.month + 2, 1);
    bool missing(DateTime x) => !_loadedMonths.contains(_monthKey(x));
    // Nothing loaded yet: one request per calendar for all three months
    // (not three), so the first open is about three times faster.
    if (missing(m) && missing(prev) && missing(next)) {
      await _loadOnce(prev, after, [prev, m, next]);
      return;
    }
    // [force] (the calendar was opened) skips a month loaded a moment ago:
    // reopening it fetched the month again and showed the spinner. An
    // edit made here drops the month from _loadedMonths, so it loads anyway.
    final at = _loadedAt[_monthKey(m)];
    final fresh =
        at != null && DateTime.now().difference(at) < freshFor;
    if ((force && !fresh) || missing(m)) await _loadOnce(m, next, [m]);
    final rest = [prev, next].where(missing).toList();
    if (rest.length == 2) {
      unawaited(_loadOnce(prev, after, rest));
    } else {
      for (final n in rest) {
        unawaited(_loadOnce(n, DateTime(n.year, n.month + 1, 1), [n]));
      }
    }
  }

  /// The same range asked twice at once is fetched once.
  final Map<String, Future<void>> _inFlight = {};

  /// Bumped on reset and when a calendar is shown or hidden; loads started
  /// before that are dropped.
  int _generation = 0;

  /// Changes on every reset (another account or source): a screen that
  /// asked for a month must ask again.
  int get generation => _generation;

  Future<void> _loadOnce(DateTime from, DateTime to, List<DateTime> months) {
    final key = '${LogicalDateHelper.formatKey(from)}_${LogicalDateHelper.formatKey(to)}_$_generation';
    return _inFlight[key] ??=
        // Block body: remove() returns this very future, and an arrow
        // would make whenComplete wait for itself (it never completes).
        _load(from, to, months).whenComplete(() {
      _inFlight.remove(key);
    });
  }

  Future<void> _load(DateTime from, DateTime to, List<DateTime> months) async {
    final src = source;
    if (src == CalendarSource.none) {
      issue = CalendarIssue.off;
      notifyListeners();
      return;
    }
    if (src == CalendarSource.device && !_mobile) {
      issue = CalendarIssue.unsupported;
      notifyListeners();
      return;
    }
    await _loadHidden();
    final gen = _generation;
    _loadsRunning++;
    loading = true;
    notifyListeners();
    final failed = <String>{};
    try {
      final items = src == CalendarSource.google
          ? await _googleList(from, to, failed)
          : await _deviceList(from, to);
      if (items == null) return; // issue already set
      // The account, source or visible calendars changed meanwhile: this
      // answer is old and must not come back on screen or into the cache.
      if (gen != _generation) return;
      // Replace only the requested range. A calendar that failed this
      // time (500, 503, timeout) keeps the events it had: an error is not
      // "no events".
      final kept = <String, List<GoogleCalendarEventItem>>{};
      if (failed.isNotEmpty) {
        _byDay.forEach((k, list) {
          final d = DateTime.tryParse(k);
          if (d == null || d.isBefore(from) || !d.isBefore(to)) return;
          final keep = [
            for (final e in list)
              if (failed.contains(e.calendarId)) e
          ];
          if (keep.isNotEmpty) kept[k] = keep;
        });
      }
      _byDay.removeWhere((k, _) {
        final d = DateTime.tryParse(k);
        // A broken key (old cache) is dropped too.
        return d == null || (!d.isBefore(from) && d.isBefore(to));
      });
      kept.forEach((k, list) => (_byDay[k] ??= []).addAll(list));
      for (final e in items) {
        if (e.start == null) continue;
        for (final d in _daysOf(e)) {
          if (d.isBefore(from) || !d.isBefore(to)) continue;
          (_byDay[LogicalDateHelper.formatKey(d)] ??= []).add(e);
        }
      }
      for (final list in _byDay.values) {
        list.sort(_compare);
      }
      // A month with a failed calendar is not complete: the next view of
      // it loads again.
      if (failed.isEmpty) {
        _loadedMonths.addAll(months.map(_monthKey));
        final now = DateTime.now();
        for (final m in months) {
          _loadedAt[_monthKey(m)] = now;
        }
      }
      _pruneFar(from, to);
      issue = CalendarIssue.none;
      unawaited(_saveDiskCache());
    } catch (e) {
      ErrorLog.note('EXTERNAL CALENDAR LOAD', e);
      // An old request (account or source changed since) does not set the
      // error of the new one.
      if (gen == _generation) issue = CalendarIssue.error;
    } finally {
      _loadsRunning--;
      loading = _loadsRunning > 0;
      notifyListeners();
    }
  }

  static int _compare(GoogleCalendarEventItem a, GoogleCalendarEventItem b) {
    if (a.isAllDay != b.isAllDay) return a.isAllDay ? -1 : 1;
    final epoch = DateTime(0);
    return (a.start ?? epoch).compareTo(b.start ?? epoch);
  }

  /// Calendar days covered by an event. All-day end dates are exclusive.
  static Iterable<DateTime> _daysOf(GoogleCalendarEventItem e) sync* {
    final s = e.start!;
    var day = DateTime(s.year, s.month, s.day);
    final endRaw = e.end ?? s;
    var last = DateTime(endRaw.year, endRaw.month, endRaw.day);
    final endsAtMidnight = endRaw.hour == 0 && endRaw.minute == 0;
    if ((e.isAllDay || endsAtMidnight) && last.isAfter(day)) {
      // Calendar day back, not 24 hours (a DST day has 23 or 25).
      last = DateTime(last.year, last.month, last.day - 1);
    }
    // A very long event (a semester) is listed for up to ~2 years of days;
    // the caller keeps only the days in its range.
    var guard = 0;
    while (!day.isAfter(last) && guard++ < 750) {
      yield day;
      day = DateTime(day.year, day.month, day.day + 1);
    }
  }

  // ---------------------------------------------------------------- Google

  /// The token comes from [GoogleTokenManager], the one cache of the app.
  /// [fresh]: Google just refused the token (401), so a new one is made.
  /// [rejected]: the headers that got the 401; their bearer is not reused.
  Future<Map<String, String>?> _googleHeaders(
      {bool fresh = false, Map<String, String>? rejected}) async {
    final testToken = tokenForTest;
    final token = testToken != null
        ? await testToken(fresh)
        : await GoogleTokenManager().getValidAccessToken(
            forceRefresh: fresh,
            rejected: rejected?['Authorization']?.replaceFirst('Bearer ', ''));
    if (token == null || token.isEmpty) {
      issue = CalendarIssue.needsSignIn;
      return null;
    }
    return {
      'Authorization': 'Bearer $token',
      'Content-Type': 'application/json',
    };
  }

  /// Sends one Google request. When Google refuses the token (401), the
  /// request is sent once more with a fresh token (a 401 means nothing was
  /// written, so a second POST makes no duplicate). Null: no token.
  Future<http.Response?> _googleSend(
      Future<http.Response> Function(Map<String, String> headers) send) async {
    final headers = await _googleHeaders();
    if (headers == null) return null;
    final res = await send(headers).timeout(_timeout);
    if (res.statusCode != 401) return res;
    final fresh = await _googleHeaders(fresh: true, rejected: headers);
    if (fresh == null) return null;
    return send(fresh).timeout(_timeout);
  }

  /// Calendars switched on in Google Calendar; fetched once per account.
  // (see _googleList: a 401 on events retries once with a fresh token)
  Future<bool> _googleCalendars(Map<String, String> headers) async {
    final who = SettingsService().cachedSettings.googleCalendarEmail ?? '';
    if (calendars.isNotEmpty && _calendarsFor == 'g:$who') return true;
    final res = await _http
        .get(
            Uri.parse(
                '$_api/users/me/calendarList?minAccessRole=reader&maxResults=250&fields=items(id,hidden,primary,selected,accessRole,summary,summaryOverride,backgroundColor)'),
            headers: headers)
        .timeout(_timeout);
    if (res.statusCode == 401) return false;
    // Any other error must not be cached as "no calendars": the caller
    // keeps the old state and asks again later.
    if (res.statusCode != 200) {
      throw HttpException('calendarList ${res.statusCode}');
    }
    final list = <CalendarInfo>[];
    {
      // (status is 200 here: other answers threw above)
      final items = (jsonDecode(res.body)['items'] as List?) ?? const [];
      for (final c in items.cast<Map<String, dynamic>>()) {
        final id = c['id'] as String? ?? '';
        if (id.isEmpty || c['hidden'] == true) continue;
        if (c['primary'] != true && c['selected'] != true) continue;
        final role = c['accessRole'] as String? ?? 'reader';
        final name = (c['summaryOverride'] ?? c['summary'] ?? id) as String;
        list.add(CalendarInfo(
          c['primary'] == true ? 'primary' : id,
          c['primary'] == true ? (who.isEmpty ? name : who) : name,
          GoogleCalendarEventItem.parseHex(c['backgroundColor'] as String?),
          role != 'owner' && role != 'writer',
        ));
      }
    }
    if (!list.any((c) => c.id == 'primary')) {
      list.insert(0, CalendarInfo('primary', who, null, false));
    }
    calendars = list;
    _calendarsFor = 'g:$who';
    return true;
  }

  /// Loads Google events. When the token is refused (401) mid-way, one
  /// retry runs with a fresh token: cached calendars do not hide that.
  /// App-made ids of new Google events not confirmed yet (see [save]).
  final Map<String, String> _draftIds = {};

  /// A Google event id: base32hex letters (0-9, a-v), 26 of them.
  static String newGoogleEventId() {
    const chars = '0123456789abcdefghijklmnopqrstuv';
    final r = Random.secure();
    return 'fv${List.generate(24, (_) => chars[r.nextInt(32)]).join()}';
  }

  /// [failed] gets the calendars whose events failed to load (one set per
  /// load: loads run in parallel).
  Future<List<GoogleCalendarEventItem>?> _googleList(
      DateTime from, DateTime to, Set<String> failed) async {
    try {
      return await _googleListOnce(from, to, failed, fresh: false);
    } on _AuthExpired {
      failed.clear();
      return await _googleListOnce(from, to, failed, fresh: true);
    }
  }

  Future<List<GoogleCalendarEventItem>?> _googleListOnce(
      DateTime from, DateTime to, Set<String> failed,
      {required bool fresh}) async {
    var headers = await _googleHeaders(fresh: fresh);
    if (headers == null) return null;
    if (!await _googleCalendars(headers)) {
      // Cached token expired: get a fresh one once.
      headers = await _googleHeaders(fresh: true, rejected: headers);
      if (headers == null || !await _googleCalendars(headers)) {
        issue = CalendarIssue.needsSignIn;
        return null;
      }
    }
    final h = headers;
    final timeMin = Uri.encodeQueryComponent(from.toUtc().toIso8601String());
    final timeMax = Uri.encodeQueryComponent(to.toUtc().toIso8601String());

    Future<List<GoogleCalendarEventItem>> one(CalendarInfo c) async {
      final out = <GoogleCalendarEventItem>[];
      String? page;
      var pages = 0;
      do {
        final uri = Uri.parse(
            '$_api/calendars/${Uri.encodeComponent(c.id)}/events?timeMin=$timeMin&timeMax=$timeMax'
            '&singleEvents=true&maxResults=250'
            '&fields=nextPageToken,items(id,status,summary,description,location,'
            'htmlLink,start,end,colorId,recurringEventId,recurrence,reminders,'
            'hangoutLink,conferenceData,attendees,creator,organizer)'
            '${page != null ? '&pageToken=${Uri.encodeQueryComponent(page)}' : ''}');
        final res = await _http.get(uri, headers: h).timeout(_timeout);
        if (res.statusCode == 401) throw const _AuthExpired();
        // Any failed page fails the whole load: a partial list must not be
        // cached as the complete month.
        if (res.statusCode != 200) {
          // No response body in the text: it can hold event details.
          throw HttpException('events ${res.statusCode}');
        }
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        for (final e in ((data['items'] as List?) ?? const [])
            .cast<Map<String, dynamic>>()) {
          if (e['status'] == 'cancelled') continue;
          out.add(GoogleCalendarEventItem.fromGoogleApiJson(e,
              calendarId: c.id, readOnly: c.readOnly, calendarColor: c.color));
        }
        page = data['nextPageToken'] as String?;
        // 40 pages x 250 events in one month is not a real calendar: stop,
        // but do not cache the cut list as complete.
        if (page != null && ++pages >= 40) {
          throw HttpException('events: more than 40 pages');
        }
      } while (page != null);
      return out;
    }

    // All visible calendars at once instead of one after another.
    final parts = await Future.wait([
      for (final c in calendars)
        if (!_hidden.contains(c.id))
          c.id == 'primary'
              ? one(c)
              : one(c).catchError((Object e) {
                  // An expired token is not this calendar's fault: the
                  // caller retries all calendars with a fresh one.
                  if (e is _AuthExpired) throw e;
                  ErrorLog.note('CALENDAR: one calendar failed', e);
                  failed.add(c.id);
                  return <GoogleCalendarEventItem>[];
                })
    ]);
    return [for (final p in parts) ...p];
  }

  /// [update]: a PATCH keeps the fields it does not get, so the other kind of
  /// time is cleared (timed and all-day at once is an error).
  @visibleForTesting
  static Map<String, dynamic> googleBody(String title, DateTime start,
      DateTime end, bool allDay, String? location, String? notes,
      {bool update = false}) {
    Map<String, dynamic> at(DateTime d) => allDay
        ? {
            'date': LogicalDateHelper.formatKey(d),
            if (update) 'dateTime': null,
          }
        : {'dateTime': toRfc3339(d), if (update) 'date': null};
    return {
      'summary': title,
      'location': location ?? '',
      'description': notes ?? '',
      'start': at(start),
      'end': at(end),
    };
  }

  // ---------------------------------------------------------------- Device

  Future<List<DeviceCalendarInfo>?> _deviceCalendars() async {
    if (!await _phone.hasCalendarPermissions()) {
      issue = CalendarIssue.noPermission;
      return null;
    }
    // Read once per source, like the Google list (reset() clears it).
    final cached = _deviceCals;
    if (cached != null && _calendarsFor == 'd') return cached;
    final list = await _device.calendars();
    if (list == null) {
      issue = CalendarIssue.error;
      return null;
    }
    calendars = [
      for (final c in list)
        CalendarInfo(
            c.id,
            c.name.isNotEmpty ? c.name : (c.accountName ?? c.id),
            c.color,
            c.readOnly)
    ];
    _calendarsFor = 'd';
    _deviceCals = list;
    return list;
  }

  Future<List<GoogleCalendarEventItem>?> _deviceList(
      DateTime from, DateTime to) async {
    final cals = await _deviceCalendars();
    if (cals == null) return null;
    final visible = {
      for (final c in cals)
        if (!_hidden.contains(c.id)) c.id: c,
    };
    final events = await _device.events(visible.keys.toList(), from, to);
    if (events == null) {
      // A partial list must not be cached as the whole month.
      issue = CalendarIssue.error;
      return null;
    }
    final out = <GoogleCalendarEventItem>[];
    final seen = <String, String>{};
    for (final e in events) {
      final c = visible[e.calendarId];
      // The same event can come from two synced calendars on the phone.
      // Two equal events in one calendar are both real: only a copy in
      // another calendar is skipped, and end and place must match too.
      // An all-day event is compared by its dates: calendars give its start
      // in different time zones.
      Object at(DateTime d) => e.allDay
          ? LogicalDateHelper.formatKey(d)
          : d.millisecondsSinceEpoch;
      final sig =
          '${e.title}|${at(e.start)}|${at(e.end)}|${e.location ?? ''}';
      final first = seen[sig];
      if (first != null && first != e.calendarId) continue;
      seen[sig] ??= e.calendarId;
      out.add(GoogleCalendarEventItem(
        id: e.id,
        summary: e.title.trim().isEmpty
            ? tr('Подія без назви', 'Untitled event')
            : e.title.trim(),
        description: e.description,
        // An all-day event is a date, not a moment: its own day, with no
        // time-zone shift. Its end is the day after the last day.
        start: e.allDay
            ? DateTime(e.start.year, e.start.month, e.start.day)
            : e.start.toLocal(),
        end: e.allDay
            ? DateTime(e.end.year, e.end.month, e.end.day)
            : e.end.toLocal(),
        isAllDay: e.allDay,
        location: e.location,
        calendarId: e.calendarId,
        readOnly: c?.readOnly ?? false,
        colorValue: c?.color,
        repeat: e.repeat,
        reminders: e.reminders,
      ));
    }
    return out;
  }

  // ---------------------------------------------------------------- Write

  /// Creates or updates ([existing]) an event. Returns an error text, or null
  /// on success.
  /// [repeat]: null or 'daily' / 'weekly' / 'monthly' / 'yearly'. [reminders]:
  /// minutes before; null keeps the default. [attendees], [addMeet],
  /// [colorId]: Google only.
  Future<String?> save({
    GoogleCalendarEventItem? existing,
    required String title,
    required DateTime start,
    required DateTime end,
    bool allDay = false,
    String? location,
    String? notes,
    String? repeat,
    List<int>? reminders,
    List<String>? attendees,
    bool addMeet = false,
    String? colorId,
  }) async {
    final src = source;
    // All-day: end is exclusive (next day after the last day).
    final s = allDay ? DateTime(start.year, start.month, start.day) : start;
    var e = allDay ? DateTime(end.year, end.month, end.day + 1) : end;
    if (!e.isAfter(s)) {
      // Calendar days: a daylight-saving day has 23 or 25 hours.
      e = allDay
          ? LogicalDateHelper.addDays(s, 1)
          : s.add(const Duration(hours: 1));
    }
    // One occurrence of a series cannot change the series rule.
    final instance = existing?.recurringEventId != null;
    try {
      if (src == CalendarSource.google) {
        final cal = Uri.encodeComponent(existing?.calendarId ?? 'primary');
        final body = googleBody(title, s, e, allDay, location, notes,
            update: existing != null);
        if (!instance) {
          body['recurrence'] = repeat == null
              ? <String>[]
              : ['RRULE:FREQ=${repeat.toUpperCase()}'];
          if (existing == null && repeat == null) body.remove('recurrence');
        }
        if (reminders != null) {
          body['reminders'] = {
            'useDefault': false,
            'overrides': [
              for (final m in reminders.take(5))
                {'method': 'popup', 'minutes': m}
            ],
          };
        }
        if (attendees != null) {
          body['attendees'] = [
            for (final a in attendees) {'email': a}
          ];
        }
        if (colorId != null || existing?.colorId != null) {
          body['colorId'] = colorId;
        }
        if (addMeet && existing?.meetLink == null) {
          body['conferenceData'] = {
            'createRequest': {
              'requestId': 'df${DateTime.now().microsecondsSinceEpoch}',
              'conferenceSolutionKey': {'type': 'hangoutsMeet'},
            },
          };
        }
        final query = [
          'conferenceDataVersion=1',
          if ((attendees ?? const []).isNotEmpty) 'sendUpdates=all',
        ].join('&');
        // A new event gets its id from the app, and the same id until it is
        // saved: a repeat after a timeout (the first POST may have got
        // through) answers 409 instead of making a second event.
        final draftKey = '$cal|$title|${s.toIso8601String()}';
        if (existing == null) {
          if (_draftIds.length >= 64 && !_draftIds.containsKey(draftKey)) {
            _draftIds.remove(_draftIds.keys.first);
          }
          body['id'] = _draftIds[draftKey] ??= newGoogleEventId();
        }
        final res = await _googleSend((headers) => existing == null
            ? _http.post(Uri.parse('$_api/calendars/$cal/events?$query'),
                headers: headers, body: jsonEncode(body))
            : _http.patch(
                Uri.parse(
                    '$_api/calendars/$cal/events/${Uri.encodeComponent(existing.id)}?$query'),
                headers: headers,
                body: jsonEncode(body)));
        if (res == null) {
          return tr('Увійдіть у Google ще раз', 'Sign in to Google again');
        }
        // 409 on a new event with our id: the earlier try made it. That
        // copy may be older (the user edited after a timeout): the latest
        // content goes on top of it.
        var created = false;
        var status = res.statusCode;
        if (existing == null && res.statusCode == 409) {
          final id = body['id'] as String;
          final patch = Map<String, dynamic>.from(body)..remove('id');
          final again = await _googleSend((headers) => _http.patch(
              Uri.parse(
                  '$_api/calendars/$cal/events/${Uri.encodeComponent(id)}?$query'),
              headers: headers,
              body: jsonEncode(patch)));
          if (again == null) {
            return tr('Увійдіть у Google ще раз', 'Sign in to Google again');
          }
          status = again.statusCode;
          created = status >= 200 && status < 300;
        }
        if (created || (res.statusCode >= 200 && res.statusCode < 300)) {
          _draftIds.remove(draftKey);
        }
        if (!created && (res.statusCode < 200 || res.statusCode >= 300)) {
          // The answer body can hold event text: debug builds only.
          if (kDebugMode) {
            debugPrint('[EXTERNAL CALENDAR SAVE] $status ${res.body}');
          }
          return tr('Google відповів помилкою $status',
              'Google returned error $status');
        }
      } else if (src == CalendarSource.device && _mobile) {
        String? calId = existing?.calendarId;
        calId ??= (await _phone.findDeviceSystemCalendar())?.id;
        if (calId == null) {
          return tr('Календар на телефоні не знайдено',
              'No calendar found on the phone');
        }
        final draft = DeviceEventDraft(
          calendarId: calId,
          title: title,
          description: notes,
          location: location,
          allDay: allDay,
          start: s,
          // All-day: the day after the last day, as the package wants.
          end: e,
          repeat: repeat,
          reminders: reminders,
        );
        // An edit of an event the user deleted meanwhile is refused, not
        // turned into a new event.
        final ok = existing == null
            ? await _device.createEvent(draft) != null
            : await _device.updateEvent(existing.id, draft) ==
                DeviceUpdateResult.updated;
        if (!ok) {
          return tr('Не вдалося зберегти подію', 'Could not save the event');
        }
      } else {
        return tr('Календар не підключено', 'No calendar connected');
      }
    } catch (err) {
      ErrorLog.note('EXTERNAL CALENDAR SAVE', err);
      return tr(
          'Немає зʼєднання з календарем', 'No connection to the calendar');
    }
    // Saved: the sheet closes now; events reload in the background.
    unawaited(_reloadAround([
      (start, end),
      if (existing?.start != null)
        (existing!.start!, existing.end ?? existing.start!),
    ]));
    return null;
  }

  /// Deletes an event. Returns an error text or null on success.
  Future<String?> delete(GoogleCalendarEventItem event) async {
    final src = source;
    try {
      if (src == CalendarSource.google) {
        final cal = Uri.encodeComponent(event.calendarId ?? 'primary');
        final res = await _googleSend((headers) => _http.delete(
            Uri.parse(
                '$_api/calendars/$cal/events/${Uri.encodeComponent(event.id)}'),
            headers: headers));
        if (res == null) {
          return tr('Увійдіть у Google ще раз', 'Sign in to Google again');
        }
        if (res.statusCode != 204 &&
            res.statusCode != 200 &&
            res.statusCode != 410) {
          return tr('Google відповів помилкою ${res.statusCode}',
              'Google returned error ${res.statusCode}');
        }
      } else if (src == CalendarSource.device && _mobile) {
        if (!await _device.deleteEvent(event.id)) {
          return tr('Не вдалося видалити подію', 'Could not delete the event');
        }
      } else {
        return tr('Календар не підключено', 'No calendar connected');
      }
    } catch (err) {
      ErrorLog.note('EXTERNAL CALENDAR DELETE', err);
      return tr(
          'Немає зʼєднання з календарем', 'No connection to the calendar');
    }
    // Saved: the sheet closes now; events reload in the background.
    final day = event.start ?? LogicalDateHelper.currentLogicalDate();
    unawaited(_reloadAround([(day, event.end ?? day)]));
    return null;
  }

  // ------------------------------------------------ done marks in the plan
  static const _doneKey = 'calendar_events_done_v1';
  Set<String> _done = {};
  bool _doneLoaded = false;

  /// Calendar events shown in the day plan can be ticked like plan items.
  /// The mark stays on this device only (the calendar itself is not
  /// changed). [day] is the plan day 'YYYY-MM-DD'.
  bool isDone(String day, String eventId) => _done.contains('$day|$eventId');

  Future<void> loadDone() async {
    if (_doneLoaded) return;
    final p = await SharedPreferences.getInstance();
    _done = (p.getStringList(_doneKey) ?? const []).toSet();
    _doneLoaded = true;
    notifyListeners();
  }

  Future<void> toggleDone(String day, String eventId) async {
    await loadDone();
    final k = '$day|$eventId';
    _done.contains(k) ? _done.remove(k) : _done.add(k);
    // Keep about two months of marks.
    final cutoff = DateTime.now().subtract(const Duration(days: 62));
    _done.removeWhere((e) {
      final d = DateTime.tryParse(e.split('|').first);
      return d != null && d.isBefore(cutoff);
    });
    final p = await SharedPreferences.getInstance();
    await p.setStringList(_doneKey, _done.toList());
    notifyListeners();
  }

  /// Called after the app wrote an event in another way (plan sync): the
  /// cached months are stale. Reloads now only if a calendar is on screen;
  /// otherwise the next open loads fresh data.
  void markChanged(DateTime day) {
    if (source == CalendarSource.none) return;
    // Only the month of the change is stale; the other months stay.
    final m = DateTime(day.year, day.month, 1);
    _loadedMonths.remove(_monthKey(m));
    if (hasListeners) unawaited(_reloadMonth(m));
  }

  /// One month again, with one request per calendar.
  Future<void> _reloadMonth(DateTime month) {
    final m = DateTime(month.year, month.month, 1);
    return _loadOnce(m, DateTime(m.year, m.month + 1, 1), [m]);
  }

  /// Every month of [spans], a year at most (an endless end date).
  @visibleForTesting
  static Set<DateTime> monthsOf(List<(DateTime, DateTime)> spans) => {
        for (final (a, b) in spans) ...[
          DateTime(a.year, a.month, 1),
          for (var i = 1;
              i < 12 && !DateTime(a.year, a.month + i, 1).isAfter(b);
              i++)
            DateTime(a.year, a.month + i, 1),
        ],
      };

  /// After the app saved or deleted an event: reloads the months of its new
  /// and old days, at the same time.
  Future<void> _reloadAround(List<(DateTime, DateTime)> spans) async {
    final months = monthsOf(spans);
    for (final m in months) {
      _loadedMonths.remove(_monthKey(m));
    }
    await Future.wait(months.map(_reloadMonth));
  }
}
