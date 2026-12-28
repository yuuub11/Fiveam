import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum AiKind { groq, gemini, openAi }

class AiConsent {
  AiConsent._();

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

  static bool isGeminiKey(String key) =>
      key.startsWith('AIza') || key.startsWith('AQ.');

  static AiKind? kindOf(String key) {
    final k = key.trim();
    if (k.startsWith('gsk_')) return AiKind.groq;
    if (k.startsWith('sk-ant-') || k.startsWith('sk-or-')) return null;
    if (k.startsWith('sk-')) return AiKind.openAi;
    if (isGeminiKey(k)) return AiKind.gemini;
    return null;
  }

  static bool isKnownKey(String key) => kindOf(key) != null;

  static String providerOf(String apiKey) => switch (kindOf(apiKey)) {
    AiKind.groq => 'Groq',
    AiKind.openAi => 'OpenAI',
    AiKind.gemini => 'Google Gemini',
    null => 'Groq / Google Gemini / OpenAI',
  };
}
