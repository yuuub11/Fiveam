import 'dart:async';
import 'dart:convert';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/ai_consent.dart';
import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _answer({bool empty = false}) => http.Response.bytes(
      utf8.encode(jsonEncode({
        'candidates': [
          {
            'finishReason': 'STOP',
            'content': {
              'parts': [
                {
                  'text': jsonEncode({
                    'items': empty ? [] : [
                      {'type': 'task', 'title': 'Купити хліб', 'logical_date': '2026-12-28'},
                    ],
                  }),
                },
              ],
            },
          },
        ],
      })),
      200,
    );

void main() {
  final asked = <String>[];
  final bodies = <Map<String, dynamic>>[];

  void serve(Future<http.Response> Function(String model) answer) {
    asked.clear();
    bodies.clear();
    GeminiVoiceService.httpForTest = MockClient((r) {
      final model = r.url.pathSegments.last.split(':').first;
      asked.add(model);
      bodies.add(jsonDecode(r.body) as Map<String, dynamic>);
      return answer(model);
    });
  }

  Future<int> phrase(String key) async =>
      (await GeminiVoiceService(apiKey: key).parseSpeechToSchedule('купити хліб')).length;

  setUp(() {
    SharedPreferences.setMockInitialValues({...AiConsent.allForTest});
    LogicalDateHelper.clock = () => DateTime(2026, 12, 28, 10);
  });
  tearDown(() {
    LogicalDateHelper.clock = DateTime.now;
    GeminiVoiceService.httpForTest = null;
    GeminiVoiceService.waitScale = 1;
  });

  test('no model answers: two are asked, then the local result comes', () async {
    GeminiVoiceService.waitScale = 0.1;
    serve((_) => Completer<http.Response>().future);
    expect(await phrase('AIzaWaitAll'), 1);
    expect(asked, ['gemini-3.6-flash', 'gemini-3.5-flash-lite']);
  });

  test('a silent model is skipped by the next phrase', () async {
    GeminiVoiceService.waitScale = 0.1;
    serve((m) => m == 'gemini-3.6-flash'
        ? Completer<http.Response>().future
        : Future.value(_answer()));
    await phrase('AIzaWaitOne');
    await phrase('AIzaWaitOne');
    expect(asked,
        ['gemini-3.6-flash', 'gemini-3.5-flash-lite', 'gemini-3.5-flash-lite']);
  });

  test('the request asks for little thinking', () async {
    serve((_) => Future.value(_answer()));
    await phrase('AIzaThinking');
    expect(bodies.single['generationConfig']['thinkingConfig'], {'thinkingLevel': 'LOW'});
  });

  test('a long dictation gets more time', () {
    expect(GeminiVoiceService.textWait(40),
        (const Duration(seconds: 8), const Duration(seconds: 16)));
    expect(GeminiVoiceService.textWait(5000),
        (const Duration(seconds: 20), const Duration(seconds: 40)));
  });

  test('an empty AI answer does not drop a list', () async {
    serve((_) => Future.value(_answer(empty: true)));
    final list = await GeminiVoiceService(apiKey: 'AIzaEmpty')
        .parseSpeechToSchedule('1. ЛР 6\n2. ДЗ 2.12\nхімія');
    expect(list.map((i) => i.title), ['ЛР 6', 'ДЗ 2.12']);
  });

  test('a model that the user chose gets its full time', () async {
    await SettingsService().getSettings();
    await SettingsService().saveSettings(
        SettingsService().cachedSettings.copyWith(customAiModel: 'gemini-my-pro'));
    addTearDown(() => SettingsService().saveSettings(
        SettingsService().cachedSettings.copyWith(customAiModel: '')));
    GeminiVoiceService.waitScale = 0.01;
    serve((_) => Future.delayed(const Duration(milliseconds: 400), _answer));
    await phrase('AIzaOwnModel');
    expect(asked, ['gemini-my-pro']);
    expect((bodies.single['generationConfig'] as Map).containsKey('thinkingConfig'), isFalse);
  });
}
