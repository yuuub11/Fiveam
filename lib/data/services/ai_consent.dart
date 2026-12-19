import 'package:shared_preferences/shared_preferences.dart';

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

  static bool isKnownKey(String key) =>
      key.startsWith('gsk_') || isGeminiKey(key);

  /// The service a key belongs to, for the consent text.
  static String providerOf(String apiKey) {
    final k = apiKey.trim();
    if (k.startsWith('gsk_')) return 'Groq';
    if (isGeminiKey(k)) return 'Google Gemini';
    return 'Groq / Google Gemini';
  }
}
