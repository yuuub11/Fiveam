import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:daily_tracker_app/data/services/calendar_outbox.dart';
import 'package:daily_tracker_app/data/services/external_calendar_service.dart';
import 'package:daily_tracker_app/data/services/google_calendar_rest.dart';
import 'package:daily_tracker_app/data/services/loopback_redirect.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Errors in the form Google sends them.
http.Response googleError(int code, String reason) => http.Response(
      jsonEncode({
        'error': {
          'code': code,
          'message': reason,
          'errors': [
            {'domain': 'usageLimits', 'reason': reason, 'message': reason},
          ],
        },
      }),
      code,
    );

http.Response json(Object body) => http.Response.bytes(
    utf8.encode(jsonEncode(body)), 200,
    headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    GoogleCalendarRest.backoffScale = 0;
  });
  tearDown(() {
    GoogleCalendarRest.resetForTest();
    GoogleCalendarRest.backoffScale = 1;
    ExternalCalendarService.httpForTest = null;
    ExternalCalendarService.tokenForTest = null;
    ExternalCalendarService.freshFor = const Duration(minutes: 5);
    ExternalCalendarService().reset();
  });

  group('delete by tag', () {
    late List<String> events;
    var lists = 0;

    Future<int> run({
      http.Response? Function(http.Request r)? first,
      bool stuck = false,
      void Function(bool fresh)? onToken,
    }) {
      lists = 0;
      GoogleCalendarRest.useClientForTest(MockClient((r) async {
        final other = first?.call(r);
        if (other != null) return other;
        if (r.method == 'GET') {
          lists++;
          return json({
            'items': [for (final id in events.take(250)) {'id': id}],
          });
        }
        if (stuck) return googleError(403, 'forbidden');
        events.remove(r.url.pathSegments.last);
        return http.Response('', 204);
      }), token: (fresh) async {
        onToken?.call(fresh);
        return fresh ? 'fresh' : 'tok';
      });
      return GoogleCalendarRest().deleteTagged('habit:h');
    }

    test('more than one page is deleted', () async {
      events = [for (var i = 0; i < 260; i++) 'ev$i'];
      expect(await run(), 260);
      expect(events, isEmpty);
      expect(lists, 3);
    });

    test('nothing can be deleted: it stops and asks for a retry', () async {
      events = ['ev1'];
      expect(await run(stuck: true), -1);
      expect(lists, 1);
    });

    test('an endless list ends after 40 rounds', () async {
      GoogleCalendarRest.useClientForTest(MockClient((r) async {
        if (r.method != 'GET') return http.Response('', 204);
        lists++;
        return json({
          'items': [
            {'id': 'again'},
          ],
        });
      }), token: (_) async => 't');
      lists = 0;
      expect(await GoogleCalendarRest().deleteTagged('habit:h'), -1);
      expect(lists, 40);
    });

    test('an expired token is refreshed in the middle', () async {
      events = ['ev1', 'ev2'];
      final asked = <bool>[];
      expect(
          await run(
              first: (r) => r.headers['Authorization'] == 'Bearer tok'
                  ? googleError(401, 'authError')
                  : null,
              onToken: asked.add),
          2);
      expect(asked, [false, true]);
    });

    test('a rate limit waits, a refusal does not', () async {
      events = ['ev1'];
      var limited = 1;
      expect(
          await run(
              first: (r) => r.method == 'DELETE' && limited-- > 0
                  ? googleError(403, 'rateLimitExceeded')
                  : null),
          1);
    });
  });

  group('write', () {
    Future<(String?, int)> upsert(http.Response Function(int call) answer) async {
      var calls = 0;
      GoogleCalendarRest.useClientForTest(
          MockClient((_) async => answer(++calls)),
          token: (_) async => 'tok');
      final id = await GoogleCalendarRest()
          .upsert(token: 'tok', fixedId: 'abcde', payload: {'summary': 'x'});
      return (id, calls);
    }

    test('refused for good: one request', () async {
      expect(await upsert((_) => googleError(400, 'invalid')), (null, 1));
      expect(await upsert((_) => googleError(403, 'forbidden')), (null, 1));
    });

    test('rate limit: three requests at most', () async {
      expect(await upsert((_) => googleError(429, 'rateLimitExceeded')),
          (null, 3));
      expect(
          await upsert((n) => n == 1
              ? googleError(403, 'userRateLimitExceeded')
              : json({'id': 'abcde'})),
          ('abcde', 2));
    });

  });

  testWidgets('a hung request ends after its time limit', (t) async {
    GoogleCalendarRest.useClientForTest(
        MockClient((_) => Completer<http.Response>().future),
        token: (_) async => 'tok');
    String? id = 'waiting';
    unawaited(GoogleCalendarRest()
        .upsert(token: 'tok', fixedId: 'abcde', payload: {'summary': 'x'})
        .then((v) => id = v));
    await t.pump(const Duration(seconds: 5));
    expect(id, 'waiting');
    await t.pump(const Duration(seconds: 30));
    expect(id, isNull);
  });

  group('read', () {
    final cal = ExternalCalendarService();

    Future<void> connect(
        FutureOr<http.Response> Function(http.Request r) events) async {
      final s = SettingsService();
      await s.getSettings();
      await s.saveSettings(s.cachedSettings.copyWith(
        calendarSyncTarget: 'google',
        googleCalendarSync: true,
        googleCalendarConnected: true,
        googleCalendarEmail: 'read@gmail.com',
        googleCalendarAccessToken: 't',
      ));
      cal.reset();
      ExternalCalendarService.freshFor = Duration.zero;
      ExternalCalendarService.tokenForTest =
          (fresh) async => fresh ? 'fresh' : 'tok';
      ExternalCalendarService.httpForTest = MockClient((r) async {
        if (r.url.path.contains('calendarList')) {
          return json({
            'items': [
              {'id': 'primary', 'primary': true, 'accessRole': 'owner'},
            ],
          });
        }
        return events(r);
      });
    }

    Map<String, dynamic> event(String id, {String? status}) => {
          'id': id,
          'summary': id,
          'status': ?status,
          'start': {'dateTime': '2026-10-21T15:00:00Z'},
          'end': {'dateTime': '2026-10-21T16:00:00Z'},
        };
    final day = DateTime(2026, 10, 21);
    List<String> on(DateTime d) => [for (final e in cal.eventsOn(d)) e.summary];

    test('every page is read, cancelled events are left out', () async {
      await connect((r) => switch (r.url.queryParameters['pageToken']) {
            null => json({
                'items': [event('one')],
                'nextPageToken': 'a+b/=',
              }),
            'a+b/=' => json({
                'items': [event('two'), event('gone', status: 'cancelled')],
              }),
            _ => googleError(400, 'invalid'),
          });
      await cal.ensureMonth(day, force: true);
      expect(on(day), unorderedEquals(['one', 'two']));
    });

    test('a list without an end is an error, not a month', () async {
      await connect((_) => json({
            'items': [event('one')],
            'nextPageToken': 'more',
          }));
      await cal.ensureMonth(day, force: true);
      expect(on(day), isEmpty);
      expect(cal.issue, CalendarIssue.error);
    });

    test('an expired token is refreshed once', () async {
      final seen = <String>[];
      await connect((r) {
        final auth = r.headers['Authorization']!;
        seen.add(auth);
        return auth == 'Bearer fresh'
            ? json({'items': [event('one')]})
            : googleError(401, 'authError');
      });
      await cal.ensureMonth(day, force: true);
      expect(on(day), ['one']);
      expect(seen.first, 'Bearer tok');
      expect(seen, contains('Bearer fresh'));
    });

    test('the end date of an all-day event is not part of it', () async {
      await connect((_) => json({
            'items': [
              {
                'id': 'trip',
                'summary': 'trip',
                'start': {'date': '2026-10-24'},
                'end': {'date': '2026-10-26'},
              },
            ],
          }));
      await cal.ensureMonth(day, force: true);
      expect(on(DateTime(2026, 10, 23)), isEmpty);
      expect(on(DateTime(2026, 10, 24)), ['trip']);
      expect(on(DateTime(2026, 10, 25)), ['trip']);
      expect(on(DateTime(2026, 10, 26)), isEmpty);
    });

    test('an answer for the old account does not come back', () async {
      final gate = Completer<http.Response>();
      await connect((_) => gate.future);
      final load = cal.ensureMonth(day, force: true);
      await pumpEventQueue();
      cal.reset();
      gate.complete(json({'items': [event('old account')]}));
      await load;
      expect(on(day), isEmpty);
    });
  });

  test('a queued change keeps its first time and lets the others go first',
      () async {
    final box = CalendarOutbox()
      ..addWrite('bad')
      ..addWrite('good')
      ..addDelete('evbad', slotId: 's1', day: '2026-10-21')
      ..addDelete('evgood', slotId: 's2', day: '2026-10-21');
    final at = box.deletes['evbad']!.at;
    await Future<void>.delayed(const Duration(milliseconds: 5));
    box
      ..addWrite('bad', retry: true)
      ..addDelete('evbad', slotId: 's1', day: '2026-10-21', retry: true);
    expect(box.writes, ['good', 'bad']);
    expect(box.deletes.keys, ['evgood', 'evbad']);
    expect(box.deletes['evbad']!.at, at);
    // An edit of the item is a new change.
    box.addDelete('evbad', slotId: 's1', day: '2026-10-21');
    expect(box.deletes['evbad']!.at, greaterThan(at));
    await box.saved;
  });

  test('only the redirect to this computer ends a sign-in', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((r) async {
      r.response.statusCode = isLoopbackRedirect(r, '/cb') ? 200 : 404;
      await r.response.close();
    });

    Future<int> send(String request) async {
      final s = await Socket.connect('127.0.0.1', server.port);
      s.write('$request\r\nConnection: close\r\n\r\n');
      final text = await utf8.decodeStream(s);
      s.destroy();
      return int.parse(text.split(' ')[1]);
    }

    expect(await send('GET /cb?code=1 HTTP/1.1\r\nHost: localhost:80'), 200);
    expect(await send('GET /cb HTTP/1.1\r\nHost: 127.0.0.1:80'), 200);
    expect(await send('GET /cb HTTP/1.1\r\nHost: evil.example'), 404);
    expect(await send('GET /cb HTTP/1.1\r\nHost: localhost.evil.example'), 404);
    expect(await send('GET /other HTTP/1.1\r\nHost: localhost'), 404);
    expect(await send('POST /cb HTTP/1.1\r\nHost: localhost'), 404);
  });
}
