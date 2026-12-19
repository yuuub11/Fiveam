import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('silence and Whisper phantom phrases count as noise', () {
    expect(GeminiVoiceService.isNoise(''), isTrue);
    expect(GeminiVoiceService.isNoise('  ... '), isTrue);
    expect(GeminiVoiceService.isNoise('Дякую за перегляд!'), isTrue);
    expect(GeminiVoiceService.isNoise('Thanks for watching'), isTrue);
    expect(GeminiVoiceService.isNoise('купити молоко'), isFalse);
  });

  test('random words make no task; clear requests do', () {
    expect(GeminiVoiceService.parseOfflineUkrainian('синій слон літає банан'),
        isEmpty);
    expect(GeminiVoiceService.looksLikeIntent('треба купити молоко'), isTrue);
    expect(GeminiVoiceService.looksLikeIntent('завтра о 9:30 зустріч'), isTrue);
    expect(GeminiVoiceService.looksLikeIntent('ну це таке собі'), isFalse);
  });

  test('full stops become commas; times keep their dot', () {
    expect(GeminiVoiceService.cleanTranscript('Купити хліб. Зустріч о 9.30. '),
        'Купити хліб, Зустріч о 9.30');
    expect(GeminiVoiceService.cleanTranscript('Одне речення.'), 'Одне речення');
  });
}
