@Tags(['live'])
library;

import 'dart:io';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/ai_consent.dart';
import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';
import 'package:daily_tracker_app/data/services/voice_rules.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'voice_eval.dart';

void main() {
  final key = Platform.environment['VOICE_EVAL_KEY'] ?? '';
  final name = Platform.environment['VOICE_EVAL_SET'] ?? 'cases';
  final set = loadCases('test/voice_eval/$name.json');

  test(
    'model score on the phrase set',
    () async {
      SharedPreferences.setMockInitialValues({...AiConsent.allForTest});
      LogicalDateHelper.clock = () => set.now;
      addTearDown(() => LogicalDateHelper.clock = DateTime.now);
      final ai = GeminiVoiceService(apiKey: key);
      var ok = 0, aiErrors = 0;
      final fails = <String>[];
      for (final c in set.cases) {
        final out = VoiceRules.forReview(
          await ai.parseSpeechToSchedule(c.text, targetUiLanguage: 'uk'),
        );
        final error = ai.lastAiError;
        if (error != null) aiErrors++;
        final why = error != null
            ? 'AI error: $error'
            : mismatch(c.items, out, set.now);
        if (why == null) {
          ok++;
        } else {
          fails.add('${c.text}: $why');
        }
        await Future<void>.delayed(const Duration(milliseconds: 2100));
      }
      // ignore: avoid_print
      print(
        '[voice eval] model on $name: $ok/${set.cases.length}, '
        'AI errors: $aiErrors\n${fails.join('\n')}',
      );
      final min = int.tryParse(Platform.environment['VOICE_EVAL_MIN'] ?? '');
      if (min != null) expect(ok, greaterThanOrEqualTo(min));
    },
    skip: key.isEmpty ? 'set VOICE_EVAL_KEY to run' : false,
    timeout: const Timeout(Duration(minutes: 10)),
  );
}
