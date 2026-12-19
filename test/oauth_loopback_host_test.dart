import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The desktop sign-in servers (cloud_auth_service, google_calendar_service)
/// accept a redirect only when `request.headers.host` is "localhost" or
/// "127.0.0.1". In dart:io that getter is the host part only: the port is in
/// `headers.port`. This test checks it with a real loopback request, the way
/// the browser sends it (`Host: localhost:PORT`).
void main() {
  test('HttpHeaders.host has no port for a loopback redirect', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final seen = <(String?, int?)>[];
    server.listen((req) async {
      seen.add((req.headers.host, req.headers.port));
      req.response.statusCode = HttpStatus.ok;
      await req.response.close();
    });

    final client = HttpClient();
    addTearDown(client.close);
    for (final host in ['localhost', '127.0.0.1']) {
      final req = await client
          .getUrl(Uri.parse('http://$host:${server.port}/?code=abc'));
      final res = await req.close();
      await res.drain<void>();
    }

    expect(seen.map((s) => s.$1), ['localhost', '127.0.0.1']);
    expect(seen.every((s) => s.$2 == server.port), isTrue);
  });
}
