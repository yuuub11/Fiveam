import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// AI services whose keys the app can use.
enum AiKind { groq, gemini, openAi }

/// The user's yes to sending voice and text to the AI service of their key
/// (Google Play requires it). Without it nothing is sent: text is parsed on
/// the device.
class AiConsent {
  AiConsent._();

  /// Prefix of the consent keys: one yes per service, because each gets the
  /// data under its own terms.
  static const String prefix = 'ai_data_consent_';

  static String prefKeyOf(String apiKey) =>
      '${prefix}v2_${kindOf(apiKey)?.name ?? 'unknown'}';

  @visibleForTesting
  static final Map<String, Object> allForTest = {
    for (final k in AiKind.values) '${prefix}v2_${k.name}': true,
    '${prefix}v2_unknown': true,
  };

  static Future<bool> isGiven(String apiKey) async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(prefKeyOf(apiKey)) ?? false;
  }

  static Future<void> give(String apiKey) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(prefKeyOf(apiKey), true);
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
