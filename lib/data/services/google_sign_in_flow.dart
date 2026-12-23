import 'dart:async';
import 'google_scopes.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random;

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/app_config.dart';
import '../../core/localization/app_strings.dart';
import 'google_mobile_sign_in.dart';
import 'settings_service.dart';
import 'web_google_token.dart';

/// Result of an official Google Sign-In attempt
class GoogleAuthResult {
  final bool isSuccess;
  final bool isCancelled;
  final String? email;
  final String? displayName;
  final String? accessToken;
  final String? refreshToken;
  final String? errorMessage;

  const GoogleAuthResult({
    required this.isSuccess,
    this.isCancelled = false,
    this.email,
    this.displayName,
    this.accessToken,
    this.refreshToken,
    this.errorMessage,
  });

  factory GoogleAuthResult.success({
    required String email,
    String? displayName,
    String? accessToken,
    String? refreshToken,
  }) =>
      GoogleAuthResult(
        isSuccess: true,
        email: email,
        displayName: displayName,
        accessToken: accessToken,
        refreshToken: refreshToken,
      );

  factory GoogleAuthResult.cancelled() => const GoogleAuthResult(
        isSuccess: false,
        isCancelled: true,
      );

  factory GoogleAuthResult.error(String message) => GoogleAuthResult(
        isSuccess: false,
        errorMessage: message,
      );
}

/// GoogleCalendarService.connectGoogleCalendar.
typedef ConnectGoogleAccount = Future<bool> Function({
  required String email,
  String? displayName,
  String? accessToken,
  String? refreshToken,
});

/// Google sign-in for Calendar: account chooser (Android/iOS), popup (web) or
/// loopback browser flow (desktop).
class GoogleSignInFlow {
  static final GoogleSignInFlow _instance = GoogleSignInFlow._internal();
  factory GoogleSignInFlow() => _instance;
  GoogleSignInFlow._internal();

  late final http.Client _http = http.Client();
  static const Duration _networkTimeout = Duration(seconds: 12);

  static void _log(String message) {
    if (kDebugMode) debugPrint(message);
  }

  /// Shows the Google account chooser. [connect] saves the signed-in account.
  Future<GoogleAuthResult> signIn(
      {required ConnectGoogleAccount connect,
      bool chooseAccount = false}) async {
    // Web uses the Google Identity popup (client id from web/index.html),
    // the same flow as Android/iOS. Windows/macOS use the loopback flow.
    if (kIsWeb) {
      return _signInWebGoogle(connect, chooseAccount: chooseAccount);
    }
    if (!Platform.isAndroid && !Platform.isIOS) {
      return _signInDesktopGoogle(connect);
    }

    try {
      // The account chooser always shows (the last account is forgotten).
      const scopes = GoogleScopes.calendar;
      final account =
          await GoogleMobileSignIn.chooseAccount(scopeHint: scopes);
      if (account == null) {
        return GoogleAuthResult.cancelled();
      }
      // google_sign_in 7: sign-in gives no access token; Calendar access is
      // a separate consent step (no UI when it was granted before).
      final String accessToken;
      try {
        final authz =
            await account.authorizationClient.authorizationForScopes(scopes) ??
                await account.authorizationClient.authorizeScopes(scopes);
        accessToken = authz.accessToken;
      } on GoogleSignInException catch (e) {
        if (GoogleMobileSignIn.isCancel(e)) return GoogleAuthResult.cancelled();
        rethrow;
      }
      final email = account.email.trim();
      final displayName = (account.displayName?.trim().isNotEmpty ?? false)
          ? account.displayName!.trim()
          : email.split('@').first;

      if (!await connect(
        email: email,
        displayName: displayName,
        accessToken: accessToken,
      )) {
        return GoogleAuthResult.error(_notConnected);
      }

      return GoogleAuthResult.success(
        email: email,
        displayName: displayName,
        accessToken: accessToken,
      );
    } catch (e) {
      _log('[OFFICIAL GOOGLE SIGN-IN ERROR] $e');
      return GoogleAuthResult.error(explainSignInError(e));
    }
  }

  static String get _notConnected => tr(
      'Не вдалося підключити календар. Спробуйте ще раз.',
      'Could not connect the calendar. Try again.');

  /// The local server of the sign-in that waits now. A new sign-in closes it:
  /// the old browser tab may be gone.
  static HttpServer? _waiting;

  /// Web sign-in: Google Identity Services token popup. The email is read
  /// from the primary calendar id, so the People API is not needed.
  Future<GoogleAuthResult> _signInWebGoogle(
      ConnectGoogleAccount connect,
      {bool chooseAccount = false}) async {
    try {
      final token = await requestWebGoogleToken(
        clientId: AppConfig.googleWebClientId,
        scopes: GoogleScopes.calendar,
        chooseAccount: chooseAccount,
      );
      if (token == null) return GoogleAuthResult.cancelled();
      final res = await _http.get(
        Uri.parse(
            'https://www.googleapis.com/calendar/v3/users/me/calendarList/primary'),
        headers: {'Authorization': 'Bearer $token'},
      ).timeout(_networkTimeout);
      if (res.statusCode != 200) {
        // No server body in the text: it is shown to the user.
        debugPrint('[GOOGLE CALENDAR CHECK] ${res.statusCode}');
        return GoogleAuthResult.error(tr(
            'Google Календар не відповів (${res.statusCode}). Спробуйте пізніше.',
            'Google Calendar did not answer (${res.statusCode}). Try again later.'));
      }
      final email =
          ((jsonDecode(res.body) as Map<String, dynamic>)['id'] as String? ??
                  '')
              .trim();
      if (!email.contains('@')) {
        return GoogleAuthResult.error(tr('Не вдалося визначити пошту акаунта',
            'Could not get the account email'));
      }
      final name = email.split('@').first;
      if (!await connect(
          email: email, displayName: name, accessToken: token)) {
        return GoogleAuthResult.error(_notConnected);
      }
      return GoogleAuthResult.success(
          email: email, displayName: name, accessToken: token);
    } catch (e) {
      _log('[WEB GOOGLE SIGN-IN ERROR] $e');
      return GoogleAuthResult.error(explainSignInError(e));
    }
  }

  /// The page the browser shows after desktop sign-in, in the app design. The
  /// cloud sign-in uses it too.
  static String authResultPage(
          {required bool ok, required String title, required String text}) =>
      _authResultPage(ok: ok, title: title, text: text);

  static String _authResultPage(
      {required bool ok, required String title, required String text}) {
    const esc = HtmlEscape();
    final accent = ok ? '#34D399' : '#E05A6D';
    final pill = ok ? '#122921' : '#2C161B';
    final icon = ok
        ? '<path d="M5 12.5l4.5 4.5L19 7.5"/>'
        : '<path d="M7 7l10 10M17 7L7 17"/>';
    final lang = SettingsService().cachedSettings.language == 'en' ? 'en' : 'uk';
    return '''<!DOCTYPE html>
<html lang="$lang"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Fiveam</title>
<style>
*{box-sizing:border-box}
body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;
background:#0E1014;color:#F3F4F6;padding:24px;
font-family:Geist,"Segoe UI Variable","Segoe UI",system-ui,-apple-system,sans-serif}
.card{width:100%;max-width:400px;background:#15181E;border:1px solid #2A303C;
border-radius:16px;padding:28px 24px;text-align:center}
.brand{display:inline-flex;align-items:center;gap:8px;font-size:13px;font-weight:500;
color:#8E96A4;margin-bottom:22px}
.logo{width:24px;height:24px;display:block}
.icon{width:48px;height:48px;border-radius:14px;background:$pill;display:grid;
place-items:center;margin:0 auto 16px}
h1{margin:0 0 8px;font-size:20px;font-weight:600;letter-spacing:-.02em}
p{margin:0;font-size:14px;line-height:1.5;color:#8E96A4}
</style></head><body>
<main class="card">
<div class="brand"><svg class="logo" viewBox="0 0 144 144" aria-hidden="true">
<rect width="144" height="144" rx="34" fill="#F3F4F6"/>
<rect x="30" y="38" width="54" height="14" rx="7" fill="#4C7EFF"/>
<rect x="50" y="64" width="64" height="15" rx="7.5" fill="#15181E"/>
<rect x="30" y="88" width="38" height="13" rx="6.5" fill="#8EA9F6"/>
<circle cx="80" cy="94.5" r="7" fill="#34C88A"/></svg>Fiveam</div>
<div class="icon"><svg width="24" height="24" viewBox="0 0 24 24" fill="none"
stroke="$accent" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round">$icon</svg></div>
<h1>${esc.convert(title)}</h1>
<p>${esc.convert(text)}</p>
</main></body></html>''';
  }

  /// Turns raw Google sign-in errors into a reason the user can act on.
  static String explainSignInError(Object e) {
    final s = e.toString();
    // Android: the app signing key (SHA-1) is not in the OAuth client.
    // google_sign_in 7 reports it as a configuration error.
    if (s.contains('ApiException: 10') ||
        s.contains('DEVELOPER_ERROR') ||
        s.contains('clientConfigurationError') ||
        s.contains('providerConfigurationError')) {
      return tr(
          'Google не впізнав застосунок: SHA-1 ключа підпису не додано до Android OAuth-клієнта в Google Cloud.',
          'Google did not recognise the app: the signing key SHA-1 is not added to the Android OAuth client in Google Cloud.');
    }
    if (s.contains('popup_blocked')) {
      return tr('Браузер заблокував вікно входу Google. Дозвольте спливаючі вікна для цього сайту.',
          'The browser blocked the Google sign-in window. Allow pop-ups for this site.');
    }
    if (s.contains('ApiException: 7') || s.contains('network_error')) {
      return tr('Немає зʼєднання з Google', 'No connection to Google');
    }
    if (s.contains('ApiException: 12501') ||
        s.contains('sign_in_canceled') ||
        s.contains('GoogleSignInExceptionCode.canceled')) {
      return tr('Вхід скасовано', 'Sign-in cancelled');
    }
    return tr('Не вдалося увійти в Google', 'Could not sign in to Google');
  }

  /// URL-safe random string from a secure source (OAuth state, PKCE).
  static String oauthRandomToken(int bytes) {
    final rnd = Random.secure();
    return base64Url
        .encode(List<int>.generate(bytes, (_) => rnd.nextInt(256)))
        .replaceAll('=', '');
  }

  /// PKCE S256 challenge for [verifier] (RFC 7636).
  static String pkceChallenge(String verifier) => base64Url
      .encode(sha256.convert(ascii.encode(verifier)).bytes)
      .replaceAll('=', '');

  /// Desktop Google authentication using RFC 8252 loopback interface
  Future<GoogleAuthResult> _signInDesktopGoogle(
      ConnectGoogleAccount connect) async {
    if (kIsWeb) {
      return GoogleAuthResult.error(tr('У браузері вхід іде іншим способом',
          'In the browser, sign-in works another way'));
    }
    // A build without the desktop client: no local server, no browser tab.
    if (AppConfig.googleDesktopClientId.trim().isEmpty) {
      return GoogleAuthResult.error(tr(
          'У цій збірці немає ключа Google для ПК',
          'This build has no Google key for the desktop'));
    }

    HttpServer? server;
    try {
      // 1. Bind to loopback IPv4 on a random available port
      final old = _waiting;
      _waiting = null;
      await old?.close(force: true);
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      _waiting = server;
      final port = server.port;
      // The address the server listens on: "localhost" can resolve to
      // ::1 first, where nothing listens. Google allows 127.0.0.1 for
      // desktop clients.
      final redirectUri = 'http://127.0.0.1:$port';

      // state: only the browser tab we opened may deliver the code (another
      // local program or web page cannot inject its own code).
      // PKCE: a stolen code is useless without the verifier kept here.
      final state = oauthRandomToken(24);
      final codeVerifier = oauthRandomToken(48);
      final codeChallenge = pkceChallenge(codeVerifier);

      // 2. Build official Google OAuth 2.0 authorization URL
      final authUri = Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {
        'client_id': AppConfig.googleDesktopClientId,
        'redirect_uri': redirectUri,
        'response_type': 'code',
        'state': state,
        'code_challenge': codeChallenge,
        'code_challenge_method': 'S256',
        'scope': [
          ...GoogleScopes.calendar,
          GoogleScopes.email,
          GoogleScopes.profile,
        ].join(' '),
        'access_type': 'offline',
        'prompt': 'consent select_account',
      });

      final opened =
          await launchUrl(authUri, mode: LaunchMode.externalApplication);
      if (!opened) {
        await server.close(force: true);
        return GoogleAuthResult.error(tr(
            'Не вдалося відкрити браузер для входу через Google',
            'Could not open the browser for Google sign-in'));
      }

      // 3. Wait for our redirect (120 s). The browser gets its page only
      // after the code exchange, so it shows the real result.
      HttpRequest? redirect;
      try {
        await for (final request
            in server.timeout(const Duration(seconds: 120))) {
          final q = request.uri.queryParameters;
          // Ignore everything that is not our redirect (favicon, probes,
          // requests with a foreign or missing state).
          final host = request.headers.host;
          if (request.method != 'GET' ||
              request.uri.path != '/' ||
              (host != 'localhost' && host != '127.0.0.1') ||
              q['state'] != state) {
            request.response.statusCode = HttpStatus.notFound;
            await request.response.close();
            continue;
          }
          redirect = request;
          break;
        }
      } on TimeoutException {
        redirect = null;
      }

      Future<void> answer(bool ok, String title, String text) async {
        final r = redirect;
        if (r == null) return;
        r.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.html
          ..write(_authResultPage(ok: ok, title: title, text: text));
        await r.response.close();
      }

      if (redirect == null) {
        await server.close(force: true);
        return GoogleAuthResult.cancelled();
      }
      final authCode = redirect.uri.queryParameters['code'];
      final authError = redirect.uri.queryParameters['error'];
      if (authError != null || authCode == null) {
        await answer(
            false,
            tr('Вхід не виконано', 'Sign-in failed'),
            authError == 'access_denied'
                ? tr('Ви скасували вхід. Поверніться у Fiveam.',
                    'You cancelled sign-in. Return to Fiveam.')
                : tr('Google не підтвердив вхід. Спробуйте ще раз у Fiveam.',
                    'Google did not confirm sign-in. Try again in Fiveam.'));
        await server.close(force: true);
        return authError == 'access_denied'
            ? GoogleAuthResult.cancelled()
            : GoogleAuthResult.error(
                tr('Google не підтвердив вхід', 'Google did not confirm'));
      }

      // 4. Exchange authorization code for tokens
      final tokenUri = Uri.parse('https://oauth2.googleapis.com/token');
      final tokenResponse = await _http.post(
        tokenUri,
        headers: {'Content-Type': 'application/x-www-form-urlencoded'},
        body: {
          'code': authCode,
          'client_id': AppConfig.googleDesktopClientId,
          'client_secret': AppConfig.googleDesktopClientSecret,
          'redirect_uri': redirectUri,
          'grant_type': 'authorization_code',
          'code_verifier': codeVerifier,
        },
      ).timeout(_networkTimeout);

      if (tokenResponse.statusCode < 200 || tokenResponse.statusCode >= 300) {
        _log('[DESKTOP GOOGLE TOKEN ERROR] ${tokenResponse.statusCode}');
        // Read only the error code, never echo the body.
        String code = '';
        try {
          code = (jsonDecode(tokenResponse.body) as Map)['error']?.toString() ??
              '';
        } catch (_) {}
        final message = code == 'invalid_client'
            ? tr(
                'Google відхилив ключ застосунку: client secret ПК-клієнта в Google Cloud змінено або видалено.',
                'Google rejected the app key: the desktop client secret was changed or deleted in Google Cloud.')
            : tr('Не вдалося завершити вхід (${tokenResponse.statusCode})',
                'Could not finish sign-in (${tokenResponse.statusCode})');
        await answer(false, tr('Вхід не виконано', 'Sign-in failed'), message);
        await server.close(force: true);
        return GoogleAuthResult.error(message);
      }
      final tokenJson = jsonDecode(tokenResponse.body) as Map<String, dynamic>;
      final accessToken = tokenJson['access_token'] as String?;
      final refreshToken = tokenJson['refresh_token'] as String?;

      if (accessToken == null || accessToken.isEmpty) {
        final message = tr('Google не надав доступ до календаря',
            'Google gave no calendar access');
        await answer(false, tr('Вхід не виконано', 'Sign-in failed'), message);
        return GoogleAuthResult.error(message);
      }

      // 5. Fetch user profile information (email, name, picture)
      String userEmail = '';
      String displayName = '';

      try {
        final profileRes = await _http.get(
          Uri.parse('https://openidconnect.googleapis.com/v1/userinfo'),
          headers: {'Authorization': 'Bearer $accessToken'},
        ).timeout(_networkTimeout);
        if (profileRes.statusCode == 200) {
          final profileJson =
              jsonDecode(profileRes.body) as Map<String, dynamic>;
          userEmail = (profileJson['email'] as String?)?.trim() ?? '';
          displayName = (profileJson['name'] as String?)?.trim() ?? '';
        }
      } catch (e) {
        _log('[DESKTOP GOOGLE PROFILE ERROR] $e');
      }

      // Without a real email the account cannot be told apart from others.
      if (!userEmail.contains('@')) {
        final message = tr(
            'Не вдалося отримати пошту акаунта Google. Спробуйте ще раз.',
            'Could not read the Google account email. Try again.');
        await answer(false, tr('Вхід не виконано', 'Sign-in failed'), message);
        return GoogleAuthResult.error(message);
      }
      if (displayName.isEmpty) {
        displayName = userEmail.split('@').first;
      }

      // 6. Connect account in SettingsService
      final connected = await connect(
        email: userEmail,
        displayName: displayName,
        accessToken: accessToken,
        refreshToken: refreshToken,
      );
      // The browser tab says "connected" only after the account is saved.
      if (!connected) {
        final message = tr('Не вдалося зберегти акаунт Google. Спробуйте ще раз.',
            'Could not save the Google account. Try again.');
        await answer(false, tr('Вхід не виконано', 'Sign-in failed'), message);
        await server.close(force: true);
        return GoogleAuthResult.error(message);
      }
      await answer(
          true,
          tr('Google Календар підключено', 'Google Calendar connected'),
          tr('Можна закрити цю вкладку й повернутися у Fiveam.',
              'You can close this tab and return to Fiveam.'));
      await server.close(force: true);

      return GoogleAuthResult.success(
        email: userEmail,
        displayName: displayName,
        accessToken: accessToken,
        refreshToken: refreshToken,
      );
    } catch (e) {
      _log('[DESKTOP GOOGLE SIGN-IN EXCEPTION] $e');
      // A short, translated reason, not the raw exception text.
      return GoogleAuthResult.error(explainSignInError(e));
    } finally {
      // Every way out closes the local server (closing twice is harmless,
      // so the earlier closes on the normal paths may stay).
      if (identical(_waiting, server)) _waiting = null;
      try {
        await server?.close(force: true);
      } catch (_) {}
    }
  }
}
