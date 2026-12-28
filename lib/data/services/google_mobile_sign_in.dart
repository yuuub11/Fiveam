import 'package:google_sign_in/google_sign_in.dart';
import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart';

import '../../core/utils/error_log.dart';
import '../../core/config/app_config.dart';

class GoogleMobileSignIn {
  GoogleMobileSignIn._();


  static Future<void>? _init;

  static Future<void> ensureInitialized() {
    return _init ??= GoogleSignIn.instance
        .initialize(
          serverClientId: AppConfig.googleWebClientId.isEmpty
              ? null
              : AppConfig.googleWebClientId,
        )
        .catchError((Object e) {
      _init = null;
      throw e;
    });
  }

  static Future<GoogleSignInAccount?> chooseAccount(
      {List<String> scopeHint = const []}) async {
    await ensureInitialized();
    try {
      await GoogleSignIn.instance.signOut();
    } catch (e, st) {
      ErrorLog.note('GOOGLE SIGN-OUT', e, st);
    }
    try {
      return await GoogleSignIn.instance.authenticate(scopeHint: scopeHint);
    } on GoogleSignInException catch (e) {
      if (isCancel(e)) return null;
      rethrow;
    }
  }

  static bool isCancel(GoogleSignInException e) =>
      e.code == GoogleSignInExceptionCode.canceled;

  static Future<String?> silentAccessToken(List<String> scopes,
      {String? email}) async {
    await ensureInitialized();
    final tokens = await GoogleSignInPlatform.instance
        .clientAuthorizationTokensForScopes(
      ClientAuthorizationTokensForScopesParameters(
        request: AuthorizationRequestDetails(
          scopes: scopes,
          userId: null,
          email: (email == null || email.trim().isEmpty) ? null : email.trim(),
          promptIfUnauthorized: false,
        ),
      ),
    );
    final token = tokens?.accessToken;
    return (token == null || token.isEmpty) ? null : token;
  }

  static Future<void> clearToken(String accessToken) async {
    await ensureInitialized();
    await GoogleSignIn.instance.authorizationClient
        .clearAuthorizationToken(accessToken: accessToken);
  }

  static Future<void> signOut() async {
    await ensureInitialized();
    await GoogleSignIn.instance.signOut();
  }
}
