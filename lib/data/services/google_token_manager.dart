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

  String? _goodToken;
  DateTime? _goodUntil;
  Future<String?>? _tokenInFlight;
  Future<String?>? _refreshInFlight;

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

  @visibleForTesting
  bool get hasGoodToken => _goodToken != null;

  void forgetGood() {
    _goodToken = null;
    _goodUntil = null;
    unawaited(SharedPreferences.getInstance()
        .then((p) => p.remove(_goodStampKey))
        .catchError((Object _) => false));
  }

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
      return _refreshInFlight ??=
          _resolveAccessToken(test: false, rejected: token)
              .whenComplete(() => _refreshInFlight = null);
    } else if (token != null &&
        token == _goodToken &&
        _goodUntil != null &&
        DateTime.now().isBefore(_goodUntil!)) {
      return Future.value(token);
    }
    final refreshing = _refreshInFlight;
    if (refreshing != null) return refreshing;
    return _tokenInFlight ??= _resolveAccessToken(test: true)
        .whenComplete(() => _tokenInFlight = null);
  }

  Future<String?> _resolveAccessToken(
      {required bool test, String? rejected}) async {
    final settings = SettingsService().cachedSettings;
    var token = settings.googleCalendarAccessToken;
    final refreshToken = settings.googleCalendarRefreshToken;
    final email = settings.googleCalendarEmail;
    var networkFailed = false;
    bool isNetworkError(Object e) =>
        e is SocketException || e is TimeoutException || e is http.ClientException;

    if (test && token != null && token.isNotEmpty) {
      if (await _savedGood(token)) return token;
      try {
        final testRes = await _http.get(
          Uri.parse(
              'https://www.googleapis.com/calendar/v3/users/me/calendarList?maxResults=1'),
          headers: {'Authorization': 'Bearer $token'},
        ).timeout(_networkTimeout);

        if (testRes.statusCode == 200) {
          if (SettingsService().cachedSettings.googleCalendarAccessToken !=
              token) {
            return SettingsService().cachedSettings.googleCalendarAccessToken;
          }
          final refreshing = _refreshInFlight;
          if (refreshing != null) return await refreshing;
          markGood(token, const Duration(minutes: 20));
          return token;
        }
        if (testRes.statusCode == 429 || testRes.statusCode >= 500) return token;
        rejected = token;
      } catch (e) {
        if (isNetworkError(e)) networkFailed = true;
      }
    }

    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      try {
        final email = settings.googleCalendarEmail;
        var scopes = GoogleScopes.calendar;
        var fresh = await GoogleMobileSignIn.silentAccessToken(scopes, email: email)
            .timeout(_silentTimeout);
        if (fresh == null) {
          scopes = GoogleScopes.legacyCalendar;
          fresh = await GoogleMobileSignIn.silentAccessToken(scopes, email: email)
              .timeout(_silentTimeout);
        }
        if (fresh != null && fresh == rejected) {
          await GoogleMobileSignIn.clearToken(fresh);
          fresh = await GoogleMobileSignIn.silentAccessToken(scopes, email: email)
              .timeout(_silentTimeout);
        }
        if (fresh != null && fresh != rejected && await _saveToken(fresh, email)) {
          markGood(fresh, const Duration(minutes: 5));
          return fresh;
        }
      } catch (e) {
        if (isNetworkError(e)) networkFailed = true;
        ErrorLog.note('GOOGLE ANDROID TOKEN REFRESH', e);
      }
    }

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
          ErrorLog.note('GOOGLE TOKEN invalid_grant', StateError('invalid_grant'));
          await SettingsService().updateSettings((cur) {
            if (cur.googleCalendarRefreshToken == refreshToken &&
                (email == null || email == cur.googleCalendarEmail)) {
              return cur.copyWith(
                googleCalendarAccessToken: '',
                googleCalendarRefreshToken: '',
              );
            }
            return cur;
          });
          return null;
        } else {
          ErrorLog.note(
            'GOOGLE TOKEN HTTP ${refreshRes.statusCode}',
            StateError('http'),
          );
        }
      } catch (e) {
        if (isNetworkError(e)) networkFailed = true;
        ErrorLog.note('GOOGLE TOKEN REFRESH', e);
      }
    }

    final saved = SettingsService().cachedSettings.googleCalendarAccessToken;
    if (networkFailed && saved != null && saved.isNotEmpty) return saved;
    return null;
  }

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

  Future<bool> _saveToken(String token, String? forEmail) async {
    var saved = false;
    await SettingsService().updateSettings((now) {
      if (!now.googleCalendarConnected &&
          (now.googleCalendarEmail ?? '').isEmpty) {
        return now;
      }
      String norm(String? e) => (e ?? '').trim().toLowerCase();
      if (norm(forEmail).isNotEmpty &&
          norm(forEmail) != norm(now.googleCalendarEmail)) {
        return now;
      }
      saved = true;
      return now.copyWith(googleCalendarAccessToken: token);
    });
    return saved;
  }
}
