import 'dart:async';
import 'dart:io';

import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/sync_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _LoopbackHttpOverrides extends HttpOverrides {
  _LoopbackHttpOverrides(this._blocked);
  final HttpOverrides _blocked;

  @override
  HttpClient createHttpClient(SecurityContext? context) => _LoopbackHttpClient(
        _blocked.createHttpClient(context),
        super.createHttpClient(context),
      );
}

class _LoopbackHttpClient implements HttpClient {
  _LoopbackHttpClient(this._blocked, this._real);
  final HttpClient _blocked;
  final HttpClient _real;

  static bool _isLoopback(String host) =>
      host == 'localhost' || host == '127.0.0.1' || host == '::1';

  HttpClient _for(String host) => _isLoopback(host) ? _real : _blocked;

  @override
  bool get autoUncompress => _blocked.autoUncompress;
  @override
  set autoUncompress(bool value) {
    _blocked.autoUncompress = value;
    _real.autoUncompress = value;
  }

  @override
  Duration? get connectionTimeout => _blocked.connectionTimeout;
  @override
  set connectionTimeout(Duration? value) {
    _blocked.connectionTimeout = value;
    _real.connectionTimeout = value;
  }

  @override
  Duration get idleTimeout => _blocked.idleTimeout;
  @override
  set idleTimeout(Duration value) {
    _blocked.idleTimeout = value;
    _real.idleTimeout = value;
  }

  @override
  int? get maxConnectionsPerHost => _blocked.maxConnectionsPerHost;
  @override
  set maxConnectionsPerHost(int? value) {
    _blocked.maxConnectionsPerHost = value;
    _real.maxConnectionsPerHost = value;
  }

  @override
  String? get userAgent => _blocked.userAgent;
  @override
  set userAgent(String? value) {
    _blocked.userAgent = value;
    _real.userAgent = value;
  }

  @override
  void addCredentials(
      Uri url, String realm, HttpClientCredentials credentials) {
    _blocked.addCredentials(url, realm, credentials);
    _real.addCredentials(url, realm, credentials);
  }

  @override
  void addProxyCredentials(
      String host, int port, String realm, HttpClientCredentials credentials) {
    _blocked.addProxyCredentials(host, port, realm, credentials);
    _real.addProxyCredentials(host, port, realm, credentials);
  }

  @override
  set authenticate(
      Future<bool> Function(Uri url, String scheme, String? realm)? f) {
    _blocked.authenticate = f;
    _real.authenticate = f;
  }

  @override
  set authenticateProxy(
      Future<bool> Function(
              String host, int port, String scheme, String? realm)?
          f) {
    _blocked.authenticateProxy = f;
    _real.authenticateProxy = f;
  }

  @override
  set badCertificateCallback(
      bool Function(X509Certificate cert, String host, int port)? callback) {
    _blocked.badCertificateCallback = callback;
    _real.badCertificateCallback = callback;
  }

  @override
  set connectionFactory(
      Future<ConnectionTask<Socket>> Function(
              Uri url, String? proxyHost, int? proxyPort)?
          f) {
    _blocked.connectionFactory = f;
    _real.connectionFactory = f;
  }

  @override
  set findProxy(String Function(Uri url)? f) {
    _blocked.findProxy = f;
    _real.findProxy = f;
  }

  @override
  set keyLog(Function(String line)? callback) {
    _blocked.keyLog = callback;
    _real.keyLog = callback;
  }

  @override
  void close({bool force = false}) {
    _blocked.close(force: force);
    _real.close(force: force);
  }

  @override
  Future<HttpClientRequest> delete(String host, int port, String path) =>
      _for(host).delete(host, port, path);
  @override
  Future<HttpClientRequest> deleteUrl(Uri url) =>
      _for(url.host).deleteUrl(url);
  @override
  Future<HttpClientRequest> get(String host, int port, String path) =>
      _for(host).get(host, port, path);
  @override
  Future<HttpClientRequest> getUrl(Uri url) => _for(url.host).getUrl(url);
  @override
  Future<HttpClientRequest> head(String host, int port, String path) =>
      _for(host).head(host, port, path);
  @override
  Future<HttpClientRequest> headUrl(Uri url) => _for(url.host).headUrl(url);
  @override
  Future<HttpClientRequest> open(
          String method, String host, int port, String path) =>
      _for(host).open(method, host, port, path);
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) =>
      _for(url.host).openUrl(method, url);
  @override
  Future<HttpClientRequest> patch(String host, int port, String path) =>
      _for(host).patch(host, port, path);
  @override
  Future<HttpClientRequest> patchUrl(Uri url) => _for(url.host).patchUrl(url);
  @override
  Future<HttpClientRequest> post(String host, int port, String path) =>
      _for(host).post(host, port, path);
  @override
  Future<HttpClientRequest> postUrl(Uri url) => _for(url.host).postUrl(url);
  @override
  Future<HttpClientRequest> put(String host, int port, String path) =>
      _for(host).put(host, port, path);
  @override
  Future<HttpClientRequest> putUrl(Uri url) => _for(url.host).putUrl(url);
}

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final blockedHttp = HttpOverrides.current;
  if (blockedHttp != null) {
    HttpOverrides.global = _LoopbackHttpOverrides(blockedHttp);
  }
  SharedPreferences.setMockInitialValues({});
  final secrets = <String, String>{};
  final tempDir = await Directory.systemTemp.createTemp('fiveam_test_');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
    (call) async {
      final args = call.arguments is Map ? call.arguments as Map : const {};
      final key = args['key']?.toString();
      switch (call.method) {
        case 'read':
          return key == null ? null : secrets[key];
        case 'write':
          if (key != null) {
            final value = args['value']?.toString();
            if (value == null) {
              secrets.remove(key);
            } else {
              secrets[key] = value;
            }
          }
          return null;
        case 'delete':
          if (key != null) secrets.remove(key);
          return null;
        case 'deleteAll':
          secrets.clear();
          return null;
        case 'readAll':
          return Map<String, String>.from(secrets);
        case 'containsKey':
          return key != null && secrets.containsKey(key);
        default:
          return null;
      }
    },
  );
  messenger.setMockMethodCallHandler(
    const MethodChannel('plugins.flutter.io/path_provider'),
    (call) async {
      switch (call.method) {
        case 'getExternalCacheDirectories':
        case 'getExternalStorageDirectories':
          return [tempDir.path];
        default:
          return tempDir.path;
      }
    },
  );
  messenger.setMockMethodCallHandler(
    const MethodChannel('com.dailytracker/window'),
    (_) async => null,
  );
  SettingsService.systemLanguage = () => 'uk';
  SyncService.register();
  try {
    await testMain();
  } finally {
    if (tempDir.existsSync()) {
      try {
        tempDir.deleteSync(recursive: true);
      } on FileSystemException catch (e) {
        debugPrint('$e');
      }
    }
  }
}
