import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_tracker_app/core/utils/pending_saves.dart';
import 'package:daily_tracker_app/core/utils/window_fit.dart';
import 'package:daily_tracker_app/data/services/secure_session_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('window size fits the screen', () {
    test('a big screen keeps 1100x780', () {
      expect(fitWindowSize(const Size(1100, 780), const Size(1920, 1080)),
          const Size(1100, 780));
    });

    test('1366x768 at 125% (1093x614) gets a smaller window', () {
      final s = fitWindowSize(const Size(1100, 780), const Size(1092.8, 614.4));
      expect(s.width, lessThan(1093));
      expect(s.height, lessThanOrEqualTo(614.4 - 100));
      final m = fitMinimumSize(const Size(380, 600), s);
      expect(m.height, lessThanOrEqualTo(s.height));
      expect(m.width, 380);
    });

    test('an unknown screen keeps the wanted size', () {
      expect(fitWindowSize(const Size(1100, 780), Size.zero),
          const Size(1100, 780));
    });
  });

  group('pending saves', () {
    test('every waiting save runs; a failing one does not stop the rest',
        () async {
      var ran = 0;
      Future<void> ok() async => ran++;
      Future<void> bad() async => throw StateError('x');
      PendingSaves.add(ok);
      PendingSaves.add(bad);
      await PendingSaves.flushAll();
      expect(ran, 1);
      PendingSaves.remove(ok);
      PendingSaves.remove(bad);
    });

    test('a slow save does not hold the closing window', () async {
      final never = Completer<void>();
      Future<void> slow() => never.future;
      PendingSaves.add(slow);
      final sw = Stopwatch()..start();
      await PendingSaves.flushAll(timeout: const Duration(milliseconds: 50));
      expect(sw.elapsedMilliseconds, lessThan(2000));
      PendingSaves.remove(slow);
    });
  });

  group('cloud session storage', () {
    test('the key follows the Supabase project', () {
      expect(SecureSessionStorage.keyFor('https://abcd.supabase.co'),
          'sb-abcd-auth-token');
    });

    test('without a key store the old place keeps the user signed in',
        () async {
      const channel =
          MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
          channel, (_) async => throw MissingPluginException());
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      SharedPreferences.setMockInitialValues(
          {'sb-abcd-auth-token': '{"s":1}'});
      final s = SecureSessionStorage('sb-abcd-auth-token');
      await s.initialize();
      expect(s.usesKeyStore, isFalse);
      expect(await s.accessToken(), '{"s":1}');
      await s.persistSession('{"s":2}');
      expect(await s.accessToken(), '{"s":2}');
      await s.removePersistedSession();
      expect(await s.hasAccessToken(), isFalse);
    });
  });
}
