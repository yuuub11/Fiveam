import 'dart:async';

import 'package:daily_tracker_app/core/theme/app_theme.dart';
import 'package:daily_tracker_app/data/services/voice_audio_format.dart';
import 'package:daily_tracker_app/presentation/screens/sign_in_gate.dart';
import 'package:daily_tracker_app/presentation/widgets/df_ui.dart';
import 'package:daily_tracker_app/presentation/widgets/habit_look.dart';
import 'package:daily_tracker_app/presentation/widgets/theme_picker_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('recording codec', () {
    test('Gemini: WAV before Opus (no WebM for Gemini)', () {
      final list = recordEncoders(gemini: true);
      expect(list.indexOf(AudioEncoder.wav),
          lessThan(list.indexOf(AudioEncoder.opus)));
      expect(list.first, AudioEncoder.aacLc);
    });

    test('Groq: Opus before WAV (smaller upload)', () {
      final list = recordEncoders(gemini: false);
      expect(list.indexOf(AudioEncoder.opus),
          lessThan(list.indexOf(AudioEncoder.wav)));
    });
  });

  group('sign-in gate', () {
    testWidgets('off: the app shows at once', (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: SignInGate(enabled: false, child: Text('APP')),
      ));
      expect(find.text('APP'), findsOneWidget);
    });

    testWidgets('no session: sign-in screen, app after sign-in',
        (tester) async {
      var signedIn = false;
      final changes = StreamController<Object?>.broadcast();
      addTearDown(changes.close);
      await tester.pumpWidget(MaterialApp(
        home: SignInGate(
          enabled: true,
          isSignedIn: () => signedIn,
          changes: changes.stream,
          signIn: () async => 'cancel',
          child: const Text('APP'),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('APP'), findsNothing);
      expect(find.byType(SignInScreen), findsOneWidget);

      // A cancelled sign-in shows no error and keeps the screen.
      await tester.tap(find.text('Увійти через Google'));
      await tester.pumpAndSettle();
      expect(find.byType(SignInScreen), findsOneWidget);

      // The session comes (web: after the OAuth redirect).
      signedIn = true;
      changes.add(null);
      await tester.pumpAndSettle();
      expect(find.text('APP'), findsOneWidget);

      // Sign-out brings the screen back.
      signedIn = false;
      changes.add(null);
      await tester.pumpAndSettle();
      expect(find.byType(SignInScreen), findsOneWidget);
    });

    testWidgets('a sign-in error is shown', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: SignInGate(
          enabled: true,
          isSignedIn: () => false,
          changes: const Stream.empty(),
          signIn: () async => 'boom',
          child: const Text('APP'),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Увійти через Google'));
      await tester.pumpAndSettle();
      expect(find.text('boom'), findsOneWidget);
    });
  });

  testWidgets('theme tile: outline is the tile edge, preview corners nested',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: ThemePickerPanel()),
    ));
    await tester.pumpAndSettle();
    final boxes = tester
        .widgetList<AnimatedContainer>(find.byType(AnimatedContainer))
        .map((c) => c.decoration)
        .whereType<BoxDecoration>()
        .where((d) => d.border != null && d.borderRadius != null)
        .toList();
    expect(boxes, isNotEmpty);
    for (final d in boxes) {
      // No glow ring outside the edge.
      expect(d.boxShadow, isNull);
    }
    final previews = tester
        .widgetList<Container>(find.byType(Container))
        .map((c) => c.decoration)
        .whereType<BoxDecoration>()
        .where((d) =>
            d.borderRadius == BorderRadius.circular(AppTheme.rInner(14, 9)))
        .toList();
    expect(previews, isNotEmpty);
  });

  group('habit colour', () {
    test('own palette colour stays', () {
      expect(habitColor('a', '#e5677a'), const Color(0xFFE5677A));
    });

    test('old default or missing colour -> stable palette colour', () {
      for (final hex in ['#4F6BFF', '#4f46e5', '', 'bad']) {
        final c = habitColor('h_1797', hex);
        expect(AppTheme.habitPalette, contains(c));
        expect(habitColor('h_1797', hex), c);
      }
    });

    test('different habits get different colours', () {
      final set = {
        for (var i = 0; i < 20; i++) habitColor('h_$i', '#4F6BFF').toARGB32()
      };
      expect(set.length, greaterThan(3));
    });
  });

  testWidgets('swipe background is clipped to the card corners',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: DfSwipeDone(
          itemKey: const ValueKey('x'),
          enabled: true,
          onDone: () {},
          child: const SizedBox(height: 60, child: Text('card')),
        ),
      ),
    ));
    final clip = tester.widget<ClipRRect>(find.ancestor(
        of: find.byType(Dismissible), matching: find.byType(ClipRRect)));
    expect(clip.borderRadius, BorderRadius.circular(AppTheme.rCard));
  });
}
