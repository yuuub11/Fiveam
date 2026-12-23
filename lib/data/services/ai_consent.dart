import 'package:shared_preferences/shared_preferences.dart';

/// AI services whose keys the app can use.
enum AiKind { groq, gemini, openAi }

/// The user's yes to sending voice and text to the AI service of their key
/// (Google Play requires it). Without it nothing is sent: text is parsed on
/// the device.
class AiConsent {
  AiConsent._();

  static const String prefKey = 'ai_data_consent_v1';

  static Future<bool> isGiven() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(prefKey) ?? false;
  }

  static Future<void> give() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(prefKey, true);
  }

  /// Google AI Studio gives `AIza…` keys and, since 2026, `AQ.…` ones.
  static bool isGeminiKey(String key) =>
      key.startsWith('AIza') || key.startsWith('AQ.');

  /// The service of a key by its form; null = not a key we can use. An
  /// Anthropic key (`sk-ant-`) is not here: its API has no speech to text. An
  /// OpenRouter key (`sk-or-`) does not work at OpenAI.
  static AiKind? kindOf(String key) {
    final k = key.trim();
    if (k.startsWith('gsk_')) return AiKind.groq;
    if (k.startsWith('sk-ant-') || k.startsWith('sk-or-')) return null;
    if (k.startsWith('sk-')) return AiKind.openAi;
    if (isGeminiKey(k)) return AiKind.gemini;
    return null;
  }

  static bool isKnownKey(String key) => kindOf(key) != null;

  /// The service a key belongs to, for the consent text.
  static String providerOf(String apiKey) => switch (kindOf(apiKey)) {
    AiKind.groq => 'Groq',
    AiKind.openAi => 'OpenAI',
    AiKind.gemini => 'Google Gemini',
    null => 'Groq / Google Gemini / OpenAI',
  };
}
