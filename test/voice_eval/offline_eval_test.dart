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

  const files = [
    'holdout', 'hard', 'fresh', 'tough1', 'tough2', 'tough3', 'tough4', //
    'tough5', 'tough6', 'tough7', 'tough8', 'tough9',
    'tough10', 'real1', 'real2', 'real3', 'real4', 'real5', 'real6', //
    'real7', 'real8', 'real9', 'real10', 'mini', 'mine', 'fresh11', 'fresh12', 'fresh13',
    'fresh14', 'fresh15', 'fresh16', 'fresh17', 'fresh18', //
    'fresh19', 'fresh20', 'fresh21', 'fresh22', 'fresh23', 'fresh24', 'fresh25', 'fresh26', 'fresh27', 'fresh28', 'fresh29', 'fresh30', 'fresh31', 'fresh32', 'fresh33', 'fresh34', 'fresh35', 'fresh36', 'fresh37', 'fresh38',
   
   
   
    'fresh39', 'fresh40', 'fresh41', 'fresh42', 'fresh43', 'fresh44', 'fresh45', 'fresh46',
    'long1', 'long2', 'fresh47', 'long3', 'fresh48', 'long4', 'fresh49', 'long5', 'fresh50', 'long6', 'fresh51', 'fresh52', 'fresh53', 'fresh54', 'fresh55', 'fresh56', 'fresh57', 'fresh58', 'fresh59', 'fresh60', 'fresh61', //
    'fresh62', 'fresh63', 'fresh64', 'fresh65', //
    'fresh66', 'fresh67', 'fresh68', 'fresh69', //
    'fresh70', 'fresh71', 'fresh72', 'fresh73', //
    'fresh74', 'fresh75', 'fresh76', 'fresh77', //
    'fresh78', 'fresh79', 'fresh80', 'fresh81', //
    'fresh82', 'last1', 'last2', 'last3', 'last4', 'last5', 'last6', //
    'close1', 'close2', 'close3', 'close4', 'close5', 'close6', //
    'close7', 'close8', 'close9',
    'noise1', 'noise2', 'noise3', 'noise4', 'noise5', 'noise6', 'noise7', 'noise8',
  ];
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
