import 'dart:io';

/// True for the browser redirect of a desktop sign-in: GET [path] on this
/// computer. No Host header (HTTP/1.0) or a foreign one is refused.
bool isLoopbackRedirect(HttpRequest r, String path) =>
    r.method == 'GET' &&
    r.uri.path == path &&
    const {'localhost', '127.0.0.1'}.contains(r.headers.host);
