import 'dart:async';
import 'dart:convert';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/ai_consent.dart';
import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _model(http.Request r) =>
    r.url.pathSegments.last.split(':').first;

http.Response _ok(List<Map<String, dynamic>> items) => http.Response.bytes(
  utf8.encode(
    jsonEncode({
      'candidates': [
        {
          'finishReason': 'STOP',
          'content': {
            'parts': [
              {
                'text': jsonEncode({'items': items}),
              },
            ],
          },
        },
      ],
    }),
  ),
  200,
);

const _bread = {
  'type': 'task',
  'title': 'Купити хліб',
  'logical_date': '2026-12-21',
};

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({...AiConsent.allForTest});
    LogicalDateHelper.clock = () => DateTime(2026, 12, 21, 10);
  });
  tearDown(() {
    LogicalDateHelper.clock = DateTime.now;
    GeminiVoiceService.httpForTest = null;
  });

  test('a model over its limit is not asked again until it may be', () async {
    final asked = <String>[];
    GeminiVoiceService.httpForTest = MockClient((r) async {
      asked.add(_model(r));
      if (asked.length == 1) {
        return http.Response(
          '{"error":{"code":429,"details":[{"retryDelay": "33251s"}]}}',
          429,
        );
      }
      // The second model fails once too: the first must still be skipped.
      if (asked.length == 3) return http.Response('{}', 503);
      return _ok([_bread]);
    });
    final ai = GeminiVoiceService(apiKey: 'limit-test');
    await ai.parseSpeechToSchedule('купити хліб', targetUiLanguage: 'uk');
    await ai.parseSpeechToSchedule('купити хліб', targetUiLanguage: 'uk');
    expect(ai.lastAiError, isNull);
    expect(asked.toSet().length, 3);
    expect(asked.where((m) => m == asked.first).length, 1);
  });

  testWidgets('a text request goes on when one model hangs', (t) async {
    final asked = <String>[];
    GeminiVoiceService.httpForTest = MockClient((r) {
      asked.add(_model(r));
      return asked.length == 1
          ? Completer<http.Response>().future
          : Future.value(_ok([_bread]));
    });
    final ai = GeminiVoiceService(apiKey: 'hang-test');
    final done = ai.parseSpeechToSchedule(
      'купити хліб',
      targetUiLanguage: 'uk',
    );
    await t.pump(const Duration(seconds: 16));
    final items = await done;
    expect(asked.length, 2);
    expect(ai.lastAiError, isNull);
    expect(items.single.title, 'Купити хліб');
  });

  test('the AI must not copy a time to the next item', () {
    GeminiParsedItem at(String title) => GeminiParsedItem(
      type: 'scheduled_event',
      title: title,
      logicalDate: '2026-12-21',
      scheduledTime: DateTime(2026, 12, 21, 20, 15),
    );
    final out = GeminiVoiceService.enforceRoutingGuard([
      at('Подивитися серіал'),
      at('Лягти спати'),
    ], 'о 20:15 подивитися серіал і лягти спати');
    expect(out.map((i) => i.type), ['scheduled_event', 'task']);
  });

  test('a time the AI gave to one item is not added to the other', () {
    final out = GeminiVoiceService.enforceRoutingGuard([
      GeminiParsedItem(
        type: 'task',
        title: 'Купити хліб',
        logicalDate: '2026-12-21',
      ),
      GeminiParsedItem(
        type: 'scheduled_event',
        title: 'Забрати сина',
        logicalDate: '2026-12-21',
        scheduledTime: DateTime(2026, 12, 21, 18),
      ),
    ], 'хліб купити о 18 забрати сина');
    expect(out.map((i) => i.type), ['task', 'scheduled_event']);
    expect(out.first.scheduledTime, isNull);
  });

  test('"на 10" from the AI is 10:00 unless the evening was said', () {
    LogicalDateHelper.clock = () => DateTime(2026, 12, 22, 12);
    addTearDown(() => LogicalDateHelper.clock = DateTime.now);
    DateTime? at(String text) => GeminiVoiceService.enforceRoutingGuard([
      GeminiParsedItem(
        type: 'scheduled_event',
        title: 'Зустріч',
        logicalDate: '2026-12-22',
        scheduledTime: DateTime(2026, 12, 22, 22),
      ),
    ], text).single.scheduledTime;
    expect(at('на 10 у мене зустріч'), DateTime(2026, 12, 23, 10));
    expect(at('на 10 вечора у мене зустріч'), DateTime(2026, 12, 22, 22));
    expect(at('о 22 зустріч'), DateTime(2026, 12, 22, 22));
  });

  test('waking hours are in the morning, a said evening stays', () {
    List<int?> hours(String s) => [
      for (final i in GeminiVoiceService.parseOfflineUkrainian(s))
        i.scheduledTime?.hour,
    ];
    expect(hours('встати завтра о 7'), [7]);
    expect(hours('завтра встати о 6 і о 8 виїхати'), [6, 8]);
    expect(hours('завтра о 7 вечора вечеря'), [19]);
    expect(hours('завтра о 7 зустріч'), [19]);
  });
}
