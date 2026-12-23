void preloadWebGoogleSdk() {}

/// Not on the web: the native sign-in flows are used instead.
Future<String?> requestWebGoogleToken({
  required String clientId,
  required List<String> scopes,
  bool chooseAccount = false,
  bool silent = false,
  String? loginHint,
}) async =>
    null;
