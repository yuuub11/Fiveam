import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../../core/localization/app_strings.dart';
import '../../core/utils/logical_date_helper.dart';
import '../../domain/models/planner_entities.dart';
import 'fast_ukrainian_voice_parser.dart';
import 'settings_service.dart';
import 'item_categories.dart';
import 'voice_rules.dart';
import 'ai_consent.dart';
import 'parsed_voice_item.dart';

export 'parsed_voice_item.dart';

class GeminiVoiceService {
  /// One client for all AI requests (model fallbacks reuse the connection).
  static final http.Client _defaultHttp = http.Client();
  static http.Client get _http => httpForTest ?? _defaultHttp;

  /// Tests: a fake HTTP client for AI requests.
  @visibleForTesting
  static http.Client? httpForTest;

  final String apiKey;
  static String? _cachedWorkingModel;
  static String? _cachedWorkingGroqModel;
  static DateTime? _cachedModelAt;
  static DateTime? _cachedGroqModelAt;

  /// A fallback model that worked once (for example after a 429 on the
  /// main one) is tried first for 30 minutes only: then the main model gets
  /// its turn again, not only after a restart.
  static const _modelCacheTtl = Duration(minutes: 30);

  static String? get _freshModel =>
      _cachedModelAt != null &&
          DateTime.now().difference(_cachedModelAt!) < _modelCacheTtl
      ? _cachedWorkingModel
      : null;

  static String? get _freshGroqModel =>
      _cachedGroqModelAt != null &&
          DateTime.now().difference(_cachedGroqModelAt!) < _modelCacheTtl
      ? _cachedWorkingGroqModel
      : null;

  /// How long one Gemini answer may take before the next step.
  static const _geminiTimeout = Duration(seconds: 45);

  /// Longest wait for one AI answer across all fallback models.
  static const _aiBudget = Duration(seconds: 40);

  /// Errors no other model can fix: a bad key, no network, no answer in
  /// time. Trying the next model would only make the user wait longer.
  /// A quota error (429) is per model, so the next model is still tried.
  static bool _stopsAllModels(Object e) {
    if (e is TimeoutException) return true;
    final t = e.toString();
    return t.contains('API_KEY_INVALID') ||
        t.contains('API key not valid') ||
        t.contains('PERMISSION_DENIED') ||
        t.contains('SocketException') ||
        t.contains('Failed host lookup') ||
        t.contains('ClientException');
  }

  /// Builds an ordered, deduplicated model candidate list: optional user
  /// [override] first, then [cached] (if in defaults), then [defaults].
  @visibleForTesting
  static List<String> resolvedModels(
    List<String> defaults, {
    String? cached,
    String? override,
  }) {
    final custom = override?.trim();
    final out = <String>[];
    if (custom != null && custom.isNotEmpty) out.add(custom);
    if (cached != null && defaults.contains(cached) && !out.contains(cached)) {
      out.add(cached);
    }
    for (final m in defaults) {
      if (!out.contains(m)) out.add(m);
    }
    return out;
  }

  /// Gemini models, best first. Shutdown dates:
  /// https://ai.google.dev/gemini-api/docs/deprecations
  static const List<String> _candidateModels = [
    'gemini-3.6-flash',
    'gemini-3.5-flash-lite',
    'gemini-2.5-flash-lite',
  ];

  /// Gemini REST API (the google_generative_ai SDK is discontinued).
  static const String geminiEndpoint =
      'https://generativelanguage.googleapis.com/v1beta/models';

  static const String groqChatEndpoint =
      'https://api.groq.com/openai/v1/chat/completions';
  static const String groqAudioEndpoint =
      'https://api.groq.com/openai/v1/audio/transcriptions';
  static const String groqLlmModel = 'openai/gpt-oss-120b';

  /// Groq chat models, best first. The Llama models were shut down for the
  /// free and Developer tiers on 2026-08-16 and stay only as a fallback for
  /// paid keys. Source: https://console.groq.com/docs/deprecations
  static const List<String> _groqCandidateModels = [
    groqLlmModel,
    'openai/gpt-oss-20b',
    'llama-3.3-70b-versatile',
    'llama-3.1-8b-instant',
  ];
  // Full model: fewer mistakes in Ukrainian than the turbo one.
  static const List<String> groqWhisperCandidateModels = [
    'whisper-large-v3',
    'whisper-large-v3-turbo',
  ];

  // OpenAI speaks the same API as Groq; only the address and models differ.
  // Shutdown dates: https://developers.openai.com/api/docs/deprecations
  static const String openAiChatEndpoint =
      'https://api.openai.com/v1/chat/completions';
  static const String openAiAudioEndpoint =
      'https://api.openai.com/v1/audio/transcriptions';
  static const List<String> _openAiCandidateModels = [
    'gpt-6-luna',
    'gpt-4.1-mini',
  ];
  static const List<String> openAiSpeechModels = [
    'gpt-transcribe',
    'gpt-4o-mini-transcribe',
  ];

  /// Chat models to choose from in Settings, for the service of [key].
  static List<String> modelsFor(String key) => switch (AiConsent.kindOf(key)) {
    AiKind.groq => _groqCandidateModels,
    AiKind.openAi => _openAiCandidateModels,
    AiKind.gemini => _candidateModels,
    null => const [],
  };

  GeminiVoiceService({required this.apiKey});

  /// True when the configured API key is a Groq key (`gsk_...`).
  bool get isGroqKey => AiConsent.kindOf(apiKey) == AiKind.groq;

  bool get _isOpenAiKey => AiConsent.kindOf(apiKey) == AiKind.openAi;

  /// Groq or OpenAI: speech to text first, then a chat model.
  bool get _twoSteps => isGroqKey || _isOpenAiKey;

  String get _serviceName => _isOpenAiKey ? 'OpenAI' : 'Groq';

  static String _resolveOutputLanguage(String? targetUiLanguage) {
    final raw =
        (targetUiLanguage ??
                SettingsService().cachedSettings.resolvedVoiceOutputLanguage)
            .trim()
            .toLowerCase();
    if (raw == 'ui') {
      return SettingsService().cachedSettings.language.toLowerCase() == 'en'
          ? 'en'
          : 'uk';
    }
    if (raw == 'en' || raw == 'uk') {
      return raw;
    }
    return 'uk';
  }

  /// Detects actual audio container format from magic bytes (vital on Web where AudioRecorder produces WebM).
  static ({String ext, String mimeType}) detectAudioFormat(
    Uint8List bytes, {
    String fallbackMimeType = 'audio/m4a',
  }) {
    if (bytes.length >= 4) {
      // EBML / WebM magic bytes: 1A 45 DF A3
      if (bytes[0] == 0x1A &&
          bytes[1] == 0x45 &&
          bytes[2] == 0xDF &&
          bytes[3] == 0xA3) {
        return (ext: 'webm', mimeType: 'audio/webm');
      }
      // RIFF / WAV: "RIFF" (52 49 46 46)
      if (bytes[0] == 0x52 &&
          bytes[1] == 0x49 &&
          bytes[2] == 0x46 &&
          bytes[3] == 0x46) {
        return (ext: 'wav', mimeType: 'audio/wav');
      }
      // OggS: "OggS" (4F 67 67 53)
      if (bytes[0] == 0x4F &&
          bytes[1] == 0x67 &&
          bytes[2] == 0x67 &&
          bytes[3] == 0x53) {
        return (ext: 'ogg', mimeType: 'audio/ogg');
      }
      // MP3 ID3 ("ID3") or MPEG frame sync
      if ((bytes[0] == 0x49 && bytes[1] == 0x44 && bytes[2] == 0x33) ||
          (bytes[0] == 0xFF && (bytes[1] & 0xE0) == 0xE0)) {
        return (ext: 'mp3', mimeType: 'audio/mp3');
      }
    }
    final lower = fallbackMimeType.toLowerCase();
    if (lower.contains('webm')) return (ext: 'webm', mimeType: 'audio/webm');
    if (lower.contains('wav')) return (ext: 'wav', mimeType: 'audio/wav');
    if (lower.contains('ogg')) return (ext: 'ogg', mimeType: 'audio/ogg');
    if (lower.contains('mp3') || lower.contains('mpeg')) {
      return (ext: 'mp3', mimeType: 'audio/mp3');
    }
    return (ext: 'm4a', mimeType: 'audio/m4a');
  }

  /// Single-shot multimodal audio transcription + structured parsing
  Future<({String transcript, List<GeminiParsedItem> items})>
  transcribeAndParseAudio(
    Uint8List audioBytes, {
    String mimeType = 'audio/m4a',
    String speechLanguage = 'auto', // 'auto' | 'uk' | 'en'
    String? targetUiLanguage,
  }) async {
    lastAiError = null;
    // The voice leaves the device only with the user's consent (the sheet
    // asks first; this guards any other caller).
    if (!await AiConsent.isGiven()) {
      throw StateError('AI data consent not given');
    }
    final uiLang = _resolveOutputLanguage(targetUiLanguage);
    // Gemini takes at most ~20 MB per request (base64 adds a third) and
    // Groq Whisper 25 MB: a longer recording fails anyway, so say it here.
    if (audioBytes.length > maxAudioBytes) {
      throw Exception(tr(
        'Запис задовгий. Скажіть коротше (до 10 хвилин).',
        'The recording is too long. Keep it under 10 minutes.',
      ));
    }
    final detected = detectAudioFormat(audioBytes, fallbackMimeType: mimeType);
    final effectiveMimeType = detected.mimeType;

    // If Groq key is configured, use Groq Whisper + Groq multi-model LLM
    if (_twoSteps) {
      final transcript = cleanTranscript(
        await _transcribeAudioWithGroq(
          audioBytes,
          mimeType: effectiveMimeType,
          speechLanguage: speechLanguage,
        ),
      );
      final items = await parseSpeechToSchedule(
        transcript,
        targetUiLanguage: uiLang,
      );
      return (transcript: transcript, items: items);
    }

    // The spoken language is always detected; the chosen one sets titles.
    const speechHintLabel = 'Ukrainian or English (auto-detect)';
    final rules = planningPrompt(
      now: LogicalDateHelper.clock(),
      uiLang: uiLang,
      categoryRule: _categoryRuleFor(await _userCategories()),
      withTranscript: true,
    );

    final prompt = [
      geminiAudioPart(effectiveMimeType, audioBytes),
      {
        'text':
            'Транскрибуй цей голосовий запис (мова запису: '
            '$speechHintLabel) і розбий його на дії за правилами нижче.\n\n'
            '$rules',
      },
    ];

    try {
      final raw = (await _generateWithFallback(prompt)).trim();
      if (raw.isNotEmpty) {
        final decoded = jsonDecode(_extractJsonPayload(raw));
        if (decoded is Map<String, dynamic>) {
          final transcript = cleanTranscript(
            (decoded['transcript'] as String?) ?? '',
          );
          final rawItems = (decoded['items'] as List?) ?? const [];
          final parsedItems = rawItems
              .whereType<Map<String, dynamic>>()
              .take(GeminiParsedItem.maxItems)
              .map(GeminiParsedItem.fromJson)
              .toList();
          if (isNoise(transcript)) {
            return (transcript: '', items: const <GeminiParsedItem>[]);
          }
          // An answer with "items": [] means "nothing to add" (a question,
          // noise), as in parseSpeechToSchedule: the offline parser must not
          // invent items then.
          final explicitEmpty =
              decoded['items'] is List && (decoded['items'] as List).isEmpty;
          if (transcript.isNotEmpty) {
            final items = parsedItems.isNotEmpty
                ? enforceRoutingGuard(
                    parsedItems,
                    transcript,
                    targetUiLang: uiLang,
                  )
                : explicitEmpty
                    ? const <GeminiParsedItem>[]
                    : parseOfflineUkrainian(transcript, targetUiLang: uiLang);
            return (transcript: transcript, items: items);
          }
          // A valid answer that heard nothing: silence. Sending the audio
          // again (transcription, then a text request) only makes the user
          // wait up to a minute for the same empty result.
          if (explicitEmpty) {
            return (transcript: '', items: const <GeminiParsedItem>[]);
          }
        }
      }
    } catch (e) {
      // No network, no time left or a bad key: the two-step fallback would
      // fail the same way and only make the user wait twice as long.
      if (_stopsAllModels(e)) rethrow;
      debugPrint('[GEMINI SINGLE-SHOT AUDIO FALLBACK] $e');
    }

    // Fallback to transcription + AI/local parser
    final transcript = cleanTranscript(
      await transcribeAudio(
        audioBytes,
        mimeType: effectiveMimeType,
        speechLanguage: speechLanguage,
      ),
    );
    final items = await parseSpeechToSchedule(
      transcript,
      targetUiLanguage: uiLang,
    );
    return (transcript: transcript, items: items);
  }

  Future<String> _transcribeAudioWithGroq(
    Uint8List audioBytes, {
    String mimeType = 'audio/m4a',
    String speechLanguage = 'auto',
    String? customWhisperModel,
  }) async {
    final models = <String>{
      if (customWhisperModel != null && customWhisperModel.trim().isNotEmpty)
        customWhisperModel.trim(),
      ...(_isOpenAiKey ? openAiSpeechModels : groqWhisperCandidateModels),
    }.toList();

    final detected = detectAudioFormat(audioBytes, fallbackMimeType: mimeType);
    Object? lastError;

    for (final modelName in models) {
      final request =
          http.MultipartRequest(
              'POST',
              Uri.parse(
                  _isOpenAiKey ? openAiAudioEndpoint : groqAudioEndpoint));
      request.headers['Authorization'] = 'Bearer ${apiKey.trim()}';
      request.fields['model'] = modelName;
      request.fields['response_format'] = 'json';
      request.fields['temperature'] = '0';
      // No 'language' field: Whisper detects the spoken language itself.
      // A forced language (e.g. ru while the user speaks Ukrainian) loses
      // words. The chosen language only sets the language of the titles.
      request.files.add(
        http.MultipartFile.fromBytes(
          'file',
          audioBytes,
          filename: 'voice_input.${detected.ext}',
        ),
      );

      // The send covers the upload: a long recording on a slow uplink needs
      // more than 20 s.
      final streamed = await _http
          .send(request)
          .timeout(uploadTimeout(audioBytes.length, const Duration(seconds: 20)));
      // The body can stall too (connection lost while it arrives).
      final response = await http.Response.fromStream(
        streamed,
      ).timeout(const Duration(seconds: 20));
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final decoded = jsonDecode(utf8.decode(response.bodyBytes));
        final text = (decoded['text'] as String?)?.trim() ?? '';
        if (text.isNotEmpty) {
          return text;
        }
      }
      lastError = Exception(
        '$_serviceName speech HTTP ${response.statusCode} ($modelName): ${response.body}',
      );
      if (response.statusCode != 404 &&
          response.statusCode != 429 &&
          response.statusCode < 500) {
        break;
      }
    }
    throw lastError ?? Exception('$_serviceName transcription failed');
  }

  /// Transcribes raw audio bytes into text using Groq Whisper or Gemini 2.5 Multimodal
  Future<String> transcribeAudio(
    Uint8List audioBytes, {
    String mimeType = 'audio/m4a',
    String speechLanguage = 'auto',
  }) async {
    final detected = detectAudioFormat(audioBytes, fallbackMimeType: mimeType);
    if (_twoSteps) {
      return _transcribeAudioWithGroq(
        audioBytes,
        mimeType: detected.mimeType,
        speechLanguage: speechLanguage,
      );
    }

    // The spoken language is always detected (see _transcribeAudioWithGroq).
    const langHint =
        'мовою оригіналу (українською або англійською)';

    final prompt = [
      // The format read from the bytes (web records WebM, not m4a).
      geminiAudioPart(detected.mimeType, audioBytes),
      {
        'text':
            'Транскрибуй цей голосовий запис $langHint. '
            'Поверни виключно транскрибований текст сказаного без лапок, пояснень чи привітань. '
            'Якщо чути плани, завдання, лабораторні чи звички, виклади їх точно.',
      },
    ];

    final modelsToTry = resolvedModels(
      _candidateModels,
      cached: _freshModel,
      override: SettingsService().cachedSettings.customAiModel,
    );

    dynamic lastError;
    // One time budget for all models, as in _generateWithFallback: the same
    // recording was sent up to 6 times.
    final sw = Stopwatch()..start();
    try {
      for (final modelName in modelsToTry) {
        if (sw.elapsed > _aiBudget) break;
        try {
          final text = (await _geminiGenerate(modelName, prompt)).trim();
          if (text.isNotEmpty) {
            _cachedWorkingModel = modelName;
            _cachedModelAt = DateTime.now();
            return text;
          }
        } catch (e) {
          lastError = e;
          if (_stopsAllModels(e)) break;
          // The error holds the answer body: debug builds only.
          if (kDebugMode) {
            debugPrint(
              '[GEMINI TRANSCRIBE FALLBACK] Model $modelName failed: $e, trying next...',
            );
          }
        }
      }
    } finally {
      _forgetBody();
    }

    throw lastError ??
        Exception(
          tr(
            'Не вдалося транскрибувати аудіо через Gemini API',
            'Could not transcribe the audio with the Gemini API',
          ),
        );
  }

  /// Builds an inline audio part for a Gemini request.
  @visibleForTesting
  static Map<String, dynamic> geminiAudioPart(
    String mimeType,
    Uint8List bytes,
  ) => {
    'inline_data': {'mime_type': mimeType, 'data': base64Encode(bytes)},
  };

  /// The JSON body of one Gemini generateContent request.
  @visibleForTesting
  static Map<String, dynamic> buildGeminiRequest(
    List<Map<String, dynamic>> parts, {
    bool json = false,
    int? maxOutputTokens,
  }) => {
    'contents': [
      {'role': 'user', 'parts': parts},
    ],
    'generationConfig': {
      'temperature': 0.1,
      if (json) 'responseMimeType': 'application/json',
      'maxOutputTokens': ?maxOutputTokens,
    },
  };

  /// The text of a Gemini answer, without thought parts. Throws when blocked
  /// or cut off (MAX_TOKENS, SAFETY), so the next model is tried.
  @visibleForTesting
  static String geminiResponseText(Map<String, dynamic> body) {
    final candidates = body['candidates'];
    if (candidates is! List || candidates.isEmpty) {
      final reason = (body['promptFeedback'] as Map?)?['blockReason'];
      if (reason != null) throw Exception('Gemini blocked the prompt: $reason');
      return '';
    }
    final first = candidates.first as Map?;
    final finish = first?['finishReason'];
    if (finish != null &&
        finish != 'STOP' &&
        finish != 'FINISH_REASON_UNSPECIFIED') {
      throw Exception('Gemini stopped early: $finish');
    }
    final parts = (first?['content'] as Map?)?['parts'];
    if (parts is! List) return '';
    return parts
        .whereType<Map>()
        .where((p) => p['thought'] != true)
        .map((p) => p['text'])
        .whereType<String>()
        .join();
  }

  (List<Map<String, dynamic>>, bool, int?)? _lastBodySig;
  String? _lastBody;

  /// Drops the encoded request (it can hold a whole recording).
  void _forgetBody() {
    _lastBodySig = null;
    _lastBody = null;
  }

  /// One Gemini generateContent call. Throws on an HTTP error. The error text
  /// keeps the API body (API_KEY_INVALID, PERMISSION_DENIED) for
  /// [_stopsAllModels].
  Future<String> _geminiGenerate(
    String modelName,
    List<Map<String, dynamic>> parts, {
    bool json = false,
    int? maxOutputTokens,
  }) async {
    // The same parts go to every model in turn: the body (with the audio
    // as base64, ~19 MB for a long recording) is encoded once, not again
    // for each model.
    final sig = (parts, json, maxOutputTokens);
    final body = _lastBodySig != null &&
            identical(_lastBodySig!.$1, parts) &&
            _lastBodySig!.$2 == json &&
            _lastBodySig!.$3 == maxOutputTokens
        ? _lastBody!
        : jsonEncode(
            buildGeminiRequest(
              parts,
              json: json,
              maxOutputTokens: maxOutputTokens,
            ),
          );
    _lastBodySig = sig;
    _lastBody = body;
    final response = await _http
        .post(
          Uri.parse('$geminiEndpoint/$modelName:generateContent'),
          headers: {
            'Content-Type': 'application/json',
            'x-goog-api-key': apiKey.trim(),
          },
          body: body,
        )
        .timeout(uploadTimeout(body.length, _geminiTimeout));
    final text = utf8.decode(response.bodyBytes);
    if (response.statusCode != 200) {
      throw Exception('Gemini API ${response.statusCode} ($modelName): $text');
    }
    return geminiResponseText(jsonDecode(text) as Map<String, dynamic>);
  }

  Future<String> _generateWithFallback(
    List<Map<String, dynamic>> prompt,
  ) async {
    final modelsToTry = resolvedModels(
      _candidateModels,
      cached: _freshModel,
      override: SettingsService().cachedSettings.customAiModel,
    );

    dynamic lastError;
    // All models together get one budget: 4 slow models must not keep the
    // user waiting for minutes.
    final sw = Stopwatch()..start();
    try {
      for (final modelName in modelsToTry) {
        if (sw.elapsed > _aiBudget) break;
        try {
          final response = await _geminiGenerate(
            modelName,
            prompt,
            json: true,
            // A long dictation (10+ items) must not be cut off.
            maxOutputTokens: 8192,
          );
          _cachedWorkingModel = modelName;
          _cachedModelAt = DateTime.now();
          return response;
        } catch (e) {
          if (kDebugMode) {
            debugPrint(
              '[GEMINI FALLBACK] Model $modelName failed: $e, trying next candidate...',
            );
          }
          lastError = e;
          if (_stopsAllModels(e)) break;
        }
      }
    } finally {
      _forgetBody();
    }
    throw lastError ??
        Exception(
          tr(
            'Не вдалося підключитися до жодної моделі Gemini з цим API ключем',
            'Could not reach any Gemini model with this API key',
          ),
        );
  }

  /// Multi-model Groq JSON completion with automatic fallback across available Groq models
  Future<String> _generateWithGroqChat(
    String systemPrompt,
    String userMessage,
  ) async {
    final modelsToTry = resolvedModels(
      _isOpenAiKey ? _openAiCandidateModels : _groqCandidateModels,
      cached: _freshGroqModel,
      override: SettingsService().cachedSettings.customAiModel,
    );

    dynamic lastError;
    var fatal = false;
    // One budget for every model and format (it was up to 4 x 2 x 15 s).
    final sw = Stopwatch()..start();
    for (final modelName in modelsToTry) {
      if (fatal) break;
      for (final useJsonObjectFormat in [true, false]) {
        final left = _aiBudget - sw.elapsed;
        if (left < const Duration(seconds: 2)) {
          lastError ??= TimeoutException('$_serviceName: no time left');
          fatal = true;
          break;
        }
        try {
          final bodyMap = <String, dynamic>{
            'model': modelName,
            // A long dictation (10+ items) must not be cut off. The newer
            // OpenAI models take only this name and no temperature.
            if (_isOpenAiKey)
              'max_completion_tokens': 8192
            else ...{'temperature': 0.1, 'max_tokens': 8192},
            'messages': [
              {'role': 'system', 'content': systemPrompt},
              {'role': 'user', 'content': userMessage},
            ],
          };
          if (useJsonObjectFormat) {
            bodyMap['response_format'] = {'type': 'json_object'};
          }

          final response = await _http
              .post(
                Uri.parse(_isOpenAiKey
                    ? openAiChatEndpoint
                    : groqChatEndpoint),
                headers: {
                  'Authorization': 'Bearer ${apiKey.trim()}',
                  'Content-Type': 'application/json',
                },
                body: jsonEncode(bodyMap),
              )
              .timeout(left < const Duration(seconds: 15)
                  ? left
                  : const Duration(seconds: 15));

          if (response.statusCode >= 200 && response.statusCode < 300) {
            final decoded =
                jsonDecode(utf8.decode(response.bodyBytes))
                    as Map<String, dynamic>;
            final choices = decoded['choices'] as List?;
            // Cut off at max_tokens: the JSON is broken, so the next model
            // tries (as geminiResponseText does for MAX_TOKENS).
            if (choices != null &&
                choices.isNotEmpty &&
                choices.first['finish_reason'] == 'length') {
              lastError = Exception('$_serviceName answer cut off ($modelName)');
              break;
            }
            if (choices != null && choices.isNotEmpty) {
              final content = choices.first['message']?['content'] as String?;
              if (content != null && content.trim().isNotEmpty) {
                _cachedWorkingGroqModel = modelName;
                _cachedGroqModelAt = DateTime.now();
                return content.trim();
              }
            }
          }

          // If model_not_found (404) or decommissioned, skip directly to next model
          if (response.statusCode == 404 ||
              response.body.contains('model_not_found')) {
            lastError = Exception(
              '$_serviceName API 404 ($modelName): ${response.body}',
            );
            break;
          }
          // If 400 with json_object format unsupported, retry same model without response_format
          if (response.statusCode == 400 && useJsonObjectFormat) {
            continue;
          }
          lastError = Exception(
            '$_serviceName API error ${response.statusCode} ($modelName): ${response.body}',
          );
          // A bad key fails for every model; a 429 limit is per model.
          if (response.statusCode == 401 || response.statusCode == 403) {
            fatal = true;
          }
          break;
        } catch (e) {
          lastError = e;
          // No network: every model fails the same way. A slow model or a
          // bad answer from one model is no reason to skip the others.
          final t = e.toString();
          if (t.contains('SocketException') ||
              t.contains('Failed host lookup') ||
              t.contains('ClientException')) {
            fatal = true;
          }
          break;
        }
      }
    }
    throw lastError ?? Exception('All $_serviceName models failed');
  }

  /// [base] plus one second per 50 KB sent (about 400 kbit/s uplink).
  @visibleForTesting
  static Duration uploadTimeout(int bytes, Duration base) =>
      base + Duration(seconds: bytes ~/ 50000);

  static final _thinkBlockRe = RegExp(r'<think>[\s\S]*?</think>');

  static String _extractJsonPayload(String raw) {
    String cleanJson = raw.trim();
    // Strip <think>...</think> blocks if emitted by reasoning models (e.g. qwen3)
    cleanJson = cleanJson
        .replaceAll(_thinkBlockRe, '')
        .trim();
    if (cleanJson.startsWith('```')) {
      final lines = cleanJson.split('\n');
      if (lines.length > 2) {
        cleanJson = lines.sublist(1, lines.length - 1).join('\n').trim();
      }
    }
    final firstBracket = cleanJson.indexOf('[');
    final firstBrace = cleanJson.indexOf('{');
    if (firstBracket != -1 && (firstBrace == -1 || firstBracket < firstBrace)) {
      final lastBracket = cleanJson.lastIndexOf(']');
      if (lastBracket != -1) {
        cleanJson = cleanJson.substring(firstBracket, lastBracket + 1);
      }
    } else if (firstBrace != -1) {
      final lastBrace = cleanJson.lastIndexOf('}');
      if (lastBrace != -1) {
        cleanJson = cleanJson.substring(firstBrace, lastBrace + 1);
      }
    }
    return cleanJson;
  }

  /// The one set of planning rules and the answer format, for typed text
  /// and for audio (then the answer also holds "transcript"). Both paths
  /// must read speech the same way.
  static String planningPrompt({
    required DateTime now,
    required String uiLang,
    required String categoryRule,
    bool withTranscript = false,
  }) {
    final today = LogicalDateHelper.formatKey(
      LogicalDateHelper.getLogicalDate(now),
    );
    final tomorrow = LogicalDateHelper.formatKey(
      LogicalDateHelper.addDays(LogicalDateHelper.getLogicalDate(now), 1),
    );
    final outputLangDirective = switch (uiLang) {
      'en' =>
        'ENGLISH ("en"). Always translate and write "title" in clean, natural, idiomatic English (e.g. "Go to the gym", "Meet with a friend", "Finish physics lab", "Drink 2 liters of water"). NEVER mix languages in one title!',
      _ =>
        'UKRAINIAN ("uk", українською мовою). ЗАВЖДИ пиши "title" і "description" українською з великої літери. Слово не з української мови перекладай на українську. Англійські назви й терміни (Arduino, Python, Google Docs, Zoom) залишай англійською: "зробити проект Arduino" -> "Зробити проєкт Arduino".',
    };
    final transcriptLine = withTranscript
        ? '\n  "transcript": "точний текст сказаного мовою оригіналу",'
        : '';
    return '''
Ти — розумний ШІ-асистент планування дня, завдань, звичок та навчальних дедлайнів КПІ.
Вхідний текст — це жива розмовна мова користувача (українською або англійською), яка може містити слова-паразити, паузи та декілька різних намірів в одному реченні.
КРИТИЧНА ВИМОГА ДО МОВИ ВИВОДУ: Обрана мова створення записів — $outputLangDirective

Поточний контекст часу:
- Реальний поточний час: ${now.toIso8601String()}
- Поточна логічна дата (доба триває з 05:00 до 04:59 наступного дня): $today
- Завтрашня логічна дата: $tomorrow

КРИТИЧНІ ПРАВИЛА АНАЛІЗУ ТА ТИПІЗАЦІЇ ("type"):
0. СУВОРІСТЬ: додавай пункт ТІЛЬКИ якщо в тексті є справа, подія, звичка або завдання — сказані прямо або чітким натяком ("треба", "потрібно", "не забути", "завтра", "о 15:00", дієслово дії).
   Якщо текст безглуздий, випадковий набір слів, жарт, питання без дії, шум або розмова не про плани — поверни {"items": []}.
   НІКОЛИ не вигадуй пункти, назви чи час, яких не було в тексті. Краще порожній список, ніж вигаданий пункт.
   МОВА: українська може містити англійські назви й терміни.
   КАТЕГОРІЯ ("category"): $categoryRule
1. ДОЗВОЛЕНІ ТИПИ: ТІЛЬКИ "scheduled_event", "task", "kpi_task", "habit".
   ЗАБОРОНЕНО використовувати "kpi_lesson" — розклад уроків/пар КПІ є фіксованим і через голосовий помічник НЕ додається!
2. "habit": коли сказано слово "звичка"/"habit" АБО повторення ("кожен день", "щодня", "по буднях", "3 рази на тиждень", "every day") — див. правило C.
   Приклад: "додай звичку про те, щоб я кожен день випивав 2 літри води" -> type: "habit", title: "Випивати 2 літри води" (для uk).
3. "kpi_task": Якщо користувач говорить про навчальне завдання університету/КПІ: лабораторну роботу ("другу лабораторну", "лабу", "ЛР"), домашнє завдання ("ДЗ", "домашку"), МКР, РГР, курсову, реферат або підготовку до предмету КПІ.
   Приклад: "доробити лабу з фізики сьогодні" -> type: "kpi_task", title: "Доробити лабу з фізики" (для uk), subject_name: "Загальна фізика", deadline: "${today}T23:59:00".
4. "scheduled_event" (План на день): Будь-яка справа або подія (наприклад, похід у зал, тренування, зустріч з другом, кава), ДЕ ВКАЗАНО ЧАС ("на три години", "о 14:00", "в 6 вечора", "at 3 pm").
   Приклад: "потом мне на 3 часа надо встретиться с другом" -> type: "scheduled_event", title: "Зустрітися з другом" (для uk), scheduled_time: "${today}T15:00:00", duration_minutes: 60, alarm_required: true.
5. "task" (Завдання): Звичайна справа БЕЗ конкретного часу доби (і не звичка, і не лабораторна/ДЗ КПІ).

${VoiceRules.promptRules(now: now)}
ПРАВИЛА ФОРМУВАННЯ НАЗВИ ("title"):
- Повністю очищуй назву від розмовного сміття: прибирай "так", "смотри", "дивись", "ну", "окей", "додай мені, будь ласка", "щоб я міг", "то что мне надо", "про те, щоб я кожен день", "мені потрібно", "мне надо", "потом мне", а також прибирай час ("на три години", "на 3 часа", "о 15:00", "сегодня", "до завтрашнього дня") із самої назви!
- Формулюй назву коротко, природно і грамотно мовою $uiLang ("Ходити в зал", "Зустрітися з другом", "Доробити лабу з фізики").
- Якщо сказано годину від 1 до 8 без слова "ранку"/"утра"/"am" (наприклад "на три години", "на 3 часа", "о 3-й", "о 8-й"), завжди став денний/вечірній час 13:00..20:00 ("на 3 часа" = 15:00).

Поверни ВИКЛЮЧНО валідний JSON об'єкт з ключем "items":
{$transcriptLine
  "items": [
    {
      "type": "scheduled_event" | "task" | "kpi_task" | "habit",
      "title": "Чиста коротка назва мовою $uiLang",
      "description": "деталі за правилом L або null",
      "scheduled_time": "YYYY-MM-DDTHH:mm:00" або null,
      "deadline": "YYYY-MM-DDTHH:mm:00" або null,
      "duration_minutes": 60,
      "alarm_required": true | false,
      "priority": "low" | "medium" | "high",
      "category": "одна з категорій користувача або порожній рядок",
      "logical_date": "YYYY-MM-DD",
      "subject_name": "Назва предмету КПІ або null",
      "is_weekly": false,
      "repeat_days": [1, 2, 3, 4, 5, 6, 7] або null,
      "times_per_week": 7 або null
    }
  ]
}
''';
  }

  /// Parses natural Ukrainian or English speech/text into structured daily items
  /// and outputs titles in the chosen voice output language ('uk' or 'en').
  Future<List<GeminiParsedItem>> parseSpeechToSchedule(
    String transcript, {
    String? targetUiLanguage,
  }) async {
    lastAiError = null;
    // Silence, noise or a Whisper phantom phrase: add nothing.
    if (isNoise(transcript)) return const [];
    final uiLang = _resolveOutputLanguage(targetUiLanguage);
    // No consent: the text stays on the device (offline parser).
    if (!await AiConsent.isGiven()) {
      return parseOfflineUkrainian(transcript, targetUiLang: uiLang);
    }
    final systemPrompt = planningPrompt(
      now: LogicalDateHelper.clock(),
      uiLang: uiLang,
      categoryRule: _categoryRuleFor(await _userCategories()),
    );

    try {
      final String jsonText;
      if (_twoSteps) {
        jsonText = await _generateWithGroqChat(
          systemPrompt,
          'Вхідне повідомлення користувача:\n"$transcript"',
        );
      } else {
        jsonText = await _generateWithFallback([
          {
            'text':
                '$systemPrompt\n\nВхідне повідомлення користувача:\n"$transcript"',
          },
        ]);
      }

      if (jsonText.trim().isEmpty) {
        lastAiError = Exception('empty AI answer');
        return parseOfflineUkrainian(transcript, targetUiLang: uiLang);
      }

      final cleanJson = _extractJsonPayload(jsonText);
      final dynamic decoded = jsonDecode(cleanJson);
      List<GeminiParsedItem> parsed = [];
      if (decoded is List) {
        parsed = decoded
            .whereType<Map<String, dynamic>>()
            .take(GeminiParsedItem.maxItems)
            .map(GeminiParsedItem.fromJson)
            .toList();
      } else if (decoded is Map<String, dynamic> && decoded['items'] is List) {
        parsed = (decoded['items'] as List)
            .whereType<Map<String, dynamic>>()
            .take(GeminiParsedItem.maxItems)
            .map(GeminiParsedItem.fromJson)
            .toList();
      }

      // A valid answer with no items means "nothing to add" (noise, a
      // question): the offline parser must not invent items from words
      // like "завтра". It runs only when the answer is not usable.
      final explicitEmpty =
          (decoded is List && decoded.isEmpty) ||
          (decoded is Map &&
              decoded['items'] is List &&
              (decoded['items'] as List).isEmpty);
      if (parsed.isEmpty) {
        if (explicitEmpty) return const [];
        lastAiError = Exception('unusable AI answer');
        return parseOfflineUkrainian(transcript, targetUiLang: uiLang);
      }

      return enforceRoutingGuard(parsed, transcript, targetUiLang: uiLang);
    } catch (e) {
      debugPrint('[AI PARSE ERROR, FALLING BACK TO OFFLINE PARSER] $e');
      // The screen tells the user why the answer came without AI.
      lastAiError = e;
      return parseOfflineUkrainian(transcript, targetUiLang: uiLang);
    }
  }

  /// The AI error of the last parse, when the offline parser was used
  /// instead. Null when the AI answered.
  Object? lastAiError;

  /// Largest recording sent to the AI (about 29 minutes of 64 kbit/s m4a;
  /// the recorder stops itself at [maxRecordSeconds] long before that).
  static const int maxAudioBytes = 14 * 1024 * 1024;

  /// The recorder stops by itself after this time (10 minutes).
  static const int maxRecordSeconds = 10 * 60;

  /// A short reason for the user: bad key, limit, no network or timeout.
  static String aiErrorText(Object e) {
    final t = e.toString();
    if (t.contains('API_KEY_INVALID') ||
        t.contains('API key not valid') ||
        t.contains('invalid_api_key') ||
        t.contains(' 401') ||
        t.contains(' 403')) {
      return tr('недійсний API ключ', 'invalid API key');
    }
    if (t.contains('Quota exceeded') ||
        t.contains('RESOURCE_EXHAUSTED') ||
        t.contains('rate_limit') ||
        t.contains(' 429')) {
      return tr('вичерпано ліміт запитів', 'request limit reached');
    }
    if (t.contains('SocketException') ||
        t.contains('Failed host lookup') ||
        t.contains('ClientException')) {
      return tr('немає мережі', 'no network');
    }
    if (e is TimeoutException || t.contains('TimeoutException')) {
      return tr('ШІ не відповів вчасно', 'the AI did not answer in time');
    }
    return tr('ШІ дав непридатну відповідь', 'the AI answer was not usable');
  }

  /// Fixes the types the AI gave: no `kpi_lesson`; `habit` only when the user
  /// said so; with a time `scheduled_event`, without `task`. Titles are
  /// cleaned and localized.
  static List<GeminiParsedItem> enforceRoutingGuard(
    List<GeminiParsedItem> items,
    String originalTranscript, {
    String? targetUiLang,
    List<GeminiParsedItem>? localItems,
  }) {
    final uiLang = _resolveOutputLanguage(targetUiLang);
    final allowHabits =
        FastUkrainianVoiceParser.hasExplicitHabitKeyword(originalTranscript) ||
        VoiceRules.hasRepeatIntent(originalTranscript);
    // The offline path passes its own result: no second parse.
    final localFallbackItems = localItems ??
        FastUkrainianVoiceParser.parse(
          originalTranscript,
          targetLanguage: uiLang,
        );
    // Each AI item gets the local item about the same thing (shared words),
    // not the one at the same index: the AI may order or split phrases
    // differently, and a time must not move to another phrase.
    final localFor = matchLocalItems(items, localFallbackItems);

    final normalized = items.asMap().entries.map((entry) {
      final idx = entry.key;
      var item = entry.value;
      final localMatch = localFor[idx];

      // 0. Never allow kpi_lesson from voice assistant
      if (item.type == 'kpi_lesson') {
        item = item.copyWith(type: 'kpi_task', category: 'Study');
      }

      // 1. Strict Habit Guard: demote hallucinated habits when user didn't say "звичка"/"habit"
      if (item.type == 'habit' && !allowHabits) {
        if (localMatch != null && localMatch.type == 'kpi_task') {
          item = item.copyWith(
            type: 'kpi_task',
            subjectName: item.subjectName ?? localMatch.subjectName,
          );
        } else if (item.scheduledTime != null) {
          item = item.copyWith(type: 'scheduled_event', alarmRequired: true);
        } else {
          item = item.copyWith(type: 'task');
        }
      }

      // 2. Ensure KPI tasks always have a canonical subjectName
      if (item.type == 'kpi_task') {
        // Only this item's own words: the whole dictation may name another
        // subject ("тест з практичної" must not become "Загальна фізика"
        // because physics is mentioned in another sentence).
        final canonicalFromItem = FastUkrainianVoiceParser.extractKpiSubject(
          '${item.subjectName ?? ''} ${item.title}',
        );
        final resolvedSubject =
            canonicalFromItem ??
            item.subjectName ??
            (uiLang == 'en' ? 'General (KPI)' : 'Загальне (КПІ)');
        item = item.copyWith(subjectName: resolvedSubject, category: 'Study');
      }

      // 3. Evening Hour Normalization for bare hours 1..8, only when no
      // part of the day was said ("о 7 вранці" is 07:00: the AI was right).
      if (localMatch != null &&
          !_saysDayPart(originalTranscript) &&
          item.scheduledTime != null &&
          localMatch.scheduledTime != null &&
          item.scheduledTime!.hour >= 1 &&
          item.scheduledTime!.hour <= 8 &&
          localMatch.scheduledTime!.hour == item.scheduledTime!.hour + 12) {
        item = item.copyWith(scheduledTime: localMatch.scheduledTime);
      }

      // 4. Clean and localize title if needed
      final localizedTitle = FastUkrainianVoiceParser.localizeTitleForUi(
        item.title,
        uiLang,
      );
      if (localizedTitle.isNotEmpty && localizedTitle != item.title) {
        item = item.copyWith(title: localizedTitle);
      }

      if (item.type == 'task' && item.scheduledTime != null) {
        item = item.copyWith(type: 'scheduled_event', alarmRequired: true);
      } else if (item.type == 'task' &&
          item.scheduledTime == null &&
          localMatch?.scheduledTime != null) {
        item = item.copyWith(
          type: 'scheduled_event',
          scheduledTime: localMatch!.scheduledTime,
          durationMinutes: localMatch.durationMinutes,
          alarmRequired: true,
        );
      } else if (item.type == 'scheduled_event' && item.scheduledTime == null) {
        if (localMatch?.scheduledTime != null) {
          item = item.copyWith(
            scheduledTime: localMatch!.scheduledTime,
            durationMinutes: localMatch.durationMinutes,
            alarmRequired: true,
          );
        } else {
          item = item.copyWith(type: 'task', alarmRequired: false);
        }
      }

      return VoiceRules.normalize(item, transcript: originalTranscript);
    })
        // A plain task more than 7 days ahead is not added (as offline).
        .where((i) => !VoiceRules.beyondWindow(i))
        .toList();

    // One timed phrase with no "і/та/," ("О 15:00 піти в зал"): the AI
    // sometimes splits it into an event and a duplicate task. Keep the
    // event. With joined actions every AI item is kept (rule M).
    if (localFallbackItems.length == 1 &&
        localFallbackItems.first.type == 'scheduled_event' &&
        normalized.length > 1 &&
        !VoiceRules.hasSeveralActions(originalTranscript)) {
      final scheduledOnly = normalized
          .where((i) => i.type == 'scheduled_event')
          .toList();
      if (scheduledOnly.isNotEmpty) return [scheduledOnly.first];
    }
    return normalized;
  }

  static final _dayPart = RegExp(
      r'(ранку|вранці|зранку|утра|утром|ночі|вночі|уночі|ночи|ночью|morning|\bam\b|a\.m)',
      caseSensitive: false,
      unicode: true);

  static bool _saysDayPart(String text) => _dayPart.hasMatch(text);

  /// Word stems (first 4 letters of words of 3+ letters) of a title.
  static final _nonWordRuns = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

  static Set<String> _stems(String text) => {
        for (final w in text
            .toLowerCase()
            .split(_nonWordRuns))
          if (w.length >= 3) w.length > 4 ? w.substring(0, 4) : w,
      };

  /// For each AI item, the local item with the most shared title words
  /// (each local item used once). No shared word: null.
  static List<GeminiParsedItem?> matchLocalItems(
    List<GeminiParsedItem> ai,
    List<GeminiParsedItem> local,
  ) {
    final result = List<GeminiParsedItem?>.filled(ai.length, null);
    final used = <int>{};
    final localStems = [for (final l in local) _stems(l.title)];
    for (var i = 0; i < ai.length; i++) {
      final stems = _stems(ai[i].title);
      var best = -1, bestScore = 0;
      for (var j = 0; j < local.length; j++) {
        if (used.contains(j)) continue;
        final score = stems.intersection(localStems[j]).length;
        if (score > bestScore) {
          best = j;
          bestScore = score;
        }
      }
      if (best >= 0) {
        used.add(best);
        result[i] = local[best];
      }
    }
    return result;
  }

  /// The user's own categories (Settings → plan/task categories).
  static Future<List<String>> _userCategories() async {
    try {
      // Through the owner: it also moves the older category list.
      return await ItemCategories.load();
    } catch (_) {
      return const [];
    }
  }

  /// Prompt line: pick only a user category that fits the meaning.
  static String _categoryRuleFor(List<String> cats) => cats.isEmpty
      ? 'завжди порожній рядок "" (у користувача немає категорій).'
      : 'ТІЛЬКИ одна з категорій користувача: ${cats.map((c) => '"$c"').join(', ')} — '
            'і тільки якщо справа явно підходить за змістом (піти в зал -> тренування, '
            'лікар чи аптека -> здоров\'я). Якщо жодна не підходить — порожній рядок "". '
            'Не вигадуй нових категорій.';

  /// Whisper writes sentences with full stops; the app shows them as one
  /// line joined by commas ("9.30" stays as is).
  static final _dotBeforeSpace = RegExp(r'\.(\s+)');
  static final _trailingDotsSpaces = RegExp(r'[.\s]+$');
  static final _doubleComma = RegExp(r',\s*,');

  static String cleanTranscript(String text) {
    var t = text.trim().replaceAll(_dotBeforeSpace, ', ');
    t = t.replaceAll(_trailingDotsSpaces, '');
    return t.replaceAll(_doubleComma, ',');
  }

  /// Phrases Whisper writes for silence or noise (not real speech).
  static const _hallucinations = [
    'дякую за перегляд',
    'субтитр',
    'продовження слідує',
    'спасибо за просмотр',
    'thanks for watching',
    'thank you for watching',
    'subtitles by',
    'редактор субтитров',
    'підписуйтесь',
    'подписывайтесь',
  ];

  /// True when the transcript is empty, noise, or a known Whisper phrase.
  static final _notLetterOrDigit = RegExp(r'[^\p{L}\p{N}]', unicode: true);

  static bool isNoise(String text) {
    final t = text.trim().toLowerCase();
    if (t.replaceAll(_notLetterOrDigit, '').length < 3) {
      return true;
    }
    return _hallucinations.any(t.contains);
  }

  /// Words that ask to do something: a task can be made from such text.
  static final RegExp _intent = RegExp(
    r'(треба|потрібно|необхідно|маю|мені|не забу|нагада|зроби|зробити|додай|'
    r'запиши|купи|купити|піти|сходи|подзвони|написати|напиши|прочита|вивчи|'
    r'здати|закінчи|підготу|сьогодні|завтра|понеділ|вівтор|серед|четвер|'
    r"п.ятниц|субот|неділ|о \d|\d{1,2}[:.]\d{2}|"
    r'надо|нужно|сделать|купить|позвонить|напомни|сегодня|'
    r'need to|have to|remind|buy|call|finish|today|tomorrow|at \d)',
    caseSensitive: false,
  );

  static bool looksLikeIntent(String text) =>
      !isNoise(text) && _intent.hasMatch(text);

  /// High-accuracy offline Ukrainian/English intent extractor for habits, tasks, KPI, and schedule
  static List<GeminiParsedItem> parseOfflineUkrainian(
    String transcript, {
    String? targetUiLang,
  }) {
    final uiLang = _resolveOutputLanguage(targetUiLang);
    final parsed = FastUkrainianVoiceParser.parse(
      transcript,
      targetLanguage: uiLang,
    );
    // "через 10 днів купити хліб": the date is past the 7-day window, so
    // nothing is added (not a task for today).
    if (parsed.isEmpty && FastUkrainianVoiceParser.skippedBeyondWindow > 0) {
      return const [];
    }
    if (parsed.isEmpty) {
      // Nothing recognised: add a task only when the words clearly ask
      // for one. Random speech, noise or a question adds nothing.
      if (!looksLikeIntent(transcript)) return const [];
      final title = FastUkrainianVoiceParser.localizeTitleForUi(
        transcript.trim(),
        uiLang,
      );
      return [
        GeminiParsedItem(
          type: 'task',
          title: title,
          logicalDate: LogicalDateHelper.formatKey(
            LogicalDateHelper.currentLogicalDate(),
          ),
          priority: PriorityLevel.low,
          category: 'General',
        ),
      ];
    }
    // No request words: keep only a habit (the word "звичка" was said) or an
    // item with a spoken time; a lone word or noise adds nothing.
    final kept = looksLikeIntent(transcript)
        ? parsed
        : parsed
              .where((i) => i.type == 'habit' || i.scheduledTime != null)
              .toList();
    if (kept.isEmpty) return const [];
    return enforceRoutingGuard(kept, transcript,
        targetUiLang: uiLang, localItems: parsed);
  }
}
