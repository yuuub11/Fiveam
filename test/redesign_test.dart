import 'package:daily_tracker_app/core/theme/app_theme.dart';
import 'package:daily_tracker_app/data/services/ai_consent.dart';
import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return x > y ? (x + 0.05) / (y + 0.05) : (y + 0.05) / (x + 0.05);
}

void main() {
  tearDown(() {
    AppTheme.paletteId = 'graphite';
    AppTheme.accentId = 'auto';
  });

  for (final p in AppTheme.palettes) {
    test('text reads on habit cards and streak pills: ${p.id}', () {
      AppTheme.paletteId = p.id;
      // The palette and bright colours a user can pick.
      for (final c in [
        ...AppTheme.habitPalette,
        const Color(0xFFFFFF00),
        const Color(0xFFFFFFFF),
        const Color(0xFF000000),
      ]) {
        final look = AppTheme.habitCard(c);
        expect(_contrast(look.fg, look.fill), greaterThanOrEqualTo(4.5),
            reason: '$c');
      }
      for (final d in [1, 7, 30, 100]) {
        expect(_contrast(AppTheme.streakFg, AppTheme.streakColor(d)),
            greaterThanOrEqualTo(4.3), reason: '$d days');
      }
    });
  }

  test('button text reads on the blue accent in dark themes', () {
    for (final p in ['graphite', 'black', 'forest']) {
      AppTheme.paletteId = p;
      AppTheme.accentId = 'mineral_blue';
      expect(_contrast(AppTheme.accentFg, AppTheme.accentFill),
          greaterThanOrEqualTo(4.5), reason: p);
    }
  });

  test('an AI key is matched to its service', () {
    expect(AiConsent.kindOf('gsk_abc'), AiKind.groq);
    expect(AiConsent.kindOf(' sk-proj-abc '), AiKind.openAi);
    expect(AiConsent.kindOf('AIzaabc'), AiKind.gemini);
    expect(AiConsent.kindOf('AQ.abc'), AiKind.gemini);
    // No speech to text there.
    expect(AiConsent.kindOf('sk-ant-abc'), isNull);
    expect(AiConsent.kindOf(''), isNull);
    expect(GeminiVoiceService.modelsFor('sk-proj-abc'), isNotEmpty);
    expect(GeminiVoiceService.modelsFor('hello'), isEmpty);
  });
}
