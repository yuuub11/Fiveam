import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/ai_consent.dart';
import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response reply(Object body, [int code = 200, Map<String, String>? h]) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), code, headers: h ?? {});

/// An answer of a chat model (Groq, OpenAI).
http.Response chat(String? content, {String finish = 'stop', String? refusal}) =>
    reply({
      'id': 'chatcmpl-1',
      'object': 'chat.completion',
      'choices': [
        {
          'index': 0,
          'message': {
            'role': 'assistant',
            'content': content,
            'refusal': ?refusal,
          },
          'finish_reason': finish,
        },
      ],
      'usage': {'prompt_tokens': 900, 'completion_tokens': 60},
    });

/// Gemini over its free limit.
http.Response geminiLimit(String delay) => reply({
      'error': {
        'code': 429,
        'message': 'You exceeded your current quota.',
        'status': 'RESOURCE_EXHAUSTED',
        'details': [
          {
            '@type': 'type.googleapis.com/google.rpc.QuotaFailure',
            'violations': [
              {'quotaId': 'GenerateRequestsPerMinutePerProjectPerModel-FreeTier'},
            ],
          },
          {
            '@type': 'type.googleapis.com/google.rpc.RetryInfo',
            'retryDelay': delay,
          },
        ],
      },
    }, 429);

const _bread = '{"items":[{"type":"task","title":"Купити хліб",'
    '"logical_date":"2026-12-22"}]}';

void main() {
  final seen = <http.Request>[];

  void serve(FutureOr<http.Response> Function(http.Request r) answer) =>
      GeminiVoiceService.httpForTest = MockClient((r) async {
        seen.add(r);
        return answer(r);
      });

  setUp(() {
    SharedPreferences.setMockInitialValues({AiConsent.prefKey: true});
    LogicalDateHelper.clock = () => DateTime(2026, 12, 21, 10);
    GeminiVoiceService.resetForTest();
    seen.clear();
  });
  tearDown(() {
    LogicalDateHelper.clock = DateTime.now;
    GeminiVoiceService.resetForTest();
  });

  Future<(GeminiVoiceService, List<GeminiParsedItem>)> ask(String key,
      [String text = 'купити хліб завтра']) async {
    final ai = GeminiVoiceService(apiKey: key);
    return (ai, await ai.parseSpeechToSchedule(text, targetUiLanguage: 'uk'));
  }

  group('OpenAI', () {
    test('address, key and the fields new models take', () async {
      serve((_) => chat(_bread));
      final (ai, items) = await ask(' sk-proj-abc ');
      expect(ai.lastAiError, isNull);
      expect(items.single.title, 'Купити хліб');
      final r = seen.single;
      expect('${r.url}', GeminiVoiceService.openAiChatEndpoint);
      expect(r.headers['Authorization'], 'Bearer sk-proj-abc');
      final body = jsonDecode(r.body) as Map;
      expect(body['max_completion_tokens'], isPositive);
      expect(body.containsKey('temperature'), isFalse);
      expect(body.containsKey('max_tokens'), isFalse);
      expect(body['response_format']['type'], 'json_schema');
    });

    test('speech goes to the OpenAI speech model', () async {
      serve((_) => reply({'text': 'Купити хліб'}));
      final text = await GeminiVoiceService(apiKey: 'sk-proj-abc')
          .transcribeAudio(Uint8List.fromList(List.filled(400, 7)));
      expect(text, 'Купити хліб');
      final r = seen.single;
      expect('${r.url}', GeminiVoiceService.openAiAudioEndpoint);
      expect(latin1.decode(r.bodyBytes),
          contains(GeminiVoiceService.openAiSpeechModels.first));
    });

    test('Groq keeps its own fields', () async {
      serve((_) => chat(_bread));
      await ask('gsk_abc');
      final body = jsonDecode(seen.single.body) as Map;
      expect('${seen.single.url}', GeminiVoiceService.groqChatEndpoint);
      expect(body['temperature'], 0.1);
      expect(body['max_tokens'], isPositive);
    });
  });

  group('errors', () {
    // Answer -> how many requests, what the user reads.
    final cases = <String, (String, http.Response Function(), int, String)>{
      'Groq, bad key': (
        'gsk_a',
        () => reply({
              'error': {'message': 'Invalid API Key', 'code': 'invalid_api_key'},
            }, 401),
        1,
        'недійсний API ключ',
      ),
      'OpenAI, no access': (
        'sk-a',
        () => reply({
              'error': {'message': 'Not allowed'},
            }, 403),
        1,
        'недійсний API ключ',
      ),
      'Gemini, bad key': (
        'AIzaSyA',
        () => reply({
              'error': {
                'code': 400,
                'message': 'API key not valid. Please pass a valid API key.',
                'status': 'INVALID_ARGUMENT',
                'details': [
                  {'reason': 'API_KEY_INVALID'},
                ],
              },
            }, 400),
        1,
        'недійсний API ключ',
      ),
      'Gemini, limit of every model': (
        'AIzaSyB',
        () => geminiLimit('2.5s'),
        3,
        'вичерпано ліміт запитів',
      ),
      'Groq, limit of every model': (
        'gsk_b',
        () => reply({
              'error': {
                'message':
                    'Rate limit reached. Please try again in 7m12.5s.',
                'code': 'rate_limit_exceeded',
              },
            }, 429),
        4,
        'вичерпано ліміт запитів',
      ),
      'OpenAI, no such model': (
        'sk-b',
        () => reply({
              'error': {'code': 'model_not_found'},
            }, 404),
        2,
        'ШІ дав непридатну відповідь',
      ),
    };
    for (final MapEntry(key: name, value: (key, answer, asked, text))
        in cases.entries) {
      test(name, () async {
        serve((_) => answer());
        final (ai, items) = await ask(key);
        expect(seen, hasLength(asked));
        expect(GeminiVoiceService.aiErrorText(ai.lastAiError!), text);
        // The parser on the device still gives the item.
        expect(items.single.title, 'Купити хліб');
      });
    }

    test('a format the model does not know steps down', () async {
      serve((r) {
        final f = (jsonDecode(r.body) as Map)['response_format'];
        return f == null
            ? chat(_bread)
            : reply({
                'error': {
                  'message': "This model does not support response_format",
                },
              }, 400);
      });
      final (ai, _) = await ask('gsk_c');
      expect(ai.lastAiError, isNull);
      expect(
          seen.map((r) =>
              (jsonDecode(r.body) as Map)['response_format']?['type']),
          ['json_schema', 'json_object', null]);
      expect(seen.map((r) => (jsonDecode(r.body) as Map)['model']).toSet(),
          hasLength(1));
    });

    testWidgets('a model that hangs does not hold the user for a minute',
        (t) async {
      serve((_) => Completer<http.Response>().future);
      final ai = GeminiVoiceService(apiKey: 'gsk_d');
      final done =
          ai.parseSpeechToSchedule('купити хліб', targetUiLanguage: 'uk');
      // Four models, 15 s each at most.
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(seconds: 16));
      }
      final items = await done;
      expect(seen, hasLength(4));
      expect(items.single.title, 'Купити хліб');
      expect(GeminiVoiceService.aiErrorText(ai.lastAiError!),
          'ШІ не відповів вчасно');
    });
  });

  group('answers of the model', () {
    final good = <String, String>{
      'in a code block': '```json\n$_bread\n```',
      'after its thoughts': '<think>Дата {завтра}?</think>\n$_bread',
      'as a bare list': _bread.substring(9, _bread.length - 1),
      'with words around': 'Ось план: $_bread Готово.',
    };
    for (final e in good.entries) {
      test(e.key, () async {
        serve((_) => chat(e.value));
        final (ai, items) = await ask('gsk_e');
        expect(ai.lastAiError, isNull);
        expect(items.single.title, 'Купити хліб');
        expect(items.single.logicalDate, '2026-12-22');
      });
    }

    test('an empty list means nothing to add', () async {
      serve((_) => chat('{"items":[]}'));
      final (ai, items) = await ask('gsk_f');
      expect(items, isEmpty);
      expect(ai.lastAiError, isNull);
    });

    final bad = <String, http.Response Function()>{
      'cut JSON': () => chat('{"items":[{"type":"task","title":"Куп'),
      'items of a wrong type': () => chat('{"items":["хліб"]}'),
      'cut at the length limit': () => chat('{"items":[', finish: 'length'),
      'no choices': () => reply({'choices': null}),
      'a refusal': () => chat(null, refusal: 'I cannot help'),
      'not JSON at all': () => http.Response('<html>', 200),
    };
    for (final e in bad.entries) {
      test('${e.key}: the parser on the device answers', () async {
        serve((_) => e.value());
        final (ai, items) = await ask('gsk_g');
        expect(ai.lastAiError, isNotNull);
        expect(items.single.title, 'Купити хліб');
      });
    }
  });

  test('more time for a longer recording', () {
    const base = Duration(seconds: 20);
    expect(GeminiVoiceService.uploadTimeout(0, base), base);
    expect(GeminiVoiceService.uploadTimeout(5000000, base), greaterThan(base));
  });

  group('phrases', () {
    List<GeminiParsedItem> parse(String t, DateTime now) {
      LogicalDateHelper.clock = () => now;
      return GeminiVoiceService.parseOfflineUkrainian(t, targetUiLang: 'uk');
    }

    // Tuesday 10 November, a minute before and after the day start.
    final night = DateTime(2026, 11, 10, 4, 59);
    final morning = DateTime(2026, 11, 10, 5);

    test('today and tomorrow at the day start', () {
      expect(parse('сьогодні купити хліб', night).single.logicalDate, '2026-11-09');
      expect(parse('сьогодні купити хліб', morning).single.logicalDate, '2026-11-10');
      // A task: made today, due tomorrow.
      expect(parse('завтра купити хліб', night).single.deadline,
          DateTime(2026, 11, 10, 23, 59));
      expect(parse('завтра купити хліб', morning).single.deadline,
          DateTime(2026, 11, 11, 23, 59));
      expect(parse('завтра о 10 зарядка', night).single.scheduledTime,
          DateTime(2026, 11, 10, 10));
      expect(parse('завтра о 10 зарядка', morning).single.scheduledTime,
          DateTime(2026, 11, 11, 10));
    });

    test('3 at night belongs to the evening before it', () {
      for (final now in [DateTime(2026, 11, 9, 22), DateTime(2026, 11, 10, 1)]) {
        final i = parse('о 3 ночі подзвонити братові', now).single;
        expect(i.scheduledTime, DateTime(2026, 11, 10, 3), reason: '$now');
        expect(i.logicalDate, '2026-11-09', reason: '$now');
      }
    });

    test('in an hour, over midnight and over the day start', () {
      expect(parse('через годину подзвонити братові', DateTime(2026, 11, 9, 23, 30))
          .single.scheduledTime, DateTime(2026, 11, 10, 0, 30));
      expect(parse('через годину подзвонити братові', night).single.scheduledTime,
          DateTime(2026, 11, 10, 5, 59));
    });

    final noon = DateTime(2026, 11, 9, 12); // Monday
    // Phrase -> day, time.
    for (final (text, date, time) in [
      ('завтра в 10 встреча', '2026-11-10', '10:00'),
      ('послезавтра купить билеты', '2026-11-11', null),
      ('в среду в 18:00 тренировка', '2026-11-11', '18:00'),
      ('через 3 дня позвонить врачу', '2026-11-12', null),
      ('tomorrow at 3 pm call the bank', '2026-11-10', '15:00'),
      ('meeting on friday at 10:30', '2026-11-13', '10:30'),
      ('in 2 hours call mom', '2026-11-09', '14:00'),
      ('buy milk today', '2026-11-09', null),
    ]) {
      test(text, () {
        final i = parse(text, noon).single;
        final due = i.scheduledTime == null ? i.deadline : null;
        expect(due == null ? i.logicalDate : LogicalDateHelper.formatKey(due), date);
        final t = i.scheduledTime;
        expect(
            t == null
                ? null
                : '${'${t.hour}'.padLeft(2, '0')}:${'${t.minute}'.padLeft(2, '0')}',
            time);
      });
    }

    test('by Friday is a due day', () {
      expect(parse('send the report by friday', noon).single.deadline,
          DateTime(2026, 11, 13, 23, 59));
      expect(parse('сдать отчёт до пятницы', noon).single.deadline,
          DateTime(2026, 11, 13, 23, 59));
    });
  });
}
