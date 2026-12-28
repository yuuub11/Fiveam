import 'dart:io';

bool isLoopbackRedirect(HttpRequest r, String path) =>
    r.method == 'GET' &&
    r.uri.path == path &&
    const {'localhost', '127.0.0.1'}.contains(r.headers.host);
