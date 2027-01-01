import 'dart:async';
import 'dart:convert';

import 'package:daily_tracker_app/data/services/google_token_manager.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final calls = <String>[];
  late FutureOr<http.Response> Function(http.Request) answer;

  http.Response fresh() => http.Response(
      jsonEncode({'access_token': 'new', 'expires_in': 3599}), 200);

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    calls.clear();
    GoogleTokenManager.httpForTest = MockClient((r) async {
      calls.add('${r.method} ${r.url.host}');
      return answer(r);
    });
    GoogleTokenManager().forgetGood();
    await SettingsService().getSettings();
    await SettingsService().saveSettings(
      SettingsService().cachedSettings.copyWith(
        googleCalendarConnected: true,
        googleCalendarEmail: 'a@b.c',
        googleCalendarAccessToken: 'old',
        googleCalendarRefreshToken: 'refresh',
      ),
    );
  });
  tearDown(() => GoogleTokenManager.httpForTest = null);

  Future<String?> refresh() => GoogleTokenManager()
      .getValidAccessToken(forceRefresh: true, rejected: 'old');
  String? saved() => SettingsService().cachedSettings.googleCalendarAccessToken;
  String? savedRefresh() =>
      SettingsService().cachedSettings.googleCalendarRefreshToken;

  test('a refresh saves the new token and is trusted', () async {
    late Map<String, String> body;
    answer = (r) {
      body = r.bodyFields;
      return fresh();
    };
    expect(await refresh(), 'new');
    expect(saved(), 'new');
    expect(body['grant_type'], 'refresh_token');
    expect(body['refresh_token'], 'refresh');
    expect(await GoogleTokenManager().getValidAccessToken(), 'new');
    expect(calls, ['POST oauth2.googleapis.com']);
  });

  test('parallel callers share one refresh', () async {
    final gate = Completer<http.Response>();
    answer = (_) => gate.future;
    final all = Future.wait([refresh(), refresh(), refresh()]);
    await pumpEventQueue();
    gate.complete(fresh());
    expect(await all, ['new', 'new', 'new']);
    expect(calls, hasLength(1));
  });

  test('a newer saved token is used without a request', () async {
    answer = (_) => fresh();
    expect(
        await GoogleTokenManager()
            .getValidAccessToken(forceRefresh: true, rejected: 'older'),
        'old');
    expect(calls, isEmpty);
  });

  test('a busy Google server does not cost the token', () async {
    for (final code in [429, 503]) {
      calls.clear();
      answer = (_) => http.Response('', code);
      expect(await GoogleTokenManager().getValidAccessToken(), 'old');
      expect(calls, ['GET www.googleapis.com']);
    }
  });

  test('invalid_grant clears both tokens', () async {
    answer = (_) => http.Response(
        '{"error":"invalid_grant","error_description":"Token has been expired or revoked."}',
        400);
    expect(await refresh(), isNull);
    expect(saved() ?? '', isEmpty);
    expect(savedRefresh() ?? '', isEmpty);
  });

  test('a server error keeps the refresh token', () async {
    answer = (_) => http.Response('{"error":"internal_failure"}', 500);
    expect(await refresh(), isNull);
    expect(savedRefresh(), 'refresh');
    expect(GoogleTokenManager().hasGoodToken, isFalse);
  });

  test('offline: the old token comes back, but is not trusted', () async {
    answer = (_) => throw http.ClientException('offline');
    expect(await refresh(), 'old');
    expect(savedRefresh(), 'refresh');
    expect(GoogleTokenManager().hasGoodToken, isFalse);
  });

  test('an old token is tested first and refreshed after a 401', () async {
    answer = (r) => r.method == 'GET' ? http.Response('{}', 401) : fresh();
    expect(await GoogleTokenManager().getValidAccessToken(), 'new');
    expect(calls, ['GET www.googleapis.com', 'POST oauth2.googleapis.com']);
  });
}
