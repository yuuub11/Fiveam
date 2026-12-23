import 'dart:async';
import 'google_scopes.dart';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/config/app_config.dart';
import 'google_mobile_sign_in.dart';
import 'web_google_token.dart';
import 'settings_service.dart';
import '../../core/utils/error_log.dart';

/// The one owner of the Google Calendar access token. All calendar code
/// (plan sync, the calendar screen) asks here, so there is one cache and
/// one refresh at a time.
class GoogleTokenManager {
  static const _silentTimeout = Duration(seconds: 20);

  static final GoogleTokenManager _instance = GoogleTokenManager._internal();
  factory GoogleTokenManager() => _instance;
  GoogleTokenManager._internal();

  late final http.Client _defaultHttp = http.Client();

  @visibleForTesting
  static http.Client? httpForTest;
  http.Client get _http => httpForTest ?? _defaultHttp;
  static const Duration _networkTimeout = Duration(seconds: 12);

  static void _log(String message) {
    if (kDebugMode) debugPrint(message);
  }

  /// The token known to work and until when (Google tokens live 60 min).
  String? _goodToken;
  DateTime? _goodUntil;
  Future<String?>? _tokenInFlight;
  Future<String?>? _refreshInFlight;

  /// Saved "token works until" stamp, so the next app start sends no test
  /// request. Holds a hash of the token, not the token.
  static const _goodStampKey = 'google_calendar_token_good_v1';

  static String _tokenHash(String token) =>
      sha256.convert(utf8.encode(token)).toString().substring(0, 16);

  void markGood(String token, Duration life) {
    _goodToken = token;
    _goodUntil = DateTime.now().add(life);
    final stamp = '${_tokenHash(token)}|${_goodUntil!.millisecondsSinceEpoch}';
    unawaited(SharedPreferences.getInstance()
        .then((p) => p.setString(_goodStampKey, stamp))
        .catchError((Object _) => false));
  }

  /// True when an earlier run saw [token] work and it is still in time.
  Future<bool> _savedGood(String token) async {
    try {
      final p = await SharedPreferences.getInstance();
      final parts = (p.getString(_goodStampKey) ?? '').split('|');
      if (parts.length != 2 || parts[0] != _tokenHash(token)) return false;
      final until = int.tryParse(parts[1]);
      if (until == null) return false;
      final at = DateTime.fromMillisecondsSinceEpoch(until);
      if (!DateTime.now().isBefore(at)) return false;
      _goodToken = token;
      _goodUntil = at;
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Tests: true while a token is cached in memory as working.
  @visibleForTesting
  bool get hasGoodToken => _goodToken != null;

  void forgetGood() {
    _goodToken = null;
    _goodUntil = null;
    unawaited(SharedPreferences.getInstance()
        .then((p) => p.remove(_goodStampKey))
        .catchError((Object _) => false));
  }

  /// A valid access token, refreshed when expired. Parallel calls share one
  /// refresh. [forceRefresh]: the token just got a 401; [rejected]: that
  /// token, so a newer saved one is used without a second refresh.
  Future<String?> getValidAccessToken(
      {bool forceRefresh = false, String? rejected}) {
    final token = SettingsService().cachedSettings.googleCalendarAccessToken;
    if (forceRefresh) {
      if (rejected != null &&
          token != null &&
          token.isNotEmpty &&
          token != rejected) {
        return Future.value(token);
      }
      forgetGood();
      // Not the shared check: it may test (and return) the token that just
      // got a 401. Forced calls share one refresh among themselves.
      return _refreshInFlight ??=
          _resolveAccessToken(test: false, rejected: token)
              .whenComplete(() => _refreshInFlight = null);
    } else if (token != null &&
        token == _goodToken &&
        _goodUntil != null &&
        DateTime.now().isBefore(_goodUntil!)) {
      return Future.value(token);
    }
    // A refresh runs already: its new token is the answer. A parallel check
    // would test the old token that just got a 401.
    final refreshing = _refreshInFlight;
    if (refreshing != null) return refreshing;
    return _tokenInFlight ??= _resolveAccessToken(test: true)
        .whenComplete(() => _tokenInFlight = null);
  }

  /// [rejected]: a token Google just refused (401). It is never returned
  /// or marked good again.
  Future<String?> _resolveAccessToken(
      {required bool test, String? rejected}) async {
    final settings = SettingsService().cachedSettings;
    var token = settings.googleCalendarAccessToken;
    final refreshToken = settings.googleCalendarRefreshToken;
    // The account this refresh is for: another account connected meanwhile
    // must not get its token.
    final email = settings.googleCalendarEmail;
    // Offline: every step fails the same way. The caller must see a load
    // error, not a "sign in" prompt.
    var networkFailed = false;
    bool isNetworkError(Object e) =>
        e is SocketException || e is TimeoutException || e is http.ClientException;

    // 1. A saved token of unknown age: one test, then trusted for a while.
    // An earlier run may have tested it already (saved stamp): no request.
    if (test && token != null && token.isNotEmpty) {
      if (await _savedGood(token)) return token;
      try {
        final testRes = await _http.get(
          Uri.parse(
              'https://www.googleapis.com/calendar/v3/users/me/calendarList?maxResults=1'),
          headers: {'Authorization': 'Bearer $token'},
        ).timeout(_networkTimeout);

        if (testRes.statusCode == 200) {
          // A refresh or a disconnect may have changed the token during
          // the test: an old token must not become "good" again.
          if (SettingsService().cachedSettings.googleCalendarAccessToken !=
              token) {
            return SettingsService().cachedSettings.googleCalendarAccessToken;
          }
          // Another request got a 401 with this token: its refresh decides.
          final refreshing = _refreshInFlight;
          if (refreshing != null) return await refreshing;
          markGood(token, const Duration(minutes: 20));
          return token;
        }
        rejected = token;
      } catch (e) {
        if (isNetworkError(e)) networkFailed = true;
      }
    }

    // 2. On Android/iOS: refresh without UI (Calendar access granted before)
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      try {
        // The Calendar account, which can differ from the cloud account.
        final email = settings.googleCalendarEmail;
        // The narrow scopes; a connection made before this update holds
        // the full calendar scope, which is still taken without UI.
        var scopes = GoogleScopes.calendar;
        // Play services can hang: without a limit every calendar call
        // waited for it until a restart.
        var fresh = await GoogleMobileSignIn.silentAccessToken(scopes, email: email)
            .timeout(_silentTimeout);
        if (fresh == null) {
          scopes = GoogleScopes.legacyCalendar;
          fresh = await GoogleMobileSignIn.silentAccessToken(scopes, email: email)
              .timeout(_silentTimeout);
        }
        // Play services can hand back the cached token that Google just
        // refused: drop it from the cache and ask once more.
        if (fresh != null && fresh == rejected) {
          await GoogleMobileSignIn.clearToken(fresh);
          fresh = await GoogleMobileSignIn.silentAccessToken(scopes, email: email)
              .timeout(_silentTimeout);
        }
        if (fresh != null && fresh != rejected && await _saveToken(fresh, email)) {
          // Its age is unknown (Play services caches tokens): trust it only
          // briefly; asking again is a local call without UI.
          markGood(fresh, const Duration(minutes: 5));
          return fresh;
        }
      } catch (e) {
        if (isNetworkError(e)) networkFailed = true;
        ErrorLog.note('GOOGLE ANDROID TOKEN REFRESH', e);
      }
    }

    // 2b. Web: no refresh token in the browser. Google Identity Services
    // gives a new token without a screen for the account that allowed
    // Calendar before; when Google needs the user, this is null.
    if (kIsWeb && settings.googleCalendarConnected) {
      try {
        final fresh = await requestWebGoogleToken(
              clientId: AppConfig.googleWebClientId,
              scopes: GoogleScopes.calendar,
              silent: true,
              loginHint: settings.googleCalendarEmail,
            ) ??
            await requestWebGoogleToken(
              clientId: AppConfig.googleWebClientId,
              scopes: GoogleScopes.legacyCalendar,
              silent: true,
              loginHint: settings.googleCalendarEmail,
            );
        if (fresh != null && fresh != rejected && await _saveToken(fresh, email)) {
          markGood(fresh, const Duration(minutes: 50));
          return fresh;
        }
      } catch (e) {
        if (isNetworkError(e)) networkFailed = true;
        ErrorLog.note('GOOGLE WEB TOKEN REFRESH', e);
      }
    }

    // 3. On Desktop: refresh via refreshToken endpoint
    if (refreshToken != null && refreshToken.isNotEmpty) {
      try {
        final refreshRes = await _http.post(
          Uri.parse('https://oauth2.googleapis.com/token'),
          headers: {'Content-Type': 'application/x-www-form-urlencoded'},
          body: {
            'client_id': AppConfig.googleDesktopClientId,
            'client_secret': AppConfig.googleDesktopClientSecret,
            'refresh_token': refreshToken,
            'grant_type': 'refresh_token',
          },
        ).timeout(_networkTimeout);

        if (refreshRes.statusCode >= 200 && refreshRes.statusCode < 300) {
          final resJson = jsonDecode(refreshRes.body) as Map<String, dynamic>;
          final newToken = resJson['access_token'] as String?;
          if (newToken != null &&
              newToken.isNotEmpty &&
              await _saveToken(newToken, email)) {
            final life = resJson['expires_in'] is int
                ? Duration(seconds: (resJson['expires_in'] as int) - 300)
                : const Duration(minutes: 45);
            markGood(newToken, life);
            return newToken;
          }
        } else if (refreshRes.statusCode == 400 &&
            refreshRes.body.contains('invalid_grant')) {
          _log('[GOOGLE TOKEN REFRESH] invalid_grant — clearing dead refresh token');
          final cur = SettingsService().cachedSettings;
          if (cur.googleCalendarRefreshToken == refreshToken &&
              (email == null || email == cur.googleCalendarEmail)) {
            await SettingsService().saveSettings(cur.copyWith(
              googleCalendarAccessToken: '',
              googleCalendarRefreshToken: '',
            ));
          }
          return null;
        }
      } catch (e) {
        if (isNetworkError(e)) networkFailed = true;
        ErrorLog.note('GOOGLE TOKEN REFRESH', e);
      }
    }

    // Not marked good: the next call tests it again once the network is back.
    final saved = SettingsService().cachedSettings.googleCalendarAccessToken;
    if (networkFailed && saved != null && saved.isNotEmpty) return saved;
    return null;
  }

  /// Asks Google to cancel [token] (a refresh token cancels its access
  /// tokens too). Errors are ignored: the local sign-out goes on anyway.
  Future<void> revoke(String token) async {
    try {
      await _http.post(
        Uri.parse('https://oauth2.googleapis.com/revoke'),
        headers: {'Content-Type': 'application/x-www-form-urlencoded'},
        body: {'token': token},
      ).timeout(_networkTimeout);
    } catch (e) {
      ErrorLog.note('GOOGLE TOKEN REVOKE', e);
    }
  }

  /// Stores a new token in the settings as they are now: they may have changed
  /// during the request. False when Calendar was disconnected.
  Future<bool> _saveToken(String token, String? forEmail) async {
    final now = SettingsService().cachedSettings;
    // Disconnect clears both; old installs can have only the email.
    if (!now.googleCalendarConnected &&
        (now.googleCalendarEmail ?? '').isEmpty) {
      return false;
    }
    String norm(String? e) => (e ?? '').trim().toLowerCase();
    if (norm(forEmail).isNotEmpty &&
        norm(forEmail) != norm(now.googleCalendarEmail)) {
      return false;
    }
    await SettingsService()
        .saveSettings(now.copyWith(googleCalendarAccessToken: token));
    return true;
  }
}
