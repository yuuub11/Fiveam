import 'dart:convert';

import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('secrets move from the settings file to the key store', () async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({
      SettingsService.settingsKey: jsonEncode({
        'gemini_api_key': 'gsk_test_key_1234567890',
        'language': 'uk',
      }),
    });
    final s = await SettingsService().getSettings();
    expect(s.geminiApiKey, 'gsk_test_key_1234567890');

    final p = await SharedPreferences.getInstance();
    final file = p.getString(SettingsService.settingsKey)!;
    expect(file.contains('gsk_test_key'), isFalse);

    // A save keeps them out of the file; a clear removes them.
    await SettingsService().saveSettings(s.copyWith(obsidianVaultPath: ''));
    expect(p.getString(SettingsService.settingsKey)!.contains('gsk_'), isFalse);
    final again = await SettingsService().getSettings();
    expect(again.geminiApiKey, 'gsk_test_key_1234567890');
  });
}
