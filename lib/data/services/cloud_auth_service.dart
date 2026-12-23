import 'dart:async';
import 'dart:io';
import 'dart:math' show Random;

import 'package:flutter/foundation.dart';
import 'google_mobile_sign_in.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'google_calendar_service.dart';
import 'loopback_redirect.dart';
import 'r2_archive_service.dart';
import 'sync_service.dart';
import '../../core/localization/app_strings.dart';
import '../../core/utils/error_log.dart';

/// The account for cloud sync. Web: OAuth redirect; Android: Google ID token;
/// desktop: browser with a loopback page (PKCE). Google Calendar has its own
/// sign-in, so the two accounts can differ.
class CloudAuthService {
  static final CloudAuthService _instance = CloudAuthService._internal();
  factory CloudAuthService() => _instance;
  CloudAuthService._internal();

  /// Loopback ports for desktop login. `http://localhost:53682/**` (and fallback
  /// ports 53683-53686) should be in Supabase → Authentication → URL
  /// Configuration → Redirect URLs.
  static const int desktopPort = 53682;
  static const List<int> desktopFallbackPorts = [
    53682,
    53683,
    53684,
    53685,
    53686,
  ];

  StreamController<HttpRequest>? _activeDesktopRequests;
  bool _desktopSignInCanceled = false;
  Future<String?>? _desktopRun;

  SupabaseClient? get _client {
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  /// Google shows the account list every time, not the last account.
  static const _chooseAccount = {'prompt': 'select_account'};

  User? get user => _client?.auth.currentUser;
  bool get isSignedIn => user != null;
  String? get email => user?.email;

  Stream<AuthState>? get changes => _client?.auth.onAuthStateChange;

  /// Returns null on success (web: the page reloads after login),
  /// 'cancel' when the user closed the window, or an error text.
  Future<String?> signIn() async {
    final client = _client;
    if (client == null) return tr('Хмара не налаштована', 'Cloud is not configured');
    try {
      if (kIsWeb) {
        await client.auth.signInWithOAuth(
          OAuthProvider.google,
          redirectTo: Uri.base.resolve('.').toString(),
          queryParams: _chooseAccount,
        );
        return null;
      }
      if (Platform.isAndroid || Platform.isIOS) {
        return await _signInMobile(client);
      }
      // One sign-in at a time: a new one cancels the one that still waits
      // (its browser tab may be closed), so no port is left busy.
      while (_desktopRun != null) {
        cancelDesktopSignIn();
        try {
          await _desktopRun;
        } catch (_) {}
      }
      final run = _signInDesktop(client);
      _desktopRun = run;
      try {
        return await run;
      } finally {
        _desktopRun = null;
      }
    } on AuthException catch (e) {
      debugPrint('[CLOUD AUTH] ${e.message}');
      return e.message;
    } catch (e) {
      ErrorLog.note('CLOUD AUTH', e);
      return GoogleCalendarService.explainSignInError(e);
    }
  }

  /// Cancels an in-progress desktop OAuth loopback wait.
  void cancelDesktopSignIn() {
    _desktopSignInCanceled = true;
    final reqs = _activeDesktopRequests;
    if (reqs != null && !reqs.isClosed) {
      unawaited(reqs.close());
    }
  }

  Future<String?> _signInMobile(SupabaseClient client) async {
    final account = await GoogleMobileSignIn.chooseAccount();
    if (account == null) return 'cancel';
    final idToken = account.authentication.idToken;
    if (idToken == null) return tr('Google не повернув ID-токен', 'Google returned no ID token');
    // google_sign_in 7 gives no access token at sign-in; Supabase checks the
    // ID token only.
    await client.auth
        .signInWithIdToken(
          provider: OAuthProvider.google,
          idToken: idToken,
        )
        .timeout(_netTimeout);
    return null;
  }

  Future<String?> _signInDesktop(SupabaseClient client) async {
    _desktopSignInCanceled = false;
    // A random path: only the real redirect knows it, so another local
    // page cannot end the sign-in with a fake "error" request.
    final nonce = loopbackNonce();
    final path = '/cb/$nonce';
    HttpServer? server;
    int boundPort = desktopPort;
    for (final port in desktopFallbackPorts) {
      try {
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
        boundPort = port;
        break;
      } catch (_) {}
    }
    if (server == null) {
      return tr('Порти $desktopPort–${desktopFallbackPorts.last} зайняті',
          'Ports $desktopPort–${desktopFallbackPorts.last} are busy');
    }
    final redirect = 'http://localhost:$boundPort$path';
    // "localhost" can go to ::1 first (the address list of the system):
    // listen there too. Best effort: some PCs have no IPv6 loopback.
    HttpServer? server6;
    try {
      server6 = await HttpServer.bind(InternetAddress.loopbackIPv6, boundPort);
    } catch (_) {}
    final requests = StreamController<HttpRequest>();
    _activeDesktopRequests = requests;
    var open = server6 == null ? 1 : 2;
    final listeners = <StreamSubscription<HttpRequest>>[];
    for (final srv in [server, ?server6]) {
      listeners.add(
        srv.listen(
          (req) {
            if (!requests.isClosed) requests.add(req);
          },
          onError: (Object err, StackTrace st) {
            if (!requests.isClosed) requests.addError(err, st);
          },
          onDone: () {
            if (--open == 0 && !requests.isClosed) unawaited(requests.close());
          },
        ),
      );
    }
    try {
      final res = await client.auth
          .getOAuthSignInUrl(
            provider: OAuthProvider.google,
            redirectTo: redirect,
            queryParams: _chooseAccount,
          )
          .timeout(_netTimeout);
      // Cancelled before the browser opened: no dead tab.
      if (_desktopSignInCanceled) return 'cancel';
      final opened = await launchUrl(Uri.parse(res.url),
          mode: LaunchMode.externalApplication);
      // No browser: do not wait three minutes for a redirect that never comes.
      if (!opened) {
        return tr('Не вдалося відкрити браузер для входу',
            'Could not open the browser for sign-in');
      }

      HttpRequest? answerTo;
      String? code;
      String? error;
      await for (final req in requests.stream.timeout(
          const Duration(minutes: 3),
          onTimeout: (s) => s.close())) {
        // Only the redirect itself is the answer. The browser also asks for
        // /favicon.ico and other files, and other local pages can send
        // requests: answer them and keep waiting.
        if (!isLoopbackRedirect(req, path)) {
          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
          continue;
        }
        final qCode = req.uri.queryParameters['code'];
        final qError = req.uri.queryParameters['error_description'] ??
            req.uri.queryParameters['error'];
        if (qCode == null && qError == null) {
          req.response.statusCode = HttpStatus.badRequest;
          await req.response.close();
          continue;
        }
        code = qCode;
        error = qError;
        answerTo = req;
        break;
      }
      // The answer is in. Stop taking requests: during the code exchange a
      // late browser request would hang until the servers close.
      for (final l in listeners) {
        unawaited(l.cancel());
      }

      // The page tells the real result: it is written after the session
      // exchange, not before it.
      String? result = code == null ? (error ?? 'cancel') : null;
      if (code != null) {
        try {
          await client.auth.exchangeCodeForSession(code).timeout(_netTimeout);
        } catch (e) {
          ErrorLog.note('CLOUD AUTH EXCHANGE', e);
          result = tr('Не вдалося завершити вхід. Спробуйте ще раз.',
              'Could not finish sign-in. Try again.');
        }
      }
      final req = answerTo;
      if (req != null) {
        final ok = result == null;
        req.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.html
          // The same page in the app design as the Calendar sign-in.
          ..write(GoogleCalendarService.authResultPage(
            ok: ok,
            title: ok
                ? tr('Вхід виконано', 'Signed in')
                : tr('Вхід не виконано', 'Sign-in failed'),
            text: ok
                ? tr('Можна закрити цю вкладку й повернутися у Fiveam.',
                    'You can close this tab and return to Fiveam.')
                : tr('Вхід не завершено. Поверніться у Fiveam.',
                    'Sign-in did not finish. Return to Fiveam.'),
          ));
        await req.response.close();
      }
      // Cancelled too late: the session is there, so it is a sign-in.
      if (_desktopSignInCanceled && result != null) return 'cancel';
      return result;
    } finally {
      _activeDesktopRequests = null;
      await server.close(force: true);
      await server6?.close(force: true);
      if (!requests.isClosed) unawaited(requests.close());
    }
  }

  /// 32 random hex characters for the loopback redirect path.
  @visibleForTesting
  static String loopbackNonce() {
    final r = Random.secure();
    return [
      for (var i = 0; i < 16; i++) r.nextInt(256).toRadixString(16).padLeft(2, '0')
    ].join();
  }

  /// Deletes the account and all its cloud records on the server
  /// (`delete_my_account`), then signs out. Returns null on success or an
  /// error text.
  Future<String?> deleteAccount() async {
    final err = await _wipe(
      'delete_my_account',
      tr('Не вдалося видалити акаунт. Перевірте зʼєднання.',
          'Could not delete the account. Check the connection.'),
    );
    if (err != null) return err;
    // The account is gone on the server: a server sign-out would fail and
    // could leave the old session on this device. Local only.
    await signOut();
    await SyncService().forgetDeletedAccount(dropCopy: true);
    return null;
  }

  /// Deletes every cloud record of the account; the account and the data on
  /// the devices stay. All devices are signed out, or the next sync would
  /// upload it again. Returns null on success or an error text.
  Future<String?> deleteCloudData() async {
    final err = await _wipe(
      'delete_my_cloud_data',
      tr('Не вдалося видалити дані з хмари. Перевірте зʼєднання.',
          'Could not delete the cloud data. Check the connection.'),
    );
    if (err != null) return err;
    await signOut(allDevices: true);
    await SyncService().forgetDeletedAccount();
    return null;
  }

  Future<String?> _wipe(String rpc, String failed) async {
    final client = _client;
    if (client == null || user == null) {
      return tr('Ви не увійшли в акаунт', 'You are not signed in');
    }
    var archiveGone = false;
    try {
      if (client.auth.currentSession?.isExpired ?? false) {
        await client.auth.refreshSession().timeout(_netTimeout);
      }
      // The archive first: without the account nobody could delete it.
      final wiped = await R2ArchiveService().deleteAll(
          accessToken: client.auth.currentSession?.accessToken ?? '');
      if (!wiped) throw StateError('archive not deleted');
      archiveGone = R2ArchiveService().isConfigured;
      try {
        await client.rpc(rpc).timeout(_netTimeout);
      } catch (e) {
        ErrorLog.note('CLOUD AUTH DELETE: second try', e);
        await client.rpc(rpc).timeout(_netTimeout);
      }
    } catch (e) {
      ErrorLog.note('CLOUD AUTH DELETE', e);
      if (archiveGone) {
        return tr(
            'Видалено лише архів старих записів. Решта даних ще в хмарі: перевірте інтернет і повторіть видалення.',
            'Only the archive of old records was deleted. The rest is still in the cloud: check the internet and delete again.');
      }
      return failed;
    }
    return null;
  }

  /// Network calls must not hang the screen when the server does not answer.
  static const Duration _netTimeout = Duration(seconds: 20);

  Future<void> signOut({bool allDevices = false, bool? localOnly}) async {
    final isLocal = localOnly ?? !allDevices;
    try {
      await _client?.auth
          .signOut(scope: isLocal ? SignOutScope.local : SignOutScope.global)
          .timeout(const Duration(seconds: 10));
    } catch (e) {
      ErrorLog.note('CLOUD AUTH SIGN OUT', e);
      if (!isLocal) {
        try {
          await _client?.auth
              .signOut(scope: SignOutScope.local)
              .timeout(const Duration(seconds: 10));
        } catch (e2) {
          ErrorLog.note('CLOUD AUTH LOCAL SIGN OUT', e2);
        }
      }
    }
  }
}
