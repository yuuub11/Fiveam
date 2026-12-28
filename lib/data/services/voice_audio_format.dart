import 'package:record/record.dart';

import 'gemini_voice_service.dart';

String encoderExtension(AudioEncoder e) => switch (e) {
      AudioEncoder.wav => 'wav',
      AudioEncoder.opus => 'opus',
      _ => 'm4a',
    };

int maxSecondsFor(AudioEncoder e) => e == AudioEncoder.wav
    ? GeminiVoiceService.maxAudioBytes ~/ 32000 - 15
    : GeminiVoiceService.maxRecordSeconds;

List<AudioEncoder> recordEncoders({required bool gemini}) => gemini
    ? const [AudioEncoder.aacLc, AudioEncoder.wav, AudioEncoder.opus]
    : const [AudioEncoder.aacLc, AudioEncoder.opus, AudioEncoder.wav];
