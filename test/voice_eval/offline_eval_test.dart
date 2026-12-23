import 'dart:io';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';
import 'package:daily_tracker_app/data/services/voice_rules.dart';
import 'package:daily_tracker_app/data/services/voice_schema.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'voice_eval.dart';

/// The deterministic part of quick add, on the phrase set
/// (test/voice_eval/cases.json). The live model check is live_eval_test.dart.
void main() {
  final set = loadCases();
  final now = set.now;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LogicalDateHelper.clock = () => now;
  });
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  test('the set has 50-100 cases and the gym case', () {
    expect(set.cases.length, inInclusiveRange(50, 100));
    final gym = set.cases.firstWhere(
      (c) => c.text == 'завтра в зал о 15.00 і почитати книгу о 18.00',
    );
    expect(gym.items.map((w) => w.time), ['15:00', '18:00']);
  });

  test('code after the model keeps every correct answer', () {
    final fails = <String>[];
    for (final c in set.cases.where((c) => c.items.isNotEmpty)) {
      final model = [
        for (final w in c.items) GeminiParsedItem.fromJson(idealAnswer(w, now)),
      ];
      final out = VoiceRules.forReview(
        GeminiVoiceService.enforceRoutingGuard(
          model,
          c.text,
          targetUiLang: 'uk',
        ),
      );
      final why = mismatch(c.items, out, now);
      if (why != null) fails.add('${c.text}: $why');
    }
    expect(fails, isEmpty, reason: fails.join('\n'));
  });

  test('no category reaches the review sheet', () {
    for (final c in set.cases) {
      final local = VoiceRules.forReview(
        GeminiVoiceService.parseOfflineUkrainian(c.text, targetUiLang: 'uk'),
      );
      expect(
        local.where((i) => i.category.isNotEmpty),
        isEmpty,
        reason: c.text,
      );
    }
  });

  // Every phrase set of the folder; cases.json has its own tests here.
  final files = [
    for (final f in Directory('test/voice_eval').listSync())
      if (f.path.endsWith('.json') && !f.path.endsWith('cases.json'))
        f.uri.pathSegments.last.replaceFirst('.json', ''),
  ]..sort();
  test('no phrase set is lost', () {
    expect(files.length, greaterThanOrEqualTo(126));
  });
  for (final file in files) {
    final held = loadCases('test/voice_eval/$file.json');

    test('$file.json: the local parser reads every phrase', () {
      LogicalDateHelper.clock = () => held.now;
      final fails = <String>[];
      for (final c in held.cases) {
        final out = VoiceRules.forReview(
          GeminiVoiceService.parseOfflineUkrainian(c.text, targetUiLang: 'uk'),
        );
        final why = mismatch(c.items, out, held.now);
        if (why != null) fails.add('${c.text}: $why');
      }
      // ignore: avoid_print
      print('[voice eval] $file: '
          '${held.cases.length - fails.length}/${held.cases.length}\n'
          '${fails.join('\n')}');
      expect(fails, isEmpty);
    });

    test('$file.json: a correct AI answer is not changed', () {
      LogicalDateHelper.clock = () => held.now;
      final fails = <String>[];
      for (final c in held.cases.where((c) => c.items.isNotEmpty)) {
        final out = VoiceRules.forReview(
          GeminiVoiceService.enforceRoutingGuard(
            [
              for (final w in c.items)
                GeminiParsedItem.fromJson(idealAnswer(w, held.now)),
            ],
            c.text,
            targetUiLang: 'uk',
          ),
        );
        final why = mismatch(c.items, out, held.now);
        if (why != null) fails.add('AI ${c.text}: $why');
      }
      // ignore: avoid_print
      if (fails.isNotEmpty) print(fails.join('\n'));
      expect(fails, isEmpty);
    });
  }

  test('local parser score (baseline, report only)', () {
    var ok = 0;
    final fails = <String>[];
    for (final c in set.cases) {
      final out = VoiceRules.forReview(
        GeminiVoiceService.parseOfflineUkrainian(c.text, targetUiLang: 'uk'),
      );
      final why = mismatch(c.items, out, now);
      if (why == null) {
        ok++;
      } else {
        fails.add('${c.text}: $why');
      }
    }
    // ignore: avoid_print
    print(
      '[voice eval] local parser: $ok/${set.cases.length}\n'
      '${fails.join('\n')}',
    );
    // The floor only stops it getting worse.
    expect(ok, greaterThanOrEqualTo(_localFloor));
  });

  test('schemas: every field required, no category, strict for Groq', () {
    final g = VoiceSchema.gemini();
    final item = (g['properties'] as Map)['items']['items'] as Map;
    expect(item['required'], VoiceSchema.fields);
    expect((item['properties'] as Map).containsKey('category'), isFalse);
    final withT = VoiceSchema.gemini(withTranscript: true);
    expect(withT['required'], ['transcript', 'items']);

    final q = VoiceSchema.groq()['json_schema'] as Map;
    expect(q['strict'], isTrue);
    final qi = (q['schema'] as Map)['properties']['items']['items'] as Map;
    expect(qi['additionalProperties'], isFalse);
    expect(qi['required'], VoiceSchema.fields);
  });

  test('the prompt is short and names no category', () {
    final p = GeminiVoiceService.planningPrompt(now: now, uiLang: 'uk');
    expect(p.length, lessThan(2600));
    expect(p.toLowerCase(), isNot(contains('category')));
    expect(p, contains('2026-12-22 (вівторок, завтра)'));
  });

  test('Groq formats go from strict schema to plain text', () {
    expect(GeminiVoiceService.groqFormats, ['schema', 'object', 'none']);
    expect(
      GeminiVoiceService.groqResponseFormat('schema')!['type'],
      'json_schema',
    );
    expect(GeminiVoiceService.groqResponseFormat('object'), {
      'type': 'json_object',
    });
    expect(GeminiVoiceService.groqResponseFormat('none'), isNull);
  });

  test('Gemini request carries the schema only in JSON mode', () {
    final s = VoiceSchema.gemini();
    final body = GeminiVoiceService.buildGeminiRequest(
      [
        {'text': 'x'},
      ],
      json: true,
      schema: s,
    );
    expect(body['generationConfig']['responseSchema'], s);
    final plain = GeminiVoiceService.buildGeminiRequest([
      {'text': 'x'},
    ], schema: s);
    expect(
      (plain['generationConfig'] as Map).containsKey('responseSchema'),
      isFalse,
    );
  });
}

/// Local parser cases that pass now; raise it when the parser gets better.
const _localFloor = 60;
