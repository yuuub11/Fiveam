import 'dart:io';

import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/voice_rules.dart';
import 'package:daily_tracker_app/presentation/widgets/df_ui.dart';
import 'package:daily_tracker_app/presentation/widgets/privacy_link.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('empty name: shake shows a grey hint, typing hides it', (
    tester,
  ) async {
    final key = GlobalKey<DfShakeState>();
    final ctrl = TextEditingController();
    addTearDown(ctrl.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DfShake(
            key: key,
            controller: ctrl,
            hint: 'Додайте назву',
            child: TextField(controller: ctrl),
          ),
        ),
      ),
    );
    expect(find.text('Додайте назву'), findsNothing);
    key.currentState!.shake();
    await tester.pumpAndSettle();
    expect(find.text('Додайте назву'), findsOneWidget);
    expect(key.currentState!.hintShown, isTrue);
    await tester.enterText(find.byType(TextField), 'Читати');
    await tester.pumpAndSettle();
    expect(find.text('Додайте назву'), findsNothing);
  });

  test('review items carry no category; timed ones get a reminder', () {
    final items = VoiceRules.forReview([
      GeminiParsedItem.fromJson({
        'type': 'task',
        'title': 'A',
        'category': 'Study',
      }),
      GeminiParsedItem.fromJson({
        'type': 'scheduled_event',
        'title': 'B',
        'category': 'Health',
        'scheduled_time': '2026-12-22T15:00:00',
      }),
    ]);
    expect(items.map((i) => i.category), ['', '']);
    expect(items[1].alarmRequired, isTrue);
  });

  test('policy link opens in the interface language', () async {
    final s = SettingsService();
    await s.saveSettings(s.cachedSettings.copyWith(language: 'en'));
    expect(privacyPolicyUri().queryParameters['lang'], 'en');
    await s.saveSettings(s.cachedSettings.copyWith(language: 'uk'));
    expect(privacyPolicyUri().queryParameters['lang'], 'uk');
  });

  test('policy page: one section per language and a switcher', () {
    final page = File('web/privacy.html').readAsStringSync();
    expect(page, contains('<section lang="uk" data-lang="uk">'));
    expect(page, contains('<section lang="en" data-lang="en">'));
    expect(page, contains('href="?lang=en"'));
    // ?lang= first, then the browser language.
    expect(page, contains("q==='en'||q==='uk'?q:"));
  });
}
