import 'package:google_sign_in/google_sign_in.dart';
import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart';

import '../../core/config/app_config.dart';

/// Google sign-in on Android and iOS (google_sign_in 7: Credential Manager
/// on Android). One plugin instance serves cloud sign-in and Calendar.
class GoogleMobileSignIn {
  GoogleMobileSignIn._();


  static Future<void>? _init;

  /// Initializes the plugin one time. Android needs the web client id as
  /// serverClientId to give an ID token. A failed start is tried again on
  /// the next call.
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

  /// Shows the account chooser. Returns null when the user cancels.
  static Future<GoogleSignInAccount?> chooseAccount(
      {List<String> scopeHint = const []}) async {
    await ensureInitialized();
    // Forget the last account so Android always shows the account list.
    try {
      await GoogleSignIn.instance.signOut();
    } catch (_) {}
    try {
      return await GoogleSignIn.instance.authenticate(scopeHint: scopeHint);
    } on GoogleSignInException catch (e) {
      if (isCancel(e)) return null;
      rethrow;
    }
  }

  /// True when the user closed the account chooser or consent screen.
  static bool isCancel(GoogleSignInException e) =>
      e.code == GoogleSignInExceptionCode.canceled;

  /// An access token without any UI, or null when the user must be asked.
  /// [email]: the Calendar account, which can differ from the cloud one.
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

  /// Removes [accessToken] from the platform token cache (after Google
  /// refused it), so the next request gets a new one.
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
