import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../../core/localization/app_strings.dart';
import '../../core/utils/logical_date_helper.dart';
import '../../domain/models/planner_entities.dart';
import 'fast_ukrainian_voice_parser.dart';
import 'settings_service.dart';
import 'voice_schema.dart';
import 'voice_rules.dart';
import 'ai_consent.dart';
import 'parsed_voice_item.dart';
import 'quick_add_list.dart';
import 'teacher_message.dart';
import 'thing_numbers.dart';
import '../../core/utils/error_log.dart';

export 'parsed_voice_item.dart';

class GeminiVoiceService {
  static http.Client _defaultHttp = http.Client();
  static http.Client get _http => httpForTest ?? _defaultHttp;

  static void cancelRequests() {
    if (_running == 0) return;
    _defaultHttp.close();
    _defaultHttp = http.Client();
  }

  static int _running = 0;

  static Future<T> _tracked<T>(Future<T> Function() op) async {
    _running++;
    try {
      return await op();
    } finally {
      _running--;
    }
  }

  @visibleForTesting
  static void resetForTest() {
    httpForTest = null;
    _cachedWorkingModel = null;
    _cachedModelAt = null;
    _workingChatModel.clear();
    _limitedUntil.clear();
  }

  @visibleForTesting
  static http.Client? httpForTest;

  final String apiKey;
  static String? _cachedWorkingModel;
  static DateTime? _cachedModelAt;

  static final Map<AiKind?, (String, DateTime)> _workingChatModel = {};

  static const _modelCacheTtl = Duration(minutes: 30);

  static String? get _freshModel =>
      _cachedModelAt != null &&
          DateTime.now().difference(_cachedModelAt!) < _modelCacheTtl
      ? _cachedWorkingModel
      : null;

  String? get _freshChatModel {
    final known = _workingChatModel[AiConsent.kindOf(apiKey)];
    return known != null &&
            DateTime.now().difference(known.$2) < _modelCacheTtl
        ? known.$1
        : null;
  }

  static const _geminiTimeout = Duration(seconds: 45);

  static const _aiBudget = Duration(seconds: 40);

  static const _textTimeout = Duration(seconds: 8);
  static const _textBudget = Duration(seconds: 16);
  static const _ownModelTimeout = Duration(seconds: 15);

  @visibleForTesting
  static (Duration model, Duration all) textWait(int length) {
    final extra = Duration(seconds: (length ~/ 100).clamp(0, 12));
    return (
      (_textTimeout + extra) * waitScale,
      (_textBudget + extra * 2) * waitScale,
    );
  }

  @visibleForTesting
  static double waitScale = 1;

  static final Map<(String, String), DateTime> _limitedUntil = {};
  static final _retryDelay = RegExp(r'"retryDelay":\s*"(\d+)');

  static final _tryAgainIn =
      RegExp(r'try again in (?:(\d+)h)?(?:(\d+)m(?!s))?(?:([\d.]+)(ms|s))?');

  static void clearLimits() => _limitedUntil.clear();

  static String _keyHash(String key) =>
      sha256.convert(utf8.encode(key)).toString().substring(0, 16);

  void _noteLimit(String model, Object error, {String? retryAfter}) {
    final text = error.toString();
    if (!text.contains(' 429 ')) return;
    final wait = retryWait(text, retryAfter: retryAfter);
    if (wait != null) {
      _limitedUntil[(_keyHash(apiKey), model)] = DateTime.now().add(wait);
    }
  }

  @visibleForTesting
  static Duration? retryWait(String text, {String? retryAfter}) {
    final header = num.tryParse(retryAfter?.trim() ?? '');
    if (header != null) return Duration(seconds: header.ceil());
    final g = _retryDelay.firstMatch(text);
    if (g != null) return Duration(seconds: int.parse(g[1]!));
    final m = _tryAgainIn.firstMatch(text);
    if (m == null) return null;
    final last = double.tryParse(m[3] ?? '') ?? 0;
    final wait = Duration(
      hours: int.tryParse(m[1] ?? '') ?? 0,
      minutes: int.tryParse(m[2] ?? '') ?? 0,
      milliseconds: (m[4] == 'ms' ? last : last * 1000).ceil(),
    );
    return wait == Duration.zero ? null : wait;
  }

  List<String> _withinLimit(List<String> models) {
    final now = DateTime.now();
    final hash = _keyHash(apiKey);
    final free = [
      for (final m in models)
        if (_limitedUntil[(hash, m)]?.isBefore(now) ?? true) m,
    ];
    return free.isEmpty ? models : free;
  }

  static bool _stopsAllModels(Object e) {
    if (e is TimeoutException) return true;
    final t = e.toString();
    return t.contains('API_KEY_INVALID') ||
        t.contains('API key not valid') ||
        t.contains('PERMISSION_DENIED') ||
        _badKeyStatus.hasMatch(t) ||
        t.contains('SocketException') ||
        t.contains('Failed host lookup') ||
        t.contains('ClientException');
  }

  static final _badKeyStatus = RegExp(r'^Exception: \S+ (?:API|speech HTTP) 40[13] ');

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

  static const List<String> _candidateModels = [
    'gemini-3.6-flash',
    'gemini-3.5-flash-lite',
    'gemini-3.8-flash',
  ];

  static const String geminiEndpoint =
      'https://generativelanguage.googleapis.com/v1beta/models';

  static const String groqChatEndpoint =
      'https://api.groq.com/openai/v1/chat/completions';
  static const String groqAudioEndpoint =
      'https://api.groq.com/openai/v1/audio/transcriptions';
  static const String groqLlmModel = 'openai/gpt-oss-120b';

  static const List<String> _groqCandidateModels = [
    groqLlmModel,
    'openai/gpt-oss-20b',
    'llama-3.3-70b-versatile',
    'llama-3.1-8b-instant',
  ];
  static const List<String> groqWhisperCandidateModels = [
    'whisper-large-v3',
    'whisper-large-v3-turbo',
  ];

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

  static List<String> modelsFor(String key) => switch (AiConsent.kindOf(key)) {
    AiKind.groq => _groqCandidateModels,
    AiKind.openAi => _openAiCandidateModels,
    AiKind.gemini => _candidateModels,
    null => const [],
  };

  GeminiVoiceService({required this.apiKey});

  bool get isGroqKey => AiConsent.kindOf(apiKey) == AiKind.groq;

  bool get _isOpenAiKey => AiConsent.kindOf(apiKey) == AiKind.openAi;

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

  static ({String ext, String mimeType}) detectAudioFormat(
    Uint8List bytes, {
    String fallbackMimeType = 'audio/m4a',
  }) {
    if (bytes.length >= 4) {
      if (bytes[0] == 0x1A &&
          bytes[1] == 0x45 &&
          bytes[2] == 0xDF &&
          bytes[3] == 0xA3) {
        return (ext: 'webm', mimeType: 'audio/webm');
      }
      if (bytes[0] == 0x52 &&
          bytes[1] == 0x49 &&
          bytes[2] == 0x46 &&
          bytes[3] == 0x46) {
        return (ext: 'wav', mimeType: 'audio/wav');
      }
      if (bytes[0] == 0x4F &&
          bytes[1] == 0x67 &&
          bytes[2] == 0x67 &&
          bytes[3] == 0x53) {
        return (ext: 'ogg', mimeType: 'audio/ogg');
      }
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

  Future<({String transcript, List<GeminiParsedItem> items})>
  transcribeAndParseAudio(
    Uint8List audioBytes, {
    String mimeType = 'audio/m4a',
    String speechLanguage = 'auto',
    String? targetUiLanguage,
  }) async {
    lastAiError = null;
    if (!await AiConsent.isGiven(apiKey)) {
      throw StateError('AI data consent not given');
    }
    final uiLang = _resolveOutputLanguage(targetUiLanguage);
    if (audioBytes.length > maxAudioBytes) {
      throw Exception(tr(
        'Запис задовгий. Скажіть коротше (до 10 хвилин).',
        'The recording is too long. Keep it under 10 minutes.',
      ));
    }
    final detected = detectAudioFormat(audioBytes, fallbackMimeType: mimeType);
    final effectiveMimeType = detected.mimeType;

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

    const speechHintLabel = 'Ukrainian, English or Russian (auto-detect)';
    final rules = planningPrompt(
      now: LogicalDateHelper.clock(),
      uiLang: uiLang,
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
      final raw = (await _generateWithFallback(
        prompt,
        schema: VoiceSchema.gemini(withTranscript: true),
      )).trim();
      if (raw.isNotEmpty) {
        final decoded = jsonDecode(_extractJsonPayload(raw));
        if (decoded is Map<String, dynamic>) {
          final transcript = cleanTranscript(
            decoded['transcript'] is String ? decoded['transcript'] : '',
          );
          final rawItems =
              decoded['items'] is List ? decoded['items'] as List : const [];
          final parsedItems = rawItems
              .whereType<Map<String, dynamic>>()
              .take(GeminiParsedItem.maxItems)
              .map(GeminiParsedItem.fromJson)
              .toList();
          if (isNoise(transcript)) {
            return (transcript: '', items: const <GeminiParsedItem>[]);
          }
          final explicitEmpty =
              decoded['items'] is List && (decoded['items'] as List).isEmpty;
          if (transcript.isNotEmpty) {
            final items = parsedItems.isNotEmpty
                ? enforceRoutingGuard(
                    parsedItems,
                    transcript,
                    targetUiLang: uiLang,
                  )
                : explicitEmpty && QuickAddList.read(transcript) == null
                    ? const <GeminiParsedItem>[]
                    : parseOfflineUkrainian(transcript, targetUiLang: uiLang);
            return (transcript: transcript, items: items);
          }
          if (explicitEmpty) {
            return (transcript: '', items: const <GeminiParsedItem>[]);
          }
        }
      }
    } catch (e) {
      if (_stopsAllModels(e)) rethrow;
      ErrorLog.note('GEMINI SINGLE-SHOT AUDIO FALLBACK', e);
    }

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

    for (final modelName in _withinLimit(models)) {
      final request =
          http.MultipartRequest(
              'POST',
              Uri.parse(
                  _isOpenAiKey ? openAiAudioEndpoint : groqAudioEndpoint));
      request.headers['Authorization'] = 'Bearer ${apiKey.trim()}';
      request.fields['model'] = modelName;
      request.fields['response_format'] = 'json';
      request.fields['temperature'] = '0';
      request.files.add(
        http.MultipartFile.fromBytes(
          'file',
          audioBytes,
          filename: 'voice_input.${detected.ext}',
        ),
      );

      try {
        final streamed = await _tracked(() => _http
            .send(request)
            .timeout(uploadTimeout(audioBytes.length, const Duration(seconds: 20))));
        final response = await http.Response.fromStream(
          streamed,
        ).timeout(const Duration(seconds: 20));
        if (response.statusCode >= 200 && response.statusCode < 300) {
          final decoded = jsonDecode(utf8.decode(response.bodyBytes));
          final said = decoded is Map ? decoded['text'] : null;
          return said is String ? said.trim() : '';
        }
        lastError = Exception(
          '$_serviceName speech HTTP ${response.statusCode} ($modelName): ${response.body}',
        );
        _noteLimit(modelName, lastError,
            retryAfter: response.headers['retry-after']);
        if (response.statusCode != 404 &&
            response.statusCode != 429 &&
            response.statusCode < 500) {
          break;
        }
      } catch (e) {
        lastError = e is Exception ? e : Exception('$e');
        if (_stopsAllModels(e)) break;
      }
    }
    throw lastError ?? Exception('$_serviceName transcription failed');
  }

  Future<String> transcribeAudio(
    Uint8List audioBytes, {
    String mimeType = 'audio/m4a',
    String speechLanguage = 'auto',
  }) async {
    if (!await AiConsent.isGiven(apiKey)) {
      throw StateError('AI data consent not given');
    }
    final detected = detectAudioFormat(audioBytes, fallbackMimeType: mimeType);
    if (_twoSteps) {
      return _transcribeAudioWithGroq(
        audioBytes,
        mimeType: detected.mimeType,
        speechLanguage: speechLanguage,
      );
    }

    const langHint =
        'мовою оригіналу (українською або англійською)';

    final prompt = [
      geminiAudioPart(detected.mimeType, audioBytes),
      {
        'text':
            'Транскрибуй цей голосовий запис $langHint. '
            'Поверни виключно транскрибований текст сказаного без лапок, пояснень чи привітань. '
            'Якщо чути плани, завдання, лабораторні чи звички, виклади їх точно.',
      },
    ];

    final modelsToTry = _withinLimit(resolvedModels(
      _candidateModels,
      cached: _freshModel,
      override: SettingsService().cachedSettings.customAiModel,
    ));

    dynamic lastError;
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
          _noteLimit(modelName, e);
          if (_stopsAllModels(e)) break;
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

  @visibleForTesting
  static Map<String, dynamic> geminiAudioPart(
    String mimeType,
    Uint8List bytes,
  ) => {
    'inline_data': {'mime_type': mimeType, 'data': base64Encode(bytes)},
  };

  @visibleForTesting
  static Map<String, dynamic> buildGeminiRequest(
    List<Map<String, dynamic>> parts, {
    bool json = false,
    int? maxOutputTokens,
    Map<String, dynamic>? schema,
    String? thinkingLevel,
  }) => {
    'contents': [
      {'role': 'user', 'parts': parts},
    ],
    'generationConfig': {
      'temperature': 0.1,
      if (json) 'responseMimeType': 'application/json',
      if (json && schema != null) 'responseSchema': schema,
      'maxOutputTokens': ?maxOutputTokens,
      if (thinkingLevel != null)
        'thinkingConfig': {'thinkingLevel': thinkingLevel},
    },
  };

  @visibleForTesting
  static String geminiResponseText(Map<String, dynamic> body) {
    final candidates = body['candidates'];
    if (candidates is! List || candidates.isEmpty) {
      final feedback = body['promptFeedback'];
      final reason = feedback is Map ? feedback['blockReason'] : null;
      if (reason != null) throw Exception('Gemini blocked the prompt: $reason');
      return '';
    }
    final first = candidates.first;
    if (first is! Map) return '';
    final finish = first['finishReason'];
    if (finish != null &&
        finish != 'STOP' &&
        finish != 'FINISH_REASON_UNSPECIFIED') {
      throw Exception('Gemini stopped early: $finish');
    }
    final content = first['content'];
    final parts = content is Map ? content['parts'] : null;
    if (parts is! List) return '';
    return parts
        .whereType<Map>()
        .where((p) => p['thought'] != true)
        .map((p) => p['text'])
        .whereType<String>()
        .join();
  }

  (List<Map<String, dynamic>>, bool, int?, Map<String, dynamic>?, String?)?
      _lastBodySig;
  String? _lastBody;

  void _forgetBody() {
    _lastBodySig = null;
    _lastBody = null;
  }

  Future<String> _geminiGenerate(
    String modelName,
    List<Map<String, dynamic>> parts, {
    bool json = false,
    int? maxOutputTokens,
    Map<String, dynamic>? schema,
    Duration? timeout,
  }) async {
    final thinking = _candidateModels.contains(modelName) ? 'LOW' : null;
    final sig = (parts, json, maxOutputTokens, schema, thinking);
    final body = _lastBodySig != null &&
            identical(_lastBodySig!.$1, parts) &&
            _lastBodySig!.$2 == json &&
            _lastBodySig!.$3 == maxOutputTokens &&
            identical(_lastBodySig!.$4, schema) &&
            _lastBodySig!.$5 == thinking
        ? _lastBody!
        : jsonEncode(
            buildGeminiRequest(
              parts,
              json: json,
              schema: schema,
              maxOutputTokens: maxOutputTokens,
              thinkingLevel: thinking,
            ),
          );
    _lastBodySig = sig;
    _lastBody = body;
    final response = await _tracked(() => _http
        .post(
          Uri.parse('$geminiEndpoint/$modelName:generateContent'),
          headers: {
            'Content-Type': 'application/json',
            'x-goog-api-key': apiKey.trim(),
          },
          body: body,
        )
        .timeout(timeout ?? uploadTimeout(body.length, _geminiTimeout)));
    final text = utf8.decode(response.bodyBytes);
    if (response.statusCode != 200) {
      throw Exception('Gemini API ${response.statusCode} ($modelName): $text');
    }
    final decoded = jsonDecode(text);
    return decoded is Map<String, dynamic> ? geminiResponseText(decoded) : '';
  }

  Future<String> _generateWithFallback(
    List<Map<String, dynamic>> prompt, {
    Map<String, dynamic>? schema,
    int typedLength = 0,
  }) async {
    final modelsToTry = _withinLimit(resolvedModels(
      _candidateModels,
      cached: _freshModel,
      override: SettingsService().cachedSettings.customAiModel,
    ));
    final textOnly = !prompt.any((p) => p.containsKey('inline_data'));
    final (shortWait, textBudget) = textWait(typedLength);
    final ownModel =
        (SettingsService().cachedSettings.customAiModel ?? '').trim().isNotEmpty;
    final budget = textOnly && !ownModel ? textBudget : _aiBudget;
    final modelWait = ownModel ? _ownModelTimeout : shortWait;

    dynamic lastError;
    final sw = Stopwatch()..start();
    try {
      for (final modelName in modelsToTry) {
        final left = budget - sw.elapsed;
        if (left < const Duration(seconds: 1) * waitScale) break;
        try {
          final response = await _geminiGenerate(
            modelName,
            prompt,
            json: true,
            schema: schema,
            maxOutputTokens: 8192,
            timeout: !textOnly
                ? null
                : left < modelWait
                ? left
                : modelWait,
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
          _noteLimit(modelName, e);
          if (textOnly && e is TimeoutException) continue;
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

  Future<String> _generateWithGroqChat(
    String systemPrompt,
    String userMessage,
  ) async {
    final modelsToTry = _withinLimit(resolvedModels(
      _isOpenAiKey ? _openAiCandidateModels : _groqCandidateModels,
      cached: _freshChatModel,
      override: SettingsService().cachedSettings.customAiModel,
    ));

    dynamic lastError;
    var fatal = false;
    final sw = Stopwatch()..start();
    for (final modelName in modelsToTry) {
      if (fatal) break;
      for (final format in groqFormats) {
        final left = _aiBudget - sw.elapsed;
        if (left < const Duration(seconds: 2)) {
          lastError ??= TimeoutException('$_serviceName: no time left');
          fatal = true;
          break;
        }
        try {
          final bodyMap = <String, dynamic>{
            'model': modelName,
            if (_isOpenAiKey)
              'max_completion_tokens': 8192
            else ...{'temperature': 0.1, 'max_tokens': 8192},
            'messages': [
              {'role': 'system', 'content': systemPrompt},
              {'role': 'user', 'content': userMessage},
            ],
          };
          final rf = groqResponseFormat(format);
          if (rf != null) bodyMap['response_format'] = rf;

          final response = await _tracked(() => _http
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
                  : const Duration(seconds: 15)));

          if (response.statusCode >= 200 && response.statusCode < 300) {
            final decoded = jsonDecode(utf8.decode(response.bodyBytes));
            final choices = decoded is Map ? decoded['choices'] : null;
            final first =
                choices is List && choices.isNotEmpty ? choices.first : null;
            final choice = first is Map ? first : const {};
            final message =
                choice['message'] is Map ? choice['message'] as Map : const {};
            if (choice['finish_reason'] == 'length') {
              lastError = Exception('$_serviceName answer cut off ($modelName)');
              break;
            }
            final content = message['content'];
            if (content is String && content.trim().isNotEmpty) {
              _workingChatModel[AiConsent.kindOf(apiKey)] =
                  (modelName, DateTime.now());
              return content.trim();
            }
            final refusal = message['refusal'];
            lastError = Exception(refusal is String && refusal.isNotEmpty
                ? '$_serviceName refused ($modelName): $refusal'
                : '$_serviceName gave an empty answer ($modelName)');
            break;
          }

          if (response.statusCode == 404 ||
              response.body.contains('model_not_found')) {
            lastError = Exception(
              '$_serviceName API 404 ($modelName): ${response.body}',
            );
            break;
          }
          lastError = Exception(
            '$_serviceName API error ${response.statusCode} ($modelName): ${response.body}',
          );
          if (response.statusCode == 400 &&
              format != groqFormats.last &&
              _formatError.hasMatch(response.body)) {
            continue;
          }
          _noteLimit(modelName, lastError,
              retryAfter: response.headers['retry-after']);
          if (response.statusCode == 401 || response.statusCode == 403) {
            fatal = true;
          }
          break;
        } catch (e) {
          lastError = e;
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

  static final _formatError = RegExp(
      r'response_format|json_schema|json_object|json_validate|structured|schema',
      caseSensitive: false);

  static const groqFormats = ['schema', 'object', 'none'];

  @visibleForTesting
  static Map<String, dynamic>? groqResponseFormat(String format) =>
      switch (format) {
        'schema' => VoiceSchema.groq(),
        'object' => {'type': 'json_object'},
        _ => null,
      };

  @visibleForTesting
  static Duration uploadTimeout(int bytes, Duration base) =>
      base + Duration(seconds: bytes ~/ 50000);

  static final _thinkBlockRe = RegExp(r'<think>[\s\S]*?</think>');

  static String _extractJsonPayload(String raw) {
    String cleanJson = raw.trim();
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

  static String planningPrompt({
    required DateTime now,
    required String uiLang,
    bool withTranscript = false,
  }) {
    final today = LogicalDateHelper.formatKey(
      LogicalDateHelper.getLogicalDate(now),
    );
    final lang = uiLang == 'en'
        ? 'англійською (English), природно: "Go to the gym"'
        : 'українською: "Піти в зал". Назви продуктів і термінів (Python, Zoom) лишай як є';
    final shape = [if (withTranscript) 'transcript', 'items: [${VoiceSchema.fields.join(', ')}]'].join('; ');
    return '''
Ти розбираєш фразу користувача (українською, англійською або російською) на пункти плану. Відповідай лише JSON: $shape.
Сьогодні: $today. Пиши title і description $lang.
${VoiceRules.promptRules(now: now)}''';
  }

  Future<List<GeminiParsedItem>> parseSpeechToSchedule(
    String transcript, {
    String? targetUiLanguage,
  }) async {
    lastAiError = null;
    if (isNoise(transcript)) return const [];
    final uiLang = _resolveOutputLanguage(targetUiLanguage);
    if (!await AiConsent.isGiven(apiKey)) {
      return parseOfflineUkrainian(transcript, targetUiLang: uiLang);
    }
    final systemPrompt = planningPrompt(
      now: LogicalDateHelper.clock(),
      uiLang: uiLang,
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
        ], schema: VoiceSchema.gemini(), typedLength: transcript.length);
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

      final explicitEmpty =
          (decoded is List && decoded.isEmpty) ||
          (decoded is Map &&
              decoded['items'] is List &&
              (decoded['items'] as List).isEmpty);
      if (parsed.isEmpty) {
        final list = QuickAddList.read(transcript);
        if (list != null) return list.parse(uiLang);
        if (explicitEmpty) return const [];
        lastAiError = Exception('unusable AI answer');
        return parseOfflineUkrainian(transcript, targetUiLang: uiLang);
      }

      return enforceRoutingGuard(parsed, transcript, targetUiLang: uiLang);
    } catch (e) {
      ErrorLog.note('AI PARSE, FALLING BACK TO OFFLINE PARSER', e);
      lastAiError = e;
      return parseOfflineUkrainian(transcript, targetUiLang: uiLang);
    }
  }

  Object? lastAiError;

  static const int maxAudioBytes = 14 * 1024 * 1024;

  static const int maxRecordSeconds = 10 * 60;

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

  static List<GeminiParsedItem> enforceRoutingGuard(
    List<GeminiParsedItem> items,
    String originalTranscript, {
    String? targetUiLang,
    List<GeminiParsedItem>? localItems,
  }) {
    final uiLang = _resolveOutputLanguage(targetUiLang);
    final list = QuickAddList.read(originalTranscript);
    if (list != null) {
      final checked = list.check(items, uiLang);
      if (checked.isNotEmpty) return checked;
    }
    final spoken = ThingNumbers.hide(originalTranscript).text;
    final allowHabits =
        FastUkrainianVoiceParser.hasExplicitHabitKeyword(originalTranscript) ||
        VoiceRules.hasRepeatIntent(originalTranscript);
    final localFallbackItems = localItems ??
        FastUkrainianVoiceParser.parse(
          originalTranscript,
          targetLanguage: uiLang,
        );
    final localFor = matchLocalItems(items, localFallbackItems);

    final normalized = items.asMap().entries.map((entry) {
      final idx = entry.key;
      var item = entry.value;
      final localMatch = localFor[idx];

      if (idx > 0 &&
          item.scheduledTime != null &&
          item.scheduledTime == items[idx - 1].scheduledTime &&
          localMatch != null &&
          localMatch.scheduledTime == null &&
          localFor[idx - 1]?.scheduledTime != null) {
        item = item.copyWith(clearScheduledTime: true, alarmRequired: false);
      }

      if (item.type == 'kpi_lesson') {
        item = item.copyWith(type: 'kpi_task', category: 'Study');
      }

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

      if (item.type == 'kpi_task') {
        final canonicalFromItem = FastUkrainianVoiceParser.extractKpiSubject(
          '${item.subjectName ?? ''} ${item.title}',
        );
        final resolvedSubject =
            canonicalFromItem ??
            item.subjectName ??
            (uiLang == 'en' ? 'General (KPI)' : 'Загальне (КПІ)');
        item = item.copyWith(subjectName: resolvedSubject, category: 'Study');
      }

      final localTime = localMatch == null
          ? null
          : VoiceRules.normalize(localMatch, transcript: spoken)
              .scheduledTime;
      if (localTime != null &&
          !_saysDayPart(originalTranscript) &&
          item.scheduledTime != null &&
          item.scheduledTime!.hour >= 1 &&
          item.scheduledTime!.hour <= 8 &&
          localTime.hour == item.scheduledTime!.hour + 12) {
        item = item.copyWith(scheduledTime: localTime);
      }

      if (localTime != null &&
          !_saysDayPart(originalTranscript) &&
          localTime.hour >= 9 &&
          localTime.hour <= 11 &&
          item.scheduledTime?.hour == localTime.hour + 12) {
        item = item.copyWith(scheduledTime: localTime);
      }

      if (item.scheduledTime != null &&
          localMatch != null &&
          localMatch.scheduledTime == null &&
          _anyDayPart.hasMatch(originalTranscript) &&
          !_saysHour(originalTranscript, item.scheduledTime!)) {
        item = item.copyWith(clearScheduledTime: true, alarmRequired: false);
      }

      final localizedTitle = FastUkrainianVoiceParser.localizeTitleForUi(
        item.title,
        uiLang,
      );
      if (localizedTitle.isNotEmpty && localizedTitle != item.title) {
        item = item.copyWith(title: localizedTitle);
      }

      final number = localMatch?.description;
      if (number != null &&
          (item.description ?? '').trim().isEmpty) {
        item = item.copyWith(
          title: ThingNumbers.without(item.title, number),
          description: number,
        );
      }

      final taken = localMatch?.scheduledTime != null &&
          items.any((o) =>
              !identical(o, entry.value) &&
              o.scheduledTime == localMatch!.scheduledTime);

      if (item.type == 'task' && item.scheduledTime != null) {
        item = item.copyWith(type: 'scheduled_event', alarmRequired: true);
      } else if (item.type == 'task' &&
          item.scheduledTime == null &&
          !taken &&
          localMatch?.scheduledTime != null) {
        item = item.copyWith(
          type: 'scheduled_event',
          scheduledTime: localMatch!.scheduledTime,
          durationMinutes: localMatch.durationMinutes,
          alarmRequired: true,
        );
      } else if (item.type == 'scheduled_event' && item.scheduledTime == null) {
        if (!taken && localMatch?.scheduledTime != null) {
          item = item.copyWith(
            scheduledTime: localMatch!.scheduledTime,
            durationMinutes: localMatch.durationMinutes,
            alarmRequired: true,
          );
        } else {
          item = item.copyWith(type: 'task', alarmRequired: false);
        }
      }

      final ready =
          VoiceRules.normalize(item, transcript: spoken);
      if (ready.type == 'habit' &&
          item.type != 'habit' &&
          items.length > 1 &&
          localMatch != null &&
          localMatch.type != 'habit') {
        return VoiceRules.normalize(item, transcript: item.title);
      }
      return ready;
    }).toList();

    VoiceRules.morningChain(normalized, originalTranscript);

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

  static final _anyDayPart = RegExp(
      r'(ранку|ранок|вранці|зранку|вечора|вечір|ввечері|увечері|вдень|удень|вночі|уночі|щоранку|щовечора|утром|вечером|morning|afternoon|evening|tonight)',
      caseSensitive: false,
      unicode: true);

  static bool _saysHour(String text, DateTime t) => RegExp(r'\d+')
      .allMatches(FastUkrainianVoiceParser.canonical(text))
      .any((m) => (int.tryParse(m[0]!) ?? -1) % 12 == t.hour % 12);

  static bool _saysDayPart(String text) => _dayPart.hasMatch(text);

  static final _nonWordRuns = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

  static Set<String> _stems(String text) => {
        for (final w in text
            .toLowerCase()
            .split(_nonWordRuns))
          if (w.length >= 3) w.length > 4 ? w.substring(0, 4) : w,
      };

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

  static final _dotBeforeSpace = RegExp(r'\.(\s+)');
  static final _trailingDotsSpaces = RegExp(r'[.\s]+$');
  static final _doubleComma = RegExp(r',\s*,');

  static String cleanTranscript(String text) {
    var t = text.trim().replaceAll(_dotBeforeSpace, ', ');
    t = t.replaceAll(_trailingDotsSpaces, '');
    return t.replaceAll(_doubleComma, ',');
  }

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

  static final _notLetterOrDigit = RegExp(r'[^\p{L}\p{N}]', unicode: true);

  static bool isNoise(String text) {
    final t = text.trim().toLowerCase();
    if (t.replaceAll(_notLetterOrDigit, '').length < 3) {
      return true;
    }
    return _hallucinations.any(t.contains);
  }

  static final RegExp _intent = RegExp(
    r'(треба|потрібно|необхідно|(?:^|\s)маю|не забу|нагада|зроби|зробити|додай|'
    r'запиши|купи|купити|піти|сходи|подзвони|написати|напиши|прочита|вивчи|'
    r'здати|закінчи|підготу|сьогодні|завтра|понеділ|вівтор|серед|четвер|'
    r"п.ятниц|субот|неділ|о \d|\d{1,2}[:.]\d{2}|"
    r'надо|нужно|сделать|купить|позвонить|напомни|сегодня|'
    r'need to|have to|remind|buy|call|finish|today|tomorrow|at \d|'
    r'monday|tuesday|wednesday|thursday|friday|saturday|sunday|постав|(?:^|\s)дз\s|homework|контрольн|колоквіум|іспит|екзамен|лаб|мкр|курсов|домашк|реферат|deadline|до кінця|дедлайн|\d(?:-го)? (?:січ|лют|берез|квіт|трав|черв|лип|серп|верес|жовт|листоп|груд)|через |in \d|by )',
    caseSensitive: false,
  );

  static const _askStrong =
      'яка|який|яке|які|скільки|чому|куди|звідки|кому|чи|какая|какой|сколько|почему|what|why|how|who';

  static final RegExp _question = RegExp(
    '^(?:(?:ой|ну|а|слухай)[\\s,]+)*(?:(?:$_askStrong)(?!\\p{L})|'
    r'(?:що|чим|куди|де|кого)\s+(?:\p{L}+\s+)?\p{L}+ти(?:с[ья])?(?!\p{L})(?!.*\d)|'
    r'як\s+(?:\p{L}+\s+)?\p{L}+ти(?:с[ья])?\s*$|'
    r'(?:як|как)\s+(?:тебе|тебя|вас|справи|дела|ся\s+маєш)(?!\p{L})|'
    r'(?:що|что)\s+(?:мені|мне|я|нам|там|по|сьогодні|завтра|сегодня)(?!\p{L})(?!.*\sа\s+\p{L}+ти)|'
    r'(?:о|в|у|на|во)\s+(?:котрій|котру|скільки|сколько)(?!\p{L})|'
    r'(?:як|що|коли|де|как|что|когда|где|when|where)(?!\p{L}).*\?\s*$)',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _tellsPast = RegExp(
    r'^я\s.*\p{L}{2}(?:вся|лася|лась|лся|ла|в|[аеиыу]л)(?!\p{L})|'
    r'^(?:він|вона|вони|ми|ти|он|она|они|мы|ты)\s.*\p{L}{2}(?:вся|лася|лись|ла|ли|[аиіуяо]в|[аеиыу]л)(?!\p{L})',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _opinion = RegExp(
    r'(?<!\p{L})(?:здається|подобається|болить|люблю|мене\s+звати|меня\s+зовут|my\s+name|не\s+знаю|weather|мабуть|i\s+am|i.m|напевно|кажется|наверное|seems|дощ|сніг|погода|спека|мороз|'
    r'(?:гарн|чудов|поган|важк|класн|хорош)\p{L}*\s+(?:\p{L}+\s+)?(?:день|настрій|погода))(?!\p{L})',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _aboutOthers = RegExp(
    r'^(?:(?:мабуть|напевно|може|можливо|здається|думаю|ну|а)\s+)*(?:він|вона|вони)\s(?!.*(?:прос|сказа|каза|треба|щоб|\d)).*$|'
    r'^(?:я\s+)?не\s+(?:можу|вмію|буду|встигаю|люблю|збираюс[ья])(?!\p{L})(?!.*\d)|^(?:мені|нам)\s+(?:байдуже|все\s+одно)(?!\p{L}).*$|'
    r'^(?:він|вона|вони|он|она|они|he|she|they)\s(?!.*(?:\p{L}ти|(?<!опя)ть|\d)(?:\s|$)).*$',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _story = RegExp(
    r'(?<!\p{L})(?:'
    r'\p{L}+(?:[аиіїуюя]ли|[аиіїуюя]лис[ья])|було|була|був|были|было|был|нема|немає|нету|'
    r'(?:по)?бачи(?:в|ла)|спа(?:в|ла)|ліг|лягла|хворі(?:в|ла)|працюва(?:в|ла)|ходи(?:в|ла)|їзди(?:в|ла)|'
    r'минул\p{L}+|позавчора|'
    r'щаслив\p{L}*|дивн(?:ий|а|е|і)|весело|тихо|сумно|нудно|слизько|спекотно|холодно|тепло|'
    r'тобі|тебе|тобою|вам|вас|нікого|ніхто|нічого|'
    r'буду|будем|поговоримо|обговоримо|побачимо|подумаю|подивимос[ья]|розберемос[ья]|созвонимся|увидимся|'
    r'мене\s+\p{L}+(?:ить|ає|ує|іє)|останній\s+день|не\s+(?!забу)\p{L}+[ую]|'
    r'^(?!.*\d).*\p{L}(?:ий|ій)\s+день\s*$|обіцяють|обещают|прогнозують|передають|(?:мінус|плюс)\s+\p{L}+|завжди|постійно|всегда|'
    r'\p{L}+[иі]й\s+(?:день|тиждень|рік|раз)\s+(?:без|не|поспіль|підряд)|\p{L}+[аяуюе]ют|спят|идут|едут|'
    r'(?:мені|нам)\s+потріб(?:ен|на|ні)|не\s+(?!забу)\p{L}+ться|'
    r'i\s+will|i\s+am|i\s+had|you'
    r')(?!\p{L})|'
    r'^(?:(?:сьогодні|завтра|сегодня)\s+)?не\s+(?!забу|забы|пізніше)|(?:вчора|учора|вчера|yesterday)(?!\p{L})|'
    r'(?:^|\s)відпочинок\s+від|(?:^|\s)всі\s+\p{L}+[юя]ть(?!\p{L})|\sбез\s+(?:світла|опалення|води|газу|інтернету)',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _someoneDid = RegExp(
    r'^(?:(?:сьогодні|вчора|зранку|вранці|вже|ой|ну|а|і)\s+)*(?:(?:мій|моя|моє|мої|наш\p{L}*|твій|твоя|його|її|їх|цей|ця)\s+)?'
    r'(?!(?:в|у|на|з|із|до|по|для|від|про|о|об|за|я)\s)(?!(?!діти|гості)\p{L}+ти(?:с[ья])?\s)\p{L}+\s+'
    r'(?:(?:вже|сьогодні|нарешті|знову|не|так|все|щойно|мені|мене|нам|нас)\s+)*'
    r'(?!(?:с?прав|трав|страв|вправ|заяв|канав|булав|вистав|держав|постав|застав|октав)(?!\p{L}))'
    r'\p{L}+(?:[аиїуя]в|[аиіїуя]ла|[аиіїуя]ли|шов|шла|шли)(?:с[ья])?(?!\p{L})',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _howItIs = RegExp(
    r'^(?:(?:в|у|на)\s+)?(?:сьогодні|завтра|сегодня|понеділок|вівторок|середу|четвер|п.ятницю|суботу|неділю|вихідних)\s+'
    r'(?:(?:всі|усі|всім|усім|нас|він|вона|вони|його|її|йому|їй|їм|такий|така|таке|такі|навряд)(?!\p{L}).*|'
    r'(?:.*\s)?(?:буде\s+(?:легше|краще|гірше|важко|легко)|не\s+\p{L}+(?:ить|ять|уть|ють|уде|ає|ує))|'
    r'\p{L}+\s+(?:\p{L}+\s+){0,3}\p{L}+(?:ий|чна|чне|чні|ені|ані|лива|ливі|льні|шні)|'
    r'(?!при|від|ви|почина|прилі|зустр)(?:\p{L}+(?:їть|ають|яють|ує|ює)|світить|свистить|гріє|сяє)(?:\s.*)?|'
    r'.*\p{L}(?:ньо|жно|шно|тно|льно|мно|дно|чно|сно|вно))\s*$|'
    r'^(?:мені|мне|йому|їй|нам)\s+(?:сьогодні\s+|сегодня\s+|вже\s+)*\p{L}+(?:о|ять)\s*$',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _ruFirst =
      RegExp(r'^(?!мабуть)\p{L}{3,}ть(?:ся)?\s', caseSensitive: false, unicode: true);

  static final RegExp _oneWord =
      RegExp(r'^[\p{L}ʼ’\x27]+(?<!(?<!і)ть|ться)[.!?\s]*$', unicode: true);

  static final RegExp _aboutMe = RegExp(
    r'^(?:(?:ну|а|та|ой|і|сьогодні|завтра|вже|уже)\s+)*(?:я|ми)(?!\p{L})(?!.*(?<!\p{L})\p{L}{2,}(?:[ую]|мо|[ую]с[ья]|мос[ья])(?!\p{L}))(?!.*\d)|'
    r'^(?:(?:ну|а|та|ой|і|сьогодні|завтра)\s+)*(?:(?:у|в)\s+(?:нього|неї|них|тебе|вас)|ти|ви|хто|що|что|де|куди|звідки|чому|як|скільки|навіщо)(?!\p{L})(?!.*\d)|'
    r'^(?:у|в)\s+(?:мене|нас)\s+(?:(?:сьогодні|завтра)\s+)?(?:вихідний|відпустка|все|тихо)(?!\p{L})|'
    r'^(?:сьогодні|завтра)\s+(?:теж|точно|якось|ніяк|все|буде|ж|день|я)(?:\s+(?:не|так|ні|як|день|вихідні|вихідний|\p{L}+о|краще|гірше|легше|\p{L}{3,5}))*\s*$|'
    r'\sне\s+(?!забу)\p{L}+(?:ить|ує|ає)(?!\p{L})|\sне\s+(?:треба|потрібно|надо)\s*$|(?<=\s)(?!мабуть|путь)\p{L}+(?:иться|уть|ається|яться|ються)(?!\p{L})|(?<=\s)(?:\p{L}+отить|штормить|будить|вчить|робить|сидить|лежить|стоїть)(?!\p{L})|'
    r'(?<!\p{L})(?:дощи|сніжи)\p{L}+|^\p{L}{2,}(?:[аиіїуюя]в|[аиіїуюя]ла|[аиіїуюя]ли)(?:\s+(?:уже|вже))?\s*$|'
    r'^i\s+(?:hate|love|like|think|know|feel|ate|went|was|did)(?!\p{L})',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _idiom = RegExp(
    r'^(?:(?:ну|та|а|ой)\s+)*(?:важко|складно|страшно|приємно|рад(?:ий|а|і)|можна|не\s+варто|не\s+(?:треба|потрібно)\s+було|навіщо|нащо|чого|(?:довго|скільки)\s+ще|'
    r'(?:лягай|іди|йди|сідай|дай)\s+(?:спати|їсти)|треба\s+ж\s+(?:таке|було)|чути|(?:(?:мені|нам|вам|тобі|тут|вже)\s+)*нема(?:є)?\s+(?:про\s+що|чого|куди|коли|сил|часу|бажання)|опять\s+двадцать|let\s+me)(?!\p{L})(?!\s+(?:мені\s+)?(?:додати|записати|нагадати|створити|поставити)).*$|'
    r'чим\s+(?:я\s+)?можу\s+допомогти|^надобраніч|допоможіть|рятуйте|^(?:сьогодні|завтра)\s+(?:все|усе)\s(?!.*(?:\p{L}ти|\d)(?!\p{L}))|(?:^|\s)(?:(?:скигл|дзижч|скрип|щаст|хрип|шип|рип|сюрч|кип|свист|блищ|тремт|мигт|пищ|гарч|бурч|дзвон|шелест|дзюрч|цокот|торохт)ить|пече\s+сонце|пахне|дме|віє|ллє|сяє|гріє)(?!\p{L})|^(?:сьогодні|завтра)\s+(?:видно|(?:\p{L}+(?:на|ний|ня|ка)\s+)?(?:тиша|красота|краса|хаос|аншлаг|буря|зима|літо|осінь|весна|ніч|небо|сонце|вода|погода|настрій|обіцянка|місяць|благодать|халепа|біда|туга|нудота))(?!\p{L})(?!.*(?:\p{L}ти|\d)(?!\p{L}))|^(?:я|ми)\s+(?:так\s+і\s+)?не\s+\p{L}+(?:в|ла|ли)(?!\p{L})(?!.*\d)|\s(?:тут|там|завжди)\s+\p{L}+о\s*$|^(?:ніхто|ніщо|хтось)\s(?!.*\d)|(?:^|\s)(?:ніде|нікуди|нікому|ніколи)\s+\p{L}+ти\s*$|^скоро\s|^(?:раніше|колись)\s+(?:я|ми|він|вона|вони|тут|там|було)(?!\p{L})|^(?:завтра|сьогодні)\s+(?:він|вона|вони|он|она|они)\s(?!.*\d)|^\p{L}+\s+знову\s+(?:ця|цей|це|ці|та|той)(?!\p{L})|\s(?:важко|складно)\s+\p{L}+ти\s*$|не\s+може\s+бути\s*$|\sще\s+(?:година|хвилина|день|тиждень)\s*$|^(?:після|через|без|від)\s+\p{L}+\s+\p{L}+о\s*$|^\p{L}+ing\s+(?:today|again|outside)|^(?:хай|нехай)\s+\p{L}+\s*$|^ти\s+обіця|^(?:завтра|сьогодні)\s+знову\s+рано|^\p{L}+\s+(?:не\s+)?(?:перестав|перестала|перестали|почав|почала|почали|любить|вміє)(?!\p{L})|^[\p{L}ʼ’\x27]+\s+не\s+да(?:є|ють|в|ла|ли)(?!\p{L})|(?<=[иі]\s)\p{L}+(?:чать|жать|шать)(?!\p{L})|^(?:ти|ви)\s+(?:вмієш|вмієте|хочеш|хочете|любиш|любите|будеш|будете|вже)(?!\p{L})|^(?:дякую|спасибі|спасибо|дяки|вітаю)(?!\p{L})(?!.*(?:запиш|додай|нагадай|постав|\d))|^(?:щод|щор|щов|кож)\p{L}+(?:\s+\p{L}+)?\s+(?:одне|якісь|як\s|будить|дощ|знову)|^(?:вже|уже|зараз)\s+(?:пів|чверть|за\s+чверть|\p{L}{4,}а)(?!\p{L})|\s(?:вже|уже)\s+(?:темно|світло|пізно|спав|спала)\s*$|^(?:сьогодні\s+)?так(?:ий|а|е)\s+\p{L}+\s+(?:що|як)|\sне\s+хочу\s*$|^(?:\p{L}+\s+){0,2}не\s+(?:треба|потрібно|надо)\s*$|^(?:все|усе)\s+як\s+\p{L}+\s*$|^(?:so|too|very|such)\s(?!.*\d).*$|^(?:it|that|he|she)(?:.s|\s+is|\s+was)\s(?!.*\d).*$|^(?:я|ми)\s+(?:вчора|учора|позавчора)(?!\p{L})(?!.*забу)|^давай\s+(?:завтра|потім|пізніше|созвонимся)(?:\s+созвонимся)?[.!\s]*$',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _enOrder = RegExp(
    r'^(?!(?:wait|let|have|got|what|who|where|when|why|how|is|are|was|in|on|at|it|this|that|for|by|and|or|not|all|of|such|like|with|to|from|many|quite|half|i|you|he|she|we|they)\b)[a-z]{3,}\s+(?:the|my|a|an|some|up|out|off)\s+[a-z]',
    caseSensitive: false,
  );

  static final RegExp _weather = RegExp(
    r'(?<!\p{L})(?:дощ|дощить|стемніє|темніє|світає|розвидніється|сніжить|темніє|холодає|сніг|гроза|злива|мороз|спека|туман|вітер|ожеледиця|ожеледь|паморозь|мряка|хурделиця|затори|пробки|хуртовина|завірюха|заметіль|град|дождь|снег)(?!\p{L})|^(?:ой\s+)?(?:щось|что-то)\s',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _phrases = RegExp(
    r'^(?:(?:ну|та|а|ой|і|ось|от|добре|ок|окей|все|давай|тоді)[,\s]+)*(?:'
    r'(?:побачи\p{L}*|зустрінемос[ья]|увидимся|see\s+you)(?:\s+(?:(?:в|у|на)\s+)?\p{L}+)?|'
    r'до\s+(?:завтра|вечора|зустрічі|побачення|понеділка|вівторка|середи|четверга|п.ятниці|суботи|неділі|свидания|встречи)|'
    r'(?:(?:дуже|так|трохи|мені|вже)\s+)*(?:хочу|хочеться|хочется)\s+(?:дуже\s+)?(?:спати|їсти|пити|додому|спать|есть|пить)|'
    r'(?:спати|їсти|пити|додому|спать|есть|пить)\s+(?:дуже\s+)?(?:хочу|хочеться|хочется)|'
    r'не\s+(?:сьогодні|завтра|зараз|тепер|тут|там|те|я|ти|він|вона|так|дуже|зовсім)|'
    r'(?:я|ми)\s+(?:вже\s+)?(?:йду|іду|йдемо|пішов|пішла|пішли)(?:\s+(?:спати|їсти|додому|гуляти))?|'
    r'мені\s+(?:дуже\s+)?(?:лінь|шкода|жаль|байдуже)|(?:мабуть|напевно|звісно|певно)\s+(?:ні|так)|може\s+бути|'
    r'(?:від|про|при)?пусти(?:\s+мене)?|прости|досить|годі|перестань|пробач(?:те)?(?:\s+мені)?|вибач(?:те)?(?:\s+мені)?|обіймаю|цілую|'
    r'(?:зроби|говори|кажи|можна)\s+(?:\p{L}+іше)|як\s+(?:ти|ви)(?:\s+(?:сьогодні|там|взагалі))?|'
    r'(?!кіно|авто|фото|відео|пиво|село|місто|свято|вікно|пальто|кардіо)\p{L}+о\s+(?:сьогодні|зараз|там|тут|вже|надворі)|\p{L}+\s+\p{L}+ий\s+сьогодні|\p{L}+\s+сьогодні\s+\p{L}+(?:ий|не|на|ні)'
    r')[.!?\s]*$',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _orders = RegExp(
    r'треба|потрібно|надо|нужно|хочу|хотіл|хотів|нагада|запиш|додай|купи(?!в|л)|постав|звичк|не забу|(?:^|\s)маю|домовил|каза|сказал|написал|передал|повідомил|призначил|запро|перенес|прос|клич|план',
    caseSensitive: false,
  );

  static final RegExp _asks = RegExp(
    r'треба|потрібно|надо|нужно|хочу|нагада|запиш|додай|купи(?!в|л)|постав|звичк|щод|щор|щов|щоп|щос(?!ь)|щот|щоч|щон|(?:^|\s)по\s\S+х(?:\s|$)|кож|кажд|не забу|(?:^|\s)маю|домовил|казал|написал|передал|повідомил|призначил|запросил|перенес|(?<!за)раз\s+(?:на|в)',
    caseSensitive: false,
  );

  static final RegExp _yesNo = RegExp(
    r'^(?:а\s+)?(?:чи\s+)?(?:ти\s+)?(?:можеш|зможеш|вмієш)\s+(?:ти\s+)?(?:мені\s+)?(?:допомогти|щось\s+\p{L}+)?\s*\?*$',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _feeling = RegExp(
    r'^(?:(?:ну|та|так|ні|мені|дуже|так\s+собі|вже)[\s,]+)+(?:\p{L}+о|не\s+(?:треба|потрібно|хочу))[.!\s]*$|'
    r'^(?:сьогодні|зараз|надворі|сегодня)\s+(?:дуже\s+|так\s+)?\p{L}+о[.!\s]*$|'
    r'^(?:(?:сьогодні|завтра|сегодня|дуже|так|стільки)\s+)*(?:багато|мало|много)\s+\p{L}+[.!\s]*$|'
    r'^дай(?:те)?\s+(?:мені\s+)?(?:подумати|хвилин|секунд|спокій)|'
    r'^(?:мене\s+звати|меня\s+зовут|my\s+name\s+is)(?!\p{L})|'
    r'^(?:погано|добре|нічого|майже)\s+(?:не\s+)?(?:чути|видно|бачу|чую)[.!\s]*$|'
    r'^(?:\p{L}+\s+){1,2}(?:спить|світить|сидить|стоїть|лежить|біжить|кричить|мовчить|говорить|летить|горить|шумить|грає|плаче|їсть|гавкає)[.!\s]*$|'
    r'^(?:(?:ну|та|я|навіть|чесно)[,\s]+)*не\s+зна(?:ю|єш)(?!\p{L})|^ну\s+[іи]\s+\p{L}+(?:\s+сьогодні|\s+сегодня)?[.!\s]*$|'
    r'^(?:(?:ну|та|ні|нічого|ничего|спасибо|дякую|вже)[,\s]+)*не\s+(?:треба|потрібно|надо)(?:[,\s]+дякую)?[.!\s]*$|'
    r'^(?:(?:добре|ок|ну|та)[,\s]+)*я\s+(?:подумаю|не\s+(?:хочу|знаю|буду)(?!\p{L}).*)$|'
    r'^(?:сьогодні|завтра|післязавтра|нарешті|знову|ура|скоро|вже|уже|майже|лише)\s+(?:(?:вже|уже|ще|тільки|лише|ж|майже|знову|нарешті)\s+)*(?:свято|вихідний|вихідні|січень|лютий|березень|квітень|травень|червень|липень|серпень|вересень|жовтень|листопад|грудень|зима|весна|літо|осінь|выходной|понедельник|вторник|среда|пятница|суббота|воскресенье|понеділок|вівторок|середа|четвер|п.ятниця|субота|неділя)(?:\s+чи\s+\p{L}+)?(?:\s+(?:знову|вже|нарешті|сьогодні))?[.!\s]*$',
    caseSensitive: false,
    unicode: true,
  );

  static bool _onlyTalk(String text) {
    final t = text.trim();
    return _question.hasMatch(t) ||
        (_oneWord.hasMatch(t) && !FastUkrainianVoiceParser.saysInfinitive(t)) ||
        _phrases.hasMatch(t) ||
        _idiom.hasMatch(t) ||
        (!_asks.hasMatch(t) &&
            !FastUkrainianVoiceParser.saysInfinitive(t) &&
            (_story.hasMatch(t) ||
                _howItIs.hasMatch(t) ||
                ((_someoneDid.hasMatch(t) || _aboutMe.hasMatch(t)) &&
                    !FastUkrainianVoiceParser.timeAnchor.hasMatch(t)))) ||
        (!_asks.hasMatch(t) && FastUkrainianVoiceParser.tellsToday(t)) ||
        (!_orders.hasMatch(t) && FastUkrainianVoiceParser.onlyStates(t)) ||
        (_weather.hasMatch(t) &&
            !_ruFirst.hasMatch(t) &&
            !_asks.hasMatch(t) &&
            !FastUkrainianVoiceParser.saysInfinitive(t) &&
            !FastUkrainianVoiceParser.timeAnchor.hasMatch(t)) ||
        _aboutOthers.hasMatch(t) ||
        (!_asks.hasMatch(t) && FastUkrainianVoiceParser.tellsState(t)) ||
        (FastUkrainianVoiceParser.tellsPast(t) &&
            !VoiceRules.hasSeveralActions(t)) ||
        _yesNo.hasMatch(t) ||
        (t.endsWith('?') &&
            !FastUkrainianVoiceParser.hasVerb(t) &&
            !FastUkrainianVoiceParser.timeAnchor.hasMatch(t)) ||
        _feeling.hasMatch(t) ||
        ((_tellsPast.hasMatch(t) || _opinion.hasMatch(t)) &&
            !FastUkrainianVoiceParser.hasVerb(t) &&
            !FastUkrainianVoiceParser.timeAnchor.hasMatch(t));
  }

  static bool looksLikeIntent(String text) =>
      !isNoise(text) &&
      !_onlyTalk(text) &&
      (_intent.hasMatch(text) ||
          _intent.hasMatch(FastUkrainianVoiceParser.canonical(text)) ||
          FastUkrainianVoiceParser.hasVerb(text) ||
          _enOrder.hasMatch(text) ||
          FastUkrainianVoiceParser.deadlineIn(
                  text, LogicalDateHelper.currentLogicalDate()) !=
              null ||
          VoiceRules.hasRepeatIntent(text));

  static List<GeminiParsedItem> parseOfflineUkrainian(
    String transcript, {
    String? targetUiLang,
  }) {
    final uiLang = _resolveOutputLanguage(targetUiLang);
    final parsed = FastUkrainianVoiceParser.parse(
      transcript,
      targetLanguage: uiLang,
    );
    if (QuickAddList.read(transcript) != null) return parsed;
    if (_onlyTalk(transcript)) return TeacherMessage.dated(transcript, uiLang);
    if (parsed.isEmpty) {
      if (!looksLikeIntent(transcript)) return TeacherMessage.dated(transcript, uiLang);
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
    final kept = looksLikeIntent(transcript)
        ? parsed
        : parsed
              .where((i) => i.type == 'habit' || i.scheduledTime != null)
              .toList();
    if (kept.isEmpty) return TeacherMessage.dated(transcript, uiLang);
    return enforceRoutingGuard(kept, transcript,
        targetUiLang: uiLang, localItems: parsed);
  }
}
