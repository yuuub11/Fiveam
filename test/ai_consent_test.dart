import 'package:daily_tracker_app/data/services/ai_consent.dart';
import 'package:daily_tracker_app/presentation/widgets/ai_consent_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('the provider comes from the key', () {
    expect(AiConsent.providerOf('gsk_abc'), 'Groq');
    expect(AiConsent.providerOf(' AIzaXYZ'), 'Google Gemini');
    expect(AiConsent.providerOf('AQ.Ab8xyz'), 'Google Gemini');
    expect(AiConsent.providerOf('other'), 'Groq / Google Gemini / OpenAI');
  });

  Future<bool?> ask(WidgetTester tester, {required String tap}) async {
    bool? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async =>
              result = await ensureAiConsent(context, 'gsk_test'),
          child: const Text('go'),
        ),
      ),
    ));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    if (tap.isNotEmpty) {
      expect(find.textContaining('Groq'), findsWidgets);
      await tester.tap(find.text(tap));
      await tester.pumpAndSettle();
    }
    return result;
  }

  testWidgets('"Not now" sends nothing and asks again next time',
      (tester) async {
    expect(await ask(tester, tap: 'Не зараз'), isFalse);
    expect(await AiConsent.isGiven('gsk_x'), isFalse);
  });

  testWidgets('a tap outside the dialog is not consent', (tester) async {
    await ask(tester, tap: '');
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(await AiConsent.isGiven('gsk_x'), isFalse);
  });

  testWidgets('"I agree" is kept, and the dialog does not come back',
      (tester) async {
    expect(await ask(tester, tap: 'Згоден'), isTrue);
    expect(await AiConsent.isGiven('gsk_x'), isTrue);
    // Second request: no dialog, the answer is yes at once.
    expect(await ask(tester, tap: ''), isTrue);
    expect(find.text('Згоден'), findsNothing);
  });
}
