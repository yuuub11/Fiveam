import 'dart:async';
import 'dart:io';
import 'dart:math' show Random;

import 'package:flutter/foundation.dart';
import 'google_mobile_sign_in.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'cloud_kv_service.dart';
import 'google_calendar_service.dart';
import 'loopback_redirect.dart';
import 'r2_archive_service.dart';
import 'sync_service.dart';
import '../../core/localization/app_strings.dart';
import '../../core/utils/error_log.dart';

class CloudAuthService {
  static final CloudAuthService _instance = CloudAuthService._internal();
  factory CloudAuthService() => _instance;
  CloudAuthService._internal();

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

  static const _chooseAccount = {'prompt': 'select_account'};

  User? get user => _client?.auth.currentUser;
  bool get isSignedIn => user != null;
  String? get email => user?.email;

  Stream<AuthState>? get changes => _client?.auth.onAuthStateChange;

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
      while (_desktopRun != null) {
        cancelDesktopSignIn();
        try {
          await _desktopRun;
        } catch (e, st) {
          ErrorLog.note('CLOUD SIGN-IN PORT', e, st);
        }
      }
      final run = _signInDesktop(client);
      _desktopRun = run;
      try {
        return await run;
      } finally {
        _desktopRun = null;
      }
    } on AuthException catch (e) {
      ErrorLog.note('AUTH SIGNIN', e);
      return tr(
        'Не вдалося увійти. Спробуйте ще раз.',
        'Could not sign in. Please try again.',
      );
    } catch (e) {
      ErrorLog.note('AUTH SIGNIN', e);
      return GoogleCalendarService.explainSignInError(e);
    }
  }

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
    final nonce = loopbackNonce();
    final path = '/cb/$nonce';
    HttpServer? server;
    int boundPort = desktopPort;
    for (final port in desktopFallbackPorts) {
      try {
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
        boundPort = port;
        break;
      } catch (e, st) {
        ErrorLog.note('CLOUD SIGN-IN PORT', e, st);
      }
    }
    if (server == null) {
      return tr('Порти $desktopPort–${desktopFallbackPorts.last} зайняті',
          'Ports $desktopPort–${desktopFallbackPorts.last} are busy');
    }
    final redirect = 'http://localhost:$boundPort$path';
    HttpServer? server6;
    try {
      server6 = await HttpServer.bind(InternetAddress.loopbackIPv6, boundPort);
    } catch (e, st) {
      ErrorLog.note('CLOUD SIGN-IN PORT', e, st);
    }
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
      if (_desktopSignInCanceled) return 'cancel';
      final opened = await launchUrl(Uri.parse(res.url),
          mode: LaunchMode.externalApplication);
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
      for (final l in listeners) {
        unawaited(l.cancel());
      }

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
      if (_desktopSignInCanceled && result != null) return 'cancel';
      return result;
    } finally {
      _activeDesktopRequests = null;
      await server.close(force: true);
      await server6?.close(force: true);
      if (!requests.isClosed) unawaited(requests.close());
    }
  }

  @visibleForTesting
  static String loopbackNonce() {
    final r = Random.secure();
    return [
      for (var i = 0; i < 16; i++) r.nextInt(256).toRadixString(16).padLeft(2, '0')
    ].join();
  }

  Future<String?> deleteAccount() async {
    final err = await _wipe(
      'delete_my_account',
      tr('Не вдалося видалити акаунт. Перевірте зʼєднання.',
          'Could not delete the account. Check the connection.'),
    );
    if (err != null) return err;
    await signOut();
    await SyncService().forgetDeletedAccount(dropCopy: true);
    return null;
  }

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
    await CloudKvService().stop();
    await SyncService().pauseForWipe();
    var archiveGone = false;
    try {
      if (client.auth.currentSession?.isExpired ?? false) {
        await client.auth.refreshSession().timeout(_netTimeout);
      }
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
      SyncService().resumeAfterWipe();
      unawaited(CloudKvService().start());
      if (archiveGone) {
        return tr(
            'Видалено лише архів старих записів. Решта даних ще в хмарі: перевірте інтернет і повторіть видалення.',
            'Only the archive of old records was deleted. The rest is still in the cloud: check the internet and delete again.');
      }
      return failed;
    }
    return null;
  }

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
