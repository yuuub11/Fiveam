import 'package:record/record.dart';

import 'gemini_voice_service.dart';

/// The file extension of a recording.
String encoderExtension(AudioEncoder e) => switch (e) {
      AudioEncoder.wav => 'wav',
      AudioEncoder.opus => 'opus',
      _ => 'm4a',
    };

/// Longest recording that still fits the upload limit. WAV: 16 kHz, 16 bit,
/// mono = 32 000 bytes a second.
int maxSecondsFor(AudioEncoder e) => e == AudioEncoder.wav
    ? GeminiVoiceService.maxAudioBytes ~/ 32000 - 15
    : GeminiVoiceService.maxRecordSeconds;

/// Codecs to try for a recording, best first.
/// Gemini takes no WebM (Chrome records Opus in WebM), so for a Gemini key
/// WAV comes before Opus. Groq Whisper takes WebM: Opus is smaller.
List<AudioEncoder> recordEncoders({required bool gemini}) => gemini
    ? const [AudioEncoder.aacLc, AudioEncoder.wav, AudioEncoder.opus]
    : const [AudioEncoder.aacLc, AudioEncoder.opus, AudioEncoder.wav];
