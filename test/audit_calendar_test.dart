import 'dart:convert';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/external_calendar_service.dart';
import 'package:daily_tracker_app/data/services/google_calendar_rest.dart';
import 'package:daily_tracker_app/data/services/google_token_manager.dart';
import 'package:daily_tracker_app/data/services/phone_calendar_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Calendar fixes from the 4 Dec 2026 audit.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LogicalDateHelper.clock = () => DateTime(2026, 10, 21, 12);
  });

  tearDown(() async {
    ExternalCalendarService.freshFor = const Duration(minutes: 5);
    LogicalDateHelper.clock = DateTime.now;
    ExternalCalendarService.httpForTest = null;
    ExternalCalendarService.tokenForTest = null;
    GoogleCalendarRest.resetForTest();
    GoogleCalendarRest.backoffScale = 1;
    GoogleTokenManager().forgetGood();
    await SettingsService().saveSettings(SettingsService()
        .cachedSettings
        .copyWith(calendarSyncTarget: 'none', googleCalendarSync: false));
  });

  test('a calendar that fails (503) keeps its events', () async {
    final s = SettingsService();
    await s.saveSettings(s.cachedSettings.copyWith(
      calendarSyncTarget: 'google',
      googleCalendarSync: true,
      googleCalendarConnected: true,
      googleCalendarEmail: 'user@gmail.com',
      googleCalendarAccessToken: 't',
    ));
    var workFails = false;
    Map<String, dynamic> ev(String id, String title) => {
          'id': id,
          'summary': title,
          'start': {'dateTime': '2026-10-21T15:00:00+03:00'},
          'end': {'dateTime': '2026-10-21T16:00:00+03:00'},
        };
    ExternalCalendarService.tokenForTest = (_) async => 't';
    ExternalCalendarService.httpForTest = MockClient((r) async {
      final p = r.url.path;
      if (p.contains('calendarList')) {
        return http.Response(
            jsonEncode({
              'items': [
                {'id': 'primary', 'primary': true, 'accessRole': 'owner'},
                {'id': 'work', 'accessRole': 'owner', 'summary': 'Work', 'selected': true},
              ]
            }),
            200);
      }
      if (p.contains('/calendars/work/')) {
        if (workFails) return http.Response('busy', 503);
        return http.Response(jsonEncode({'items': [ev('w1', 'Work call')]}), 200);
      }
      return http.Response(jsonEncode({'items': [ev('p1', 'Gym')]}), 200);
    });
    final cal = ExternalCalendarService();
    final day = DateTime(2026, 10, 21);
    await cal.ensureMonth(day, force: true);
    expect(cal.eventsOn(day).map((e) => e.summary), containsAll(['Gym', 'Work call']));

    workFails = true;
    // The month was loaded a moment ago: allow the reload this test needs.
    ExternalCalendarService.freshFor = Duration.zero;
    await cal.ensureMonth(day, force: true);
    expect(cal.eventsOn(day).map((e) => e.summary),
        containsAll(['Gym', 'Work call']),
        reason: 'an error is not "no events"');
    await pumpEventQueue(times: 50);
  });

  test('reopening the calendar right away fetches nothing again', () async {
    final s = SettingsService();
    await s.saveSettings(s.cachedSettings.copyWith(
      calendarSyncTarget: 'google',
      googleCalendarSync: true,
      googleCalendarConnected: true,
      googleCalendarEmail: 'user2@gmail.com',
      googleCalendarAccessToken: 't',
    ));
    var eventLists = 0;
    ExternalCalendarService.tokenForTest = (_) async => 't';
    ExternalCalendarService.httpForTest = MockClient((r) async {
      if (r.url.path.contains('calendarList')) {
        return http.Response(
            jsonEncode({
              'items': [
                {'id': 'primary', 'primary': true, 'accessRole': 'owner'},
              ]
            }),
            200);
      }
      eventLists++;
      return http.Response(jsonEncode({'items': []}), 200);
    });
    final cal = ExternalCalendarService();
    final day = DateTime(2026, 11, 10);
    await cal.ensureMonth(day, force: true);
    await pumpEventQueue(times: 50);
    final first = eventLists;
    expect(first, greaterThan(0));
    await cal.ensureMonth(day, force: true);
    await pumpEventQueue(times: 50);
    expect(eventLists, first, reason: 'a fresh month is not fetched again');
  });

  test('new Google event ids use base32hex letters only', () {
    final id = ExternalCalendarService.newGoogleEventId();
    expect(id, matches(RegExp(r'^[0-9a-v]{26}$')));
    expect(ExternalCalendarService.newGoogleEventId(), isNot(id));
  });

  test('rate limits: 429 and 403 rateLimitExceeded, not other 403', () {
    expect(GoogleCalendarRest.isRateLimited(429, ''), isTrue);
    expect(GoogleCalendarRest.isRateLimited(403, '{"reason":"rateLimitExceeded"}'),
        isTrue);
    expect(GoogleCalendarRest.isRateLimited(403, '{"reason":"forbidden"}'), isFalse);
  });

  test('upsert waits and tries again after a 429', () async {
    var calls = 0;
    GoogleCalendarRest.backoffScale = 0;
    GoogleCalendarRest.useClientForTest(MockClient((r) async {
      calls++;
      if (calls == 1) return http.Response('slow down', 429);
      return http.Response(jsonEncode({'id': 'abc123'}), 200);
    }), token: (_) async => 't');
    final id = await GoogleCalendarRest().upsert(
        token: 't', fixedId: 'abc123', payload: {'summary': 'x'});
    expect(id, 'abc123');
    expect(calls, 2);
  });

  test('Samsung account types by package, not by "sec" anywhere', () {
    expect(PhoneCalendarService.isSamsungAccountType('com.osp.app.signin'), isTrue);
    expect(PhoneCalendarService.isSamsungAccountType('com.samsung.android.exchange'),
        isTrue);
    expect(PhoneCalendarService.isSamsungAccountType('com.example.secure'), isFalse);
    expect(PhoneCalendarService.isSamsungAccountType('com.google'), isFalse);
  });
}
