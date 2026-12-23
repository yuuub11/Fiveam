import 'dart:async';

import 'package:google_identity_services_web/loader.dart' as gis;
import 'package:google_identity_services_web/oauth2.dart';

/// One SDK load for all callers; reset after a failure, so a later call
/// tries again.
Future<void>? _sdkLoading;

Future<void> _loadSdk() =>
    gis.loadWebSdk().timeout(const Duration(seconds: 20));

/// Loads the Google script before the tap: Safari and Firefox block the popup
/// when it opens too long after the tap.
void preloadWebGoogleSdk() {
  if (_sdkLoading != null) return;
  final run = _sdkLoading = _loadSdk();
  run.then((_) {}, onError: (Object _) => _sdkLoading = null);
}

/// Opens the Google consent popup and returns an access token, or null when
/// the user closes it. Throws on other errors. Uses GIS directly: the
/// google_sign_in web plugin needs the People API.
/// [silent]: no UI, for an account that agreed before ([loginHint]).
Future<String?> requestWebGoogleToken({
  required String clientId,
  required List<String> scopes,
  bool chooseAccount = false,
  bool silent = false,
  String? loginHint,
}) async {
  if (clientId.trim().isEmpty) {
    throw StateError('google_web_client_id_missing');
  }
  try {
    await (_sdkLoading ??= _loadSdk());
  } catch (_) {
    _sdkLoading = null;
    rethrow;
  }
  final done = Completer<String?>();
  final client = oauth2.initTokenClient(TokenClientConfig(
    client_id: clientId,
    scope: scopes,
    // Account change: always show the account list.
    prompt: silent ? 'none' : (chooseAccount ? 'select_account' : null),
    login_hint: loginHint,
    callback: (TokenResponse r) {
      if (done.isCompleted) return;
      final token = r.access_token;
      if (token != null && token.isNotEmpty) {
        done.complete(token);
      } else if (silent) {
        done.complete(null);
      } else {
        done.completeError(
            Exception(r.error_description ?? r.error ?? 'access_denied'));
      }
    },
    error_callback: (GoogleIdentityServicesError? e) {
      if (done.isCompleted) return;
      // Closed by the user: a cancel. Blocked or another error: a real
      // error with its own text (silent tries just get null).
      if (silent || e == null || e.type == GoogleIdentityServicesErrorType.popup_closed) {
        done.complete(null);
      } else {
        done.completeError(Exception(
            e.type == GoogleIdentityServicesErrorType.popup_failed_to_open
                ? 'popup_blocked'
                : 'gis_${e.type.name}'));
      }
    },
  ));
  client.requestAccessToken();
  // A blocked popup can call neither callback: treat a long wait as cancel.
  return done.future.timeout(
      silent ? const Duration(seconds: 8) : const Duration(minutes: 3),
      onTimeout: () => null);
}
