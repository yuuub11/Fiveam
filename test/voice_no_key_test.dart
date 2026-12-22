import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/presentation/widgets/voice_command_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

// No AI key: the sheet says what a key gives and links to Settings → AI.
void main() {
  Future<void> setKey(WidgetTester t, String key) => t.runAsync(() async {
        await SettingsService().getSettings();
        await SettingsService().saveSettings(
            SettingsService().cachedSettings.copyWith(geminiApiKey: key));
      });

  Future<void> pumpSheet(WidgetTester t, VoidCallback onOpen) async {
    t.view.physicalSize = const Size(1000, 1200) * 2;
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: VoiceCommandSheet(onApplyItems: (_) {}, onOpenAiSettings: onOpen),
      ),
    ));
    await t.pump(const Duration(milliseconds: 300));
  }

  testWidgets('no key: hint and "Add key" open AI settings', (t) async {
    SharedPreferences.setMockInitialValues({});
    await setKey(t, '');
    var opened = 0;
    await pumpSheet(t, () => opened++);
    expect(find.textContaining('Додайте ключ ШІ'), findsOneWidget);
    await t.tap(find.text('Додати ключ'));
    expect(opened, 1);
  });

  testWidgets('with a key: no hint', (t) async {
    SharedPreferences.setMockInitialValues({});
    await setKey(t, 'gsk_test');
    await pumpSheet(t, () {});
    expect(find.textContaining('Додайте ключ ШІ'), findsNothing);
    expect(find.text('Додати ключ'), findsNothing);
  });
}
