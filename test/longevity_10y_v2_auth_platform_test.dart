import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:daily_tracker_app/data/services/cloud_auth_service.dart';
import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';
import 'package:daily_tracker_app/data/services/google_calendar_service.dart';
import 'package:daily_tracker_app/data/services/secure_session_storage.dart';

class _FakeSecureStorage extends FlutterSecureStorage {
  _FakeSecureStorage();

  final Map<String, String> data = {};

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      data[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      data.remove(key);
    } else {
      data[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    data.remove(key);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SecureSessionStorage fallback-then-recovery', () {
    test('newer prefs token is not overwritten by older keystore token', () async {
      SharedPreferences.setMockInitialValues({});
      const key = 'sb-test-auth-token';
      final fakeStorage = _FakeSecureStorage();
      fakeStorage.data[key] = 'old_secure_token';
      fakeStorage.data['${key}_ts'] = '100';

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, 'newer_prefs_token');
      await prefs.setInt('${key}_prefs_ts', 200);

      final store = SecureSessionStorage(key, storage: fakeStorage);
      await store.initialize();

      expect(await store.accessToken(), 'newer_prefs_token');
      expect(fakeStorage.data[key], 'newer_prefs_token');
      expect(prefs.getString(key), isNull);
    });
  });

  group('CloudAuthService desktop & config', () {
    test('desktopFallbackPorts covers 53682..53686', () {
      expect(CloudAuthService.desktopFallbackPorts, [53682, 53683, 53684, 53685, 53686]);
    });

    test('loopbackNonce returns 32 hex chars', () {
      final nonce = CloudAuthService.loopbackNonce();
      expect(nonce.length, 32);
      expect(RegExp(r'^[0-9a-f]{32}$').hasMatch(nonce), isTrue);
    });
  });

  group('GeminiVoiceService Groq Whisper fallback', () {
    test('groqWhisperCandidateModels includes v3 and v3-turbo', () {
      expect(
        GeminiVoiceService.groqWhisperCandidateModels,
        ['whisper-large-v3', 'whisper-large-v3-turbo'],
      );
    });
  });

  group('GoogleCalendarService.pruneHabitEventIds', () {
    test('keeps entries within cap', () {
      final input = <String, String>{
        'h1_2099-01-01': 'e1',
        'h1_2099-01-02': 'e2',
      };
      final pruned = GoogleCalendarService.pruneHabitEventIds(input);
      expect(pruned.length, 2);
    });
  });
}
