import 'dart:async';

import 'package:daily_tracker_app/data/services/ai_consent.dart';
import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/presentation/widgets/voice_command_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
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
    expect(find.textContaining('потрібен ключ ШІ'), findsOneWidget);
    await t.tap(find.text('Додати ключ ШІ'));
    expect(opened, 1);
  });

  testWidgets('with a key: no hint', (t) async {
    SharedPreferences.setMockInitialValues({});
    await setKey(t, 'gsk_test');
    await pumpSheet(t, () {});
    expect(find.textContaining('потрібен ключ ШІ'), findsNothing);
    expect(find.text('Додати ключ ШІ'), findsNothing);
  });

  testWidgets('a slow AI: one tap shows the local result', (t) async {
    SharedPreferences.setMockInitialValues({...AiConsent.allForTest});
    final late = Completer<http.Response>();
    GeminiVoiceService.httpForTest = MockClient((_) => late.future);
    addTearDown(() => GeminiVoiceService.httpForTest = null);
    await setKey(t, 'AIzaSlowSheet');
    await pumpSheet(t, () {});
    await t.enterText(find.byType(TextField).first, 'купити хліб');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Показати без ШІ'), findsNothing);
    await t.pump(const Duration(seconds: 3));
    await t.tap(find.text('Показати без ШІ'));
    await t.pump();
    expect(find.text('Купити хліб'), findsOneWidget);
    expect(find.text('Показати без ШІ'), findsNothing);

    late.complete(http.Response('error', 500));
    await t.pump(const Duration(seconds: 30));
    expect(find.text('Купити хліб'), findsOneWidget);
  });
}
