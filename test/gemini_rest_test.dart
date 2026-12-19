import 'dart:convert';
import 'dart:typed_data';

import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Gemini REST helpers', () {
    test('audio part is base64 inline data', () {
      final part = GeminiVoiceService.geminiAudioPart(
          'audio/mp4', Uint8List.fromList([1, 2, 3]));
      expect(part, {
        'inline_data': {'mime_type': 'audio/mp4', 'data': base64Encode([1, 2, 3])},
      });
    });

    test('request body sets JSON mode and token limit only when asked', () {
      final plain = GeminiVoiceService.buildGeminiRequest([
        {'text': 'hi'},
      ]);
      expect(plain['contents'], [
        {
          'role': 'user',
          'parts': [
            {'text': 'hi'},
          ],
        },
      ]);
      expect(plain['generationConfig'], {'temperature': 0.1});

      final json = GeminiVoiceService.buildGeminiRequest(
        [
          {'text': 'hi'},
        ],
        json: true,
        maxOutputTokens: 8192,
      );
      expect(json['generationConfig'], {
        'temperature': 0.1,
        'responseMimeType': 'application/json',
        'maxOutputTokens': 8192,
      });
    });

    test('response text joins text parts and skips thought parts', () {
      final text = GeminiVoiceService.geminiResponseText({
        'candidates': [
          {
            'content': {
              'parts': [
                {'text': 'plan', 'thought': true},
                {'text': '{"items":'},
                {'text': '[]}'},
                {'thoughtSignature': 'abc'},
              ],
            },
          },
        ],
      });
      expect(text, '{"items":[]}');
    });

    test('empty or malformed response gives empty text', () {
      expect(GeminiVoiceService.geminiResponseText({}), '');
      expect(GeminiVoiceService.geminiResponseText({'candidates': []}), '');
      expect(
        GeminiVoiceService.geminiResponseText({
          'candidates': [
            {'finishReason': 'STOP'},
          ],
        }),
        '',
      );
    });

    test('an answer that stopped early throws, so the next model is tried', () {
      for (final reason in ['MAX_TOKENS', 'SAFETY']) {
        expect(
          () => GeminiVoiceService.geminiResponseText({
            'candidates': [
              {
                'finishReason': reason,
                'content': {
                  'parts': [
                    {'text': '{"items": ['},
                  ],
                },
              },
            ],
          }),
          throwsException,
          reason: reason,
        );
      }
    });

    test('blocked prompt throws', () {
      expect(
        () => GeminiVoiceService.geminiResponseText({
          'promptFeedback': {'blockReason': 'SAFETY'},
        }),
        throwsException,
      );
    });
  });
}
