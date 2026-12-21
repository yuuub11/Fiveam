import 'package:record/record.dart';

/// Codecs to try for a recording, best first.
/// Gemini takes no WebM (Chrome records Opus in WebM), so for a Gemini key
/// WAV comes before Opus. Groq Whisper takes WebM: Opus is smaller.
List<AudioEncoder> recordEncoders({required bool gemini}) => gemini
    ? const [AudioEncoder.aacLc, AudioEncoder.wav, AudioEncoder.opus]
    : const [AudioEncoder.aacLc, AudioEncoder.opus, AudioEncoder.wav];
