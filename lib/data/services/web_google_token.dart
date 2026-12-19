// Web-only Google OAuth token request (Google Identity Services).
// Other platforms get a stub that returns null.
export 'web_google_token_stub.dart'
    if (dart.library.js_interop) 'web_google_token_web.dart';
