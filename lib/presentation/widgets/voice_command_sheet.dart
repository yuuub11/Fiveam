import '../../data/services/ui_prefs_service.dart';
import 'df_ui.dart';
import 'date_picker_sheet.dart';
import 'permission_dialogs.dart';
import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../../core/localization/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/logical_date_helper.dart';
import '../../data/services/gemini_voice_service.dart';
import '../../data/services/voice_rules.dart';
import 'ai_consent_dialog.dart';
import '../../data/services/voice_recordings.dart';
import '../../data/services/voice_audio_format.dart';
import '../../data/services/ai_consent.dart';
import '../../data/services/kpi_schedule_service.dart';
import '../../data/services/settings_service.dart';
import 'study_os_svg_icons.dart';
import 'cupertino_wheel_time_picker.dart';
import 'app_toast.dart';
import 'category_picker.dart';
import '../../core/utils/time_format.dart';
import '../../core/localization/date_names.dart';
import '../../core/utils/error_log.dart';
import 'form_draft.dart';
import '../../core/utils/pending_saves.dart';

class VoiceCommandSheet extends StatefulWidget {
  final Function(List<GeminiParsedItem> parsedItems) onApplyItems;

  /// Opens Settings → AI (the "Add key" button when there is no key).
  final VoidCallback? onOpenAiSettings;

  const VoiceCommandSheet({
    super.key,
    required this.onApplyItems,
    this.onOpenAiSettings,
  });

  @override
  State<VoiceCommandSheet> createState() => _VoiceCommandSheetState();
}

class _VoiceCommandSheetState extends State<VoiceCommandSheet> {
  /// The user's AI key (Settings → AI), read live: a key changed while this
  /// sheet is open counts at once.
  String get _apiKey =>
      (SettingsService().cachedSettings.geminiApiKey ?? '').trim();
  final TextEditingController _inputController =
      TextEditingController(text: '');

  /// Typed or recognized text survives if the system closes the app.
  late final FormDraft _draft;

  bool _isLoading = false;
  int _textRun = 0;
  String _sentText = '';
  Timer? _slowTimer;
  bool _aiIsSlow = false;
  bool _isStarting = false;
  String? _errorMessage;
  List<GeminiParsedItem> _extractedItems = [];

  /// The file of a recording in progress (not web): deleted if the sheet
  /// closes before the recording is sent.
  String? _activeRecordingPath;

  /// The recorder runs (also on the web, where it has no file).
  bool _recorderOn = false;

  /// Longest recording: WAV is not compressed and reaches the upload limit
  /// sooner.
  int _maxSeconds = GeminiVoiceService.maxRecordSeconds;

  /// A phone call or another app takes the microphone: the speech so far is
  /// sent, not lost.
  late final AppLifecycleListener _life = AppLifecycleListener(
    onPause: () {
      if (_isRecording) unawaited(_stopRecordingAndProcess());
    },
  );

  /// Speech the AI could not take (no network, a limit): kept until the
  /// sheet closes, so the user can send it again.
  Uint8List? _failedVoice;

  /// The Save button ran: a second tap must not add the items twice.
  bool _applying = false;
  final List<TextEditingController> _titleControllers = [];
  final List<TextEditingController> _descControllers = [];

  /// Items whose notes field the user opened with "+ Notes".
  final Set<int> _descOpen = {};


  AudioRecorder? _audioRecorder;
  bool _isRecording = false;
  Timer? _recordTimer;
  // Ticks every second while recording: only the "Listening…" text
  // listens to it, not the whole sheet.
  final ValueNotifier<int> _recordSecs = ValueNotifier(0);

  /// Used when no group is chosen (or its schedule cannot be read).
  static const List<String> _fallbackSubjects = [
    'Вища математика. Частина 1',
    'Загальна фізика',
    'Хімія',
    'Технологія конструкційних матеріалів',
    'Основи національного спротиву',
    'Англійська мова',
    'Програмування',
    "Інженерна та комп'ютерна графіка",
  ];

  /// The subjects of the user's own group (loaded in initState).
  List<String> _kpiSubjects = _fallbackSubjects;

  Future<void> _loadSubjects() async {
    try {
      final list = await KpiScheduleService().getDistinctSubjects();
      if (mounted && list.isNotEmpty) setState(() => _kpiSubjects = list);
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    _life; // starts the late listener
    _draft = FormDraft('voice', {'text': _inputController});
    unawaited(VoiceRecordings.cleanOld());
    unawaited(_loadSubjects());
    _audioRecorder = AudioRecorder();
    _loadSavedKey();
    // No microphone request here: hasPermission() asks the user, and a
    // person who only types must not see that dialog. It comes on the
    // first tap of the record button.
  }

  Future<void> _loadSavedKey() async {
    try {
      // Loads the settings (and the key store) if not read yet; the key
      // is then read through _apiKey.
      await SettingsService().getSettings();
      if (mounted) setState(() {});
    } catch (_) {}
  }

  void _syncTitleControllers(List<GeminiParsedItem> items) {
    while (_descControllers.length > items.length) {
      _descControllers.removeLast().dispose();
    }
    for (var i = 0; i < items.length; i++) {
      final d = items[i].description ?? '';
      if (i < _descControllers.length) {
        if (_descControllers[i].text != d) _descControllers[i].text = d;
      } else {
        _descControllers.add(TextEditingController(text: d));
      }
    }
    while (_titleControllers.length > items.length) {
      _titleControllers.removeLast().dispose();
    }
    for (int i = 0; i < items.length; i++) {
      if (i < _titleControllers.length) {
        if (_titleControllers[i].text != items[i].title) {
          _titleControllers[i].text = items[i].title;
          _titleControllers[i].selection = TextSelection.collapsed(
            offset: _titleControllers[i].text.length,
          );
        }
      } else {
        _titleControllers.add(TextEditingController(text: items[i].title));
      }
    }
  }

  /// Shows parsed items for review.
  void _setExtractedItems(List<GeminiParsedItem> items) {
    items = VoiceRules.forReview(items);
    _extractedItems = items;
    _syncTitleControllers(items);
  }

  final ValueNotifier<double> _level = ValueNotifier(0);
  StreamSubscription<Amplitude>? _ampSub;

  @override
  void dispose() {
    _life.dispose();
    _slowTimer?.cancel();
    _draft.close();
    // The answer has nowhere to go: no quota and no upload for nothing.
    GeminiVoiceService.cancelRequests();
    _ampSub?.cancel();
    _level.dispose();
    _recordTimer?.cancel();
    _recordSecs.dispose();
    // A recording cut off by closing the sheet: stop it, then delete its
    // file from the cache (speech must not stay on the device).
    final recorder = _audioRecorder;
    final leftover = _activeRecordingPath;
    final running = _recorderOn;
    unawaited(() async {
      try {
        if (running) await recorder?.stop();
      } catch (_) {}
      await recorder?.dispose();
      if (leftover != null) {
        try {
          await File(leftover).delete();
        } catch (_) {}
      }
    }());
    _inputController.dispose();
    for (final c in _descControllers) {
      c.dispose();
    }
    for (final c in _titleControllers) {
      c.dispose();
    }
    super.dispose();
  }

  static String _durationText(int secs) => '${pad2(secs ~/ 60)}:${pad2(secs % 60)}';

  bool _hasInputText = false;

  void _onInputTextChanged(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      _hasInputText = false;
      setState(() {
        _errorMessage = null;
        _setExtractedItems([]);
      });
      return;
    }
    final becameNonEmpty = !_hasInputText;
    _hasInputText = true;
    // Typed or pasted text is parsed only after "Send" (no half-parsed
    // cards while typing).
    if (becameNonEmpty || _errorMessage != null) {
      setState(() => _errorMessage = null);
    }
  }

  Future<void> _toggleRecording() async {
    if (_isStarting || _isLoading) return;
    if (_isRecording) {
      await _stopRecordingAndProcess();
    } else {
      await _startRecording();
    }
  }

  Future<void> _startRecording() async {
    if (_isStarting || _isRecording || _isLoading) return;
    _isStarting = true;

    final savedKey =
        (SettingsService().cachedSettings.geminiApiKey ?? '').trim();
    final apiKey =
        savedKey.isNotEmpty ? savedKey : _apiKey;
    if (apiKey.isEmpty) {
      _isStarting = false;
      setState(() => _errorMessage = tr(
            'Голос працює з ключем ШІ. Додайте його в налаштуваннях.',
            'Voice needs an AI key. Add it in Settings.',
          ));
      return;
    }

    // The yes to sending voice to the AI comes before the microphone
    // prompt: without it nothing is recorded.
    if (!await ensureAiConsent(context, apiKey)) {
      _isStarting = false;
      if (mounted) {
        setState(() => _errorMessage = tr(
              'Голосовий запис вимкнений без згоди. Пишіть текстом у полі вище.',
              'Voice recording is off without consent. Type in the field above.',
            ));
      }
      return;
    }
    if (!mounted) {
      _isStarting = false;
      return;
    }

    try {
      _audioRecorder ??= AudioRecorder();

      // The record plugin asks for the microphone itself when it is not
      // allowed yet (Android dialog, browser prompt).
      var hasPermission = false;
      try {
        // Play disclosure before the first system prompt.
        if (!await _audioRecorder!.hasPermission(request: false)) {
          if (!mounted) return;
          if (!await confirmMicrophone(context)) {
            _isStarting = false;
            return;
          }
        }
        hasPermission = await _audioRecorder!.hasPermission();
      } catch (e) {
        // No microphone, or a page without HTTPS: not a refusal.
        ErrorLog.note('VOICE MIC', e);
        if (!mounted) return;
        setState(() => _errorMessage = tr('Мікрофон недоступний.',
            'The microphone is not available.'));
        return;
      }

      // The sheet can be closed while the permission dialog is open.
      if (!mounted) return;
      if (!hasPermission) {
        _isStarting = false;
        setState(() => _errorMessage = tr(
            'Доступ до мікрофона не надано. Дозвольте його в налаштуваннях пристрою.',
            'Microphone permission denied. Allow it in the device settings.'));
        return;
      }

      // Browsers differ: take the first codec this platform can record.
      // The upload detects the real format from the file bytes.
      var encoder = AudioEncoder.aacLc;
      for (final e
          in recordEncoders(gemini: AiConsent.isGeminiKey(_apiKey))) {
        if (await _audioRecorder!.isEncoderSupported(e)) {
          encoder = e;
          break;
        }
      }
      String path = '';
      if (!kIsWeb) {
        final tempDir = await getTemporaryDirectory();
        path = '${tempDir.path}/${VoiceRecordings.prefix}'
            '${DateTime.now().millisecondsSinceEpoch}.${encoderExtension(encoder)}';
      }
      _maxSeconds = maxSecondsFor(encoder);
      // The sheet may have closed during the awaits above: no recording
      // for a gone screen.
      if (!mounted) return;
      // Known before the start, so dispose() during the start deletes it.
      if (path.isNotEmpty) _activeRecordingPath = path;
      _recorderOn = true;
      // Mono speech with noise suppression and auto gain: clearer words.
      await _audioRecorder!.start(
        RecordConfig(
          encoder: encoder,
          numChannels: 1,
          sampleRate: 16000,
          bitRate: 64000,
          noiseSuppress: true,
          autoGain: true,
          echoCancel: true,
        ),
        path: path,
      );
      // Closed while the microphone was starting: dispose() may have run
      // before the file existed. Stop and delete it here too.
      if (!mounted) {
        try {
          await _audioRecorder?.stop();
        } catch (_) {}
        if (path.isNotEmpty) {
          try {
            await File(path).delete();
          } catch (_) {}
        }
        return;
      }

      _recordSecs.value = 0;
      setState(() {
        _isRecording = true;
        _errorMessage = null;
        _failedVoice = null;
      });
      // Microphone level for the waveform: -50 dBFS (quiet) .. -8 dBFS (loud).
      _level.value = 0;
      unawaited(_ampSub?.cancel());
      _ampSub = _audioRecorder!
          .onAmplitudeChanged(const Duration(milliseconds: 90))
          .listen((a) {
        final v = ((a.current + 50) / 42).clamp(0.0, 1.0);
        _level.value = v * v * (3 - 2 * v); // smooth: quiet stays low
      }, onError: (Object e) => ErrorLog.note('VOICE LEVEL', e));

      _recordTimer?.cancel();
      _recordTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted && _isRecording) {
          _recordSecs.value++;
          // A limit, so a long recording is never lost: it is sent before it
          // grows past what the AI takes.
          if (_recordSecs.value >= _maxSeconds) {
            unawaited(_stopRecordingAndProcess());
          }
        }
      });
    } catch (e) {
      // Not started: dispose() has nothing to stop.
      _recorderOn = false;
      final broken = _activeRecordingPath;
      _activeRecordingPath = null;
      if (broken != null) {
        try {
          await File(broken).delete();
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _isRecording = false;
        // The technical text goes to the log, not to the user.
        ErrorLog.note('VOICE MIC', e);
        _errorMessage = tr('Не вдалося запустити мікрофон. Спробуйте ще раз.',
            'Could not start the microphone. Try again.');
      });
    } finally {
      _isStarting = false;
    }
  }

  Future<void> _stopRecordingAndProcess() async {
    _recordTimer?.cancel();
    unawaited(_ampSub?.cancel());
    _ampSub = null;
    if (_audioRecorder == null || !_isRecording) return;

    setState(() {
      _isRecording = false;
      _isLoading = true;
      _errorMessage = null;
    });

    Uint8List? audioBytes;
    File? recordedFile;
    var readFailed = false;
    try {
      final path = await _audioRecorder!.stop();
      _recorderOn = false;
      _activeRecordingPath = null; // read and deleted below

      if (kIsWeb) {
        if (path != null && path.isNotEmpty) {
          final res = await http
              .get(Uri.parse(path))
              .timeout(const Duration(seconds: 10));
          audioBytes = res.bodyBytes;
        }
      } else {
        if (path != null && path.isNotEmpty) {
          final file = File(path);
          if (await file.exists()) {
            audioBytes = await file.readAsBytes();
            // Deleted right after the read (finally below).
            recordedFile = file;
          }
        }
      }
    } catch (e) {
      readFailed = true;
      ErrorLog.note('VOICE FILE', e);
    } finally {
      // The recording is not left in the cache.
      try {
        await recordedFile?.delete();
      } catch (_) {}
    }
    if (!mounted) return;
    if (audioBytes == null || audioBytes.isEmpty) {
      setState(() {
        _isLoading = false;
        _errorMessage = readFailed
            ? tr('Не вдалося прочитати запис. Спробуйте ще раз.',
                'Could not read the recording. Try again.')
            : tr('Аудіозапис порожній', 'Audio recording is empty');
      });
      return;
    }
    await _recognize(audioBytes);
  }

  /// Sends speech that failed before once more.
  Future<void> _retryVoice() async {
    final voice = _failedVoice;
    if (voice == null || _isLoading || _isRecording || _isStarting) return;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    await _recognize(voice);
  }

  Future<void> _recognize(Uint8List audioBytes) async {
    try {
      final savedKey =
          (SettingsService().cachedSettings.geminiApiKey ?? '').trim();
      final apiKey =
          savedKey.isNotEmpty ? savedKey : _apiKey;
      final outLang =
          SettingsService().cachedSettings.resolvedVoiceOutputLanguage;
      final geminiService = GeminiVoiceService(apiKey: apiKey);

      final result = await geminiService.transcribeAndParseAudio(
        audioBytes,
        mimeType: 'audio/m4a',
        targetUiLanguage: outLang,
      );

      if (mounted) {
        _tellAiFallback(geminiService);
        setState(() {
          _failedVoice = null;
          _inputController.text = result.transcript;
          _setExtractedItems(result.items);
          _isLoading = false;
          if (result.items.isEmpty) {
            _errorMessage = tr('Не знайшов жодної справи. Скажіть ще раз.',
                'No task found. Please say it again.');
          }
        });
      }
    } catch (e) {
      ErrorLog.note('VOICE', e);
      String msg = tr('Не вдалося розпізнати голос. Спробуйте ще раз.',
          'Could not recognize the voice. Try again.');
      // The shared reasons (key, limit, network, timeout); an unknown error
      // keeps the general message.
      final reason = GeminiVoiceService.aiErrorText(e);
      final unknown = GeminiVoiceService.aiErrorText(Exception());
      if (reason != unknown) {
        msg = tr('Не вдалося розпізнати голос: $reason.',
            'Could not recognize the voice: $reason.');
      }
      if (mounted) {
        setState(() {
          _errorMessage = msg;
          _isLoading = false;
          _failedVoice = audioBytes;
        });
      }
    }
  }

  /// The AI failed and the local parser made the cards: say why, so a bad
  /// key or an empty limit does not look like a bad recognition.
  void _tellAiFallback(GeminiVoiceService service) {
    final e = service.lastAiError;
    if (e == null || !mounted) return;
    AppToast.showInfo(
      context,
      tr('Без ШІ: ${GeminiVoiceService.aiErrorText(e)}. Розібрано на телефоні.',
          'Without AI: ${GeminiVoiceService.aiErrorText(e)}. Parsed on the device.'),
    );
  }

  Future<void> _processText({bool useAiRefinement = true}) async {
    // A second tap while the AI works would send a second request.
    if (_isLoading) return;
    final savedKey =
        (SettingsService().cachedSettings.geminiApiKey ?? '').trim();
    final apiKey =
        savedKey.isNotEmpty ? savedKey : _apiKey;
    final text = _inputController.text.trim();
    final outLang =
        SettingsService().cachedSettings.resolvedVoiceOutputLanguage;

    if (text.isEmpty) {
      setState(() => _errorMessage =
          tr('Введіть або продиктуйте команду', 'Type or speak a command'));
      return;
    }

    // Local parser: the result without AI, and the fallback when AI fails.
    // Run only when it is used: a good AI answer does not need it.
    List<GeminiParsedItem> localItems() =>
        GeminiVoiceService.parseOfflineUkrainian(text, targetUiLang: outLang);
    // Without the yes to the AI the text stays on the device.
    // Set loading synchronously before awaiting consent to prevent double submit.
    var aiAllowed = false;
    if (useAiRefinement && apiKey.isNotEmpty) {
      setState(() => _isLoading = true);
      aiAllowed = await ensureAiConsent(context, apiKey);
      if (!mounted) return;
    }
    if (!aiAllowed) {
      setState(() {
        _isLoading = false;
        _errorMessage = null;
        _setExtractedItems(localItems());
      });
      return;
    }
    // With AI: show only its result (a loading state meanwhile), not the
    // rougher local cards first.
    setState(() => _errorMessage = null);
    final run = ++_textRun;
    _sentText = text;
    _slowTimer?.cancel();
    _slowTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && run == _textRun) setState(() => _aiIsSlow = true);
    });

    try {
      final geminiService = GeminiVoiceService(apiKey: apiKey);
      final geminiItems = await geminiService.parseSpeechToSchedule(
        text,
        targetUiLanguage: outLang,
      );

      if (mounted && run == _textRun) {
        _stopWaiting();
        _tellAiFallback(geminiService);
        setState(() {
          // The service already falls back to the local parser when the AI
          // answer is not usable; an empty valid answer means "nothing to
          // add" and must stay empty.
          _setExtractedItems(geminiItems);
          _isLoading = false;
        });
      }
    } catch (e) {
      if (run != _textRun) return;
      ErrorLog.note('AI REFINEMENT FAILED, USING LOCAL ITEMS', e);
      if (mounted) {
        _stopWaiting();
        AppToast.showInfo(
            context,
            tr('ШІ не відповів, текст розібрано на пристрої.',
                'The AI did not answer; the text was parsed on the device.'));
        setState(() {
          _setExtractedItems(localItems());
          _isLoading = false;
        });
      }
    }
  }

  void _stopWaiting() {
    _slowTimer?.cancel();
    _aiIsSlow = false;
  }

  void _useLocalResult() {
    _textRun++;
    GeminiVoiceService.cancelRequests();
    setState(() {
      _stopWaiting();
      _isLoading = false;
      _setExtractedItems(GeminiVoiceService.parseOfflineUkrainian(
        _sentText,
        targetUiLang:
            SettingsService().cachedSettings.resolvedVoiceOutputLanguage,
      ));
    });
  }

  /// The sheet closes at once; an app that closes now waits for the save.
  static void _finishBeforeExit(Object? saving) {
    if (saving is! Future) return;
    Future<void> job() => saving;
    PendingSaves.add(job);
    unawaited(saving.whenComplete(() => PendingSaves.remove(job)));
  }

  void _updateItem(int index, GeminiParsedItem updated) {
    if (index < 0 || index >= _extractedItems.length) return;
    setState(() {
      _extractedItems[index] = updated;
      if (index < _titleControllers.length &&
          _titleControllers[index].text != updated.title) {
        _titleControllers[index].text = updated.title;
      }
    });
  }

  void _removeItem(int index) {
    if (index < 0 || index >= _extractedItems.length) return;
    setState(() {
      _extractedItems.removeAt(index);
      if (index < _titleControllers.length) {
        _titleControllers.removeAt(index).dispose();
      }
      // The description field goes with its card, and the "open" marks of
      // the cards below move up one place: no text lands on another card.
      if (index < _descControllers.length) {
        _descControllers.removeAt(index).dispose();
      }
      final open = _descOpen.toList();
      _descOpen
        ..clear()
        ..addAll([
          for (final i in open)
            if (i < index) i else if (i > index) i - 1,
        ]);
    });
  }

  Future<void> _pickTimeForItem(int index) async {
    final item = _extractedItems[index];
    final baseDate = DateTime.tryParse(item.logicalDate) ??
        LogicalDateHelper.currentLogicalDate();
    final current = item.scheduledTime ??
        DateTime(baseDate.year, baseDate.month, baseDate.day, 20, 0);

    final initialTime = item.scheduledTime != null
        ? TimeOfDay(hour: current.hour, minute: current.minute)
        : CupertinoWheelTimePicker.snapToNextHour(TimeOfDay.now());

    final picked = await CupertinoWheelTimePicker.show(
      context,
      initialTime: initialTime,
      title: tr('Час виконання', 'Execution Time'),
    );

    if (picked != null && mounted) {
      // Built on the item's logical day (not on an old time that may sit
      // on the next calendar date).
      var newStart = DateTime(
        baseDate.year,
        baseDate.month,
        baseDate.day,
        picked.hour,
        picked.minute,
      );
      // 00:00..day start belongs to the night after this logical day.
      if (LogicalDateHelper.isBeforeDayStart(picked.hour, picked.minute)) {
        final next = LogicalDateHelper.addDays(newStart, 1);
        newStart = DateTime(
            next.year, next.month, next.day, picked.hour, picked.minute);
      }
      final newEnd = newStart.add(Duration(minutes: item.durationMinutes));
      final endStr =
          hhmm(newEnd.hour, newEnd.minute);

      _updateItem(
        index,
        item.copyWith(
          type: item.type == 'task' ? 'scheduled_event' : item.type,
          scheduledTime: newStart,
          endTimeStr: endStr,
          alarmRequired: true,
        ),
      );
    }
  }

  Future<void> _pickCustomDuration(int index) async {
    final item = _extractedItems[index];
    final controller = TextEditingController(text: '${item.durationMinutes}');
    final picked = await showAppDialog<int>(
      barrierColor: AppTheme.scrim,
      animationStyle: AppTheme.dialogAnimation,
      context: context,
      builder: (ctx) => DfDialog(
        title: tr('Власна тривалість (хв)', 'Custom Duration (min)'),
        actions: [
          DfButton(
            label: tr('Скасувати', 'Cancel'),
            kind: DfButtonKind.secondary,
            onTap: () => Navigator.pop(ctx),
          ),
          DfButton(
            label: tr('Зберегти', 'Save'),
            onTap: () {
              final val = int.tryParse(controller.text.trim());
              if (val != null && val > 0 && val <= 1440) {
                Navigator.pop(ctx, val);
              } else {
                // Say why nothing happens.
                AppToast.showError(ctx,
                    tr('Від 1 до 1440 хвилин', 'From 1 to 1440 minutes'));
              }
            },
          ),
        ],
        children: [
          DfField(
            controller: controller,
            hint: tr(
              'Введіть хвилини (напр. 25, 75)',
              'Enter minutes (e.g. 25, 75)',
            ),
            suffixText: tr('хв', 'min'),
            autofocus: true,
            keyboardType: TextInputType.number,
          ),
        ],
      ),
    );
    // After the close animation (the field still shows during it).
    disposeAfterClose([controller]);

    if (picked != null && mounted) {
      // An item without a time has no end either.
      final end = item.scheduledTime?.add(Duration(minutes: picked));
      _updateItem(
          index,
          item.copyWith(
              durationMinutes: picked,
              endTimeStr: end == null ? null : hhmm(end.hour, end.minute)));
    }
  }

  void _changeItemType(int index, String newType) {
    final item = _extractedItems[index];
    // The item's own day ("завтра купити молоко" stays tomorrow).
    final baseDate = DateTime.tryParse(item.logicalDate) ??
        LogicalDateHelper.currentLogicalDate();

    if (newType == 'task') {
      _updateItem(
        index,
        item.copyWith(
          type: 'task',
          clearScheduledTime: true,
          alarmRequired: false,
        ),
      );
    } else if (newType == 'scheduled_event' || newType == 'calendar_event') {
      final time = item.scheduledTime ??
          DateTime(baseDate.year, baseDate.month, baseDate.day, 20, 0);
      final end = time.add(Duration(minutes: item.durationMinutes));
      final endStr =
          hhmm(end.hour, end.minute);
      _updateItem(
        index,
        item.copyWith(
          type: newType,
          scheduledTime: time,
          endTimeStr: endStr,
          alarmRequired: true,
        ),
      );
    } else if (newType == 'kpi_task') {
      _updateItem(
        index,
        item.copyWith(
          type: 'kpi_task',
          subjectName: item.subjectName ?? _kpiSubjects.firstOrNull,
          category: 'Study',
        ),
      );
    } else if (newType == 'habit') {
      _updateItem(
        index,
        // The time stays: for a habit it is the reminder time ("зарядка о
        // 7:00" made a habit reminds at 7:00).
        item.copyWith(
          type: 'habit',
          alarmRequired: false,
          category: '',
        ),
      );
    }
  }

  Widget _keyHint() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.accentSoft,
        borderRadius: BorderRadius.circular(AppTheme.rCtl),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              StudyOsSvgIcons.icon(
                StudyOsSvgIcons.micSvg,
                size: 18,
                color: AppTheme.primaryAccent,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  kIsWeb
                      ? tr('У браузері голос працює лише з ключем ШІ',
                          'In the browser, voice needs an AI key')
                      : tr('Для голосу потрібен ключ ШІ',
                          'Voice needs an AI key'),
                  style: TextStyle(
                    color: AppTheme.text,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            tr(
              'З ключем Groq, Gemini або OpenAI текст теж розбирається точніше. Писати можна й без ключа.',
              'A Groq, Gemini or OpenAI key also makes text parsing more accurate. You can type without a key.',
            ),
            style: TextStyle(color: AppTheme.text2, fontSize: 13, height: 1.35),
          ),
          if (widget.onOpenAiSettings != null) ...[
            const SizedBox(height: 12),
            DfButton(
              label: tr('Додати ключ ШІ', 'Add an AI key'),
              onTap: widget.onOpenAiSettings,
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DfSheetBody(
      title: AppStrings.quickAddTitle,
      showClose: true,
      trailing: _isLoading
          ? Padding(
              padding: const EdgeInsets.only(right: 8),
              child: SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  color: AppTheme.primaryAccent,
                  strokeWidth: 2,
                ),
              ),
            )
          : null,
      children: [
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DfLabeled(
              tr('Мова записів', 'Output language'),
              child: DfSegmented<String>(
                value: SettingsService().cachedSettings.voiceOutputLanguage,
                onChanged: (id) async {
                  final cur = SettingsService().cachedSettings;
                  await SettingsService().saveSettings(
                    cur.copyWith(voiceOutputLanguage: id),
                  );
                  // Only the setting changes; the text is parsed again on
                  // "Send".
                  if (mounted) setState(() {});
                },
                items: [
                  DfSeg('ui', tr('Як інтерфейс', 'As the app')),
                  const DfSeg('uk', 'UA'),
                  const DfSeg('en', 'EN'),
                ],
              ),
            ),
            const SizedBox(height: 14),

            if (_apiKey.isEmpty && !_isRecording && _extractedItems.isEmpty) ...[
              _keyHint(),
              const SizedBox(height: 12),
            ],

            // Text field with Send and the microphone
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: _isRecording ? AppTheme.accentSoft : AppTheme.surface,
                borderRadius: BorderRadius.circular(AppTheme.rCtl),
                border: Border.all(
                  color:
                      _isRecording ? AppTheme.primaryAccent : AppTheme.line,
                  width: _isRecording ? 1.5 : 1.0,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_isRecording)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Column(
                        children: [
                          DfWave(level: _level, bars: 24, height: 32),
                          const SizedBox(height: 4),
                          ValueListenableBuilder<int>(
                            valueListenable: _recordSecs,
                            builder: (_, secs, _) => Text(
                              tr(
                                'Слухаю… ${_durationText(secs)}',
                                'Listening… ${_durationText(secs)}',
                              ),
                              style: TextStyle(
                                color: AppTheme.text2,
                                fontSize: 13,
                                fontFeatures: AppTheme.tabular,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _inputController,
                          onChanged: _onInputTextChanged,
                          onSubmitted: (_) => _processText(
                            useAiRefinement:
                                _apiKey.isNotEmpty,
                          ),
                          maxLines: 3,
                          minLines: 1,
                          style: TextStyle(
                              color: AppTheme.text, fontSize: 16, height: 1.35),
                          decoration: InputDecoration(
                            isDense: true,
                            contentPadding: EdgeInsets.zero,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            hintText: _isRecording
                                ? tr('Говоріть (УКР / ENG / РУС)...',
                                    'Speak (UK / EN / RU)...')
                                : tr('«Зал о 15:00», «2 л води»…',
                                    '"Gym at 15:00", "2 L of water"…'),
                            hintStyle: TextStyle(
                              color: AppTheme.text3,
                              fontSize: 15,
                            ),
                          ),
                        ),
                      ),
                      if (_inputController.text.isNotEmpty && !_isRecording)
                        DfIconButton(
                          svg: StudyOsSvgIcons.closeSvg,
                          small: true,
                          color: AppTheme.text2,
                          tooltip: tr('Очистити', 'Clear'),
                          onTap: () {
                            _inputController.clear();
                            _onInputTextChanged('');
                          },
                        ),
                      const SizedBox(width: 4),
                      // Send / AI Parse Text Button
                      if (!_isRecording)
                        Tooltip(
                          message: AppStrings.sendTextToAi,
                          child: DfPressable(
                            minTouch: 48,
                            onTap: _isLoading
                                ? null
                                : () => _processText(
                                      useAiRefinement: _apiKey.isNotEmpty,
                                    ),
                            child: Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(10),
                                color: AppTheme.surface2,
                              ),
                              alignment: Alignment.center,
                              child: StudyOsSvgIcons.icon(
                                StudyOsSvgIcons.sendSvg,
                                color: AppTheme.text2,
                                size: 18,
                              ),
                            ),
                          ),
                        ),
                      const SizedBox(width: 8),
                      // Mic Button
                      Tooltip(
                        message: _isRecording
                            ? tr('Зупинити запис', 'Stop recording')
                            : tr('Продиктувати голосом', 'Dictate by voice'),
                        child: DfPressable(
                          minTouch: 48,
                          onTap: _toggleRecording,
                          child: AnimatedContainer(
                            duration: AppMotion.of(context, const Duration(milliseconds: 200)),
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(10),
                              // Recording: the stop button is red, so it is
                              // clearly not the mic button.
                              // No key: grey, voice is off.
                              color: _isRecording
                                  ? AppTheme.danger
                                  : _apiKey.isEmpty
                                      ? AppTheme.surface2
                                      : AppTheme.accentFill,
                            ),
                            alignment: Alignment.center,
                            child: _isRecording
                                ? StudyOsSvgIcons.icon(StudyOsSvgIcons.stopSvg,
                                    color: Colors.white, size: 20)
                                : StudyOsSvgIcons.icon(
                                    StudyOsSvgIcons.micSvg,
                                    color: _apiKey.isEmpty
                                        ? AppTheme.text3
                                        : AppTheme.accentFg,
                                    size: 18,
                                  ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            if (_errorMessage != null) ...[
              const SizedBox(height: 8),
              Text(
                _errorMessage!,
                style: TextStyle(color: AppTheme.danger, fontSize: 12),
              ),
            ],
            if (_isLoading && _aiIsSlow) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      tr('ШІ ще думає…', 'The AI is still thinking…'),
                      style: TextStyle(color: AppTheme.text2, fontSize: 13),
                    ),
                  ),
                  DfButton(
                    kind: DfButtonKind.secondary,
                    small: true,
                    label: tr('Показати без ШІ', 'Show without AI'),
                    onTap: _useLocalResult,
                  ),
                ],
              ),
            ],
            if (_failedVoice != null && !_isLoading && !_isRecording) ...[
              const SizedBox(height: 8),
              DfButton(
                kind: DfButtonKind.secondary,
                svg: StudyOsSvgIcons.syncArrowsSvg,
                label: tr('Надіслати запис ще раз', 'Send the recording again'),
                onTap: _retryVoice,
              ),
            ],

            // Editable Parsed Items Section
            AnimatedSize(
              duration: AppMotion.of(context, const Duration(milliseconds: 220)),
              curve: Curves.easeOutCubic,
              child: _extractedItems.isEmpty
                  ? const SizedBox.shrink()
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 14),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Flexible(
                              child: Text(
                                '${AppStrings.reviewAndEdit} (${_extractedItems.length})',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: AppTheme.text3,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (_apiKey.isNotEmpty)
                              Flexible(
                                child: InkWell(
                                borderRadius: BorderRadius.circular(8),
                                onTap: _isLoading
                                    ? null
                                    : () => _processText(useAiRefinement: true),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 2),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      StudyOsSvgIcons.icon(
                                          StudyOsSvgIcons.syncArrowsSvg,
                                          color: AppTheme.primaryAccent,
                                          size: 13),
                                      const SizedBox(width: 4),
                                      Flexible(
                                        child: Text(
                                          _isLoading
                                              ? AppStrings.refiningWithAi
                                              : AppStrings.refineWithAi,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: AppTheme.primaryAccent,
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),

                        ...List.generate(_extractedItems.length, (index) {
                          return _buildEditableItemCard(
                              index, _extractedItems[index]);
                        }),

                        const SizedBox(height: 12),
                        // Primary Confirmation Row
                        Row(
                          children: [
                            Expanded(
                              child: DfButton(
                                svg: StudyOsSvgIcons.checkSvg,
                                label: _extractedItems.length == 1
                                      ? (_extractedItems.first.type ==
                                                  'scheduled_event'
                                              ? AppStrings.addToDailyPlan
                                              : _extractedItems.first.type ==
                                                      'task'
                                                  ? AppStrings.addToTasks
                                                  : AppStrings.save)
                                      : '${AppStrings.saveAll} (${_extractedItems.length})',
                                onTap: () {
                                  if (_applying) return;
                                  _applying = true;
                                  final finalItems = <GeminiParsedItem>[];
                                  for (int i = 0;
                                      i < _extractedItems.length;
                                      i++) {
                                    final rawTitle =
                                        i < _titleControllers.length
                                            ? _titleControllers[i].text.trim()
                                            : _extractedItems[i].title.trim();
                                    final cleanTitle = rawTitle.isEmpty
                                        ? tr('Нова справа', 'New item')
                                        : rawTitle;
                                    final notes =
                                        i < _descControllers.length
                                            ? _descControllers[i].text.trim()
                                            : (_extractedItems[i].description ??
                                                    '')
                                                .trim();
                                    finalItems.add(_extractedItems[i].copyWith(
                                      title: cleanTitle,
                                      description: notes,
                                    ));
                                  }
                                  _finishBeforeExit(widget.onApplyItems(finalItems));
                                  Navigator.pop(context);
                                },
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ],
    );
  }

  /// One recognised item, in the app's card style: type, title,
  /// description, then compact chips for date, time, length, category,
  /// deadline and subject.
  Widget _buildEditableItemCard(int index, GeminiParsedItem item) {
    if (index >= _titleControllers.length || index >= _descControllers.length) {
      _syncTitleControllers(_extractedItems);
    }
    final controller = _titleControllers[index];
    final plan = item.type == 'scheduled_event';
    final task = item.type == 'task';
    final kpi = item.type == 'kpi_task' || item.type == 'kpi_lesson';
    final habit = item.type == 'habit';
    final type = kpi ? 'kpi_task' : (plan ? 'scheduled_event' : item.type);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: DfSegmented<String>.small(
                  value: type,
                  onChanged: (t) => _changeItemType(index, t),
                  items: [
                    DfSeg('scheduled_event', tr('План', 'Plan')),
                    DfSeg('task', tr('Задача', 'Task')),
                    DfSeg('kpi_task', AppStrings.navKpi),
                    DfSeg('habit', tr('Звичка', 'Habit')),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              DfIconButton(
                svg: StudyOsSvgIcons.trashSvg,
                small: true,
                tooltip: tr('Прибрати', 'Remove'),
                onTap: () => _removeItem(index),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: controller,
            onChanged: (val) {
              // The list may have changed (an item removed) meanwhile.
              if (index >= _extractedItems.length) return;
              _extractedItems[index] =
                  _extractedItems[index].copyWith(title: val);
            },
            maxLines: null,
            textCapitalization: TextCapitalization.sentences,
            style: TextStyle(
              color: AppTheme.text,
              fontSize: 16,
              fontWeight: FontWeight.w600,
              height: 1.3,
            ),
            decoration: InputDecoration(
              isDense: true,
              filled: false,
              contentPadding: const EdgeInsets.symmetric(horizontal: 2),
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              hintText: tr('Назва', 'Title'),
              hintStyle: TextStyle(color: AppTheme.text3, fontSize: 16),
            ),
          ),
          const SizedBox(height: 4),
          if (_voiceField('description', item))
            // Notes from speech show as a field; otherwise a small button
            // opens an empty one.
            (item.description ?? '').trim().isNotEmpty ||
                    _descOpen.contains(index)
                ? _buildDescriptionField(index, item)
                : Align(
                    alignment: Alignment.centerLeft,
                    child: DfLink(
                      tr('+ Опис', '+ Notes'),
                      onTap: () => setState(() => _descOpen.add(index)),
                    ),
                  ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              if (plan || task) _dateChip(index, item),
              // A habit: what is saved with it (start, days, reminder).
              if (habit) ...[
                _dateChip(index, item),
                _metaChip(StudyOsSvgIcons.swapVertSvg, habitPlanText(item),
                    () => _pickHabitTimes(index)),
                _metaChip(
                  StudyOsSvgIcons.bellSvg,
                  item.scheduledTime == null
                      ? tr('Нагадування', 'Reminder')
                      : hhmmOf(item.scheduledTime!),
                  () => _pickTimeForItem(index),
                  on: item.scheduledTime != null,
                ),
              ],
              if (plan && item.scheduledTime != null) ...[
                _metaChip(
                  StudyOsSvgIcons.clockHourSvg,
                  '${hhmmOf(item.scheduledTime!)}–${normalizeHhmm(item.endTimeStr, empty: hhmmOf(item.scheduledTime!.add(Duration(minutes: item.durationMinutes))))}',
                  () => _pickTimeForItem(index),
                ),
                if (_voiceField('duration', item))
                  _metaChip(
                    StudyOsSvgIcons.stopwatchSvg,
                    AppStrings.formatDuration(
                        item.durationMinutes ~/ 60, item.durationMinutes % 60),
                    () => _pickDuration(index),
                  ),
              ],
              if (plan && item.scheduledTime == null)
                _metaChip(StudyOsSvgIcons.clockHourSvg, tr('Час', 'Time'),
                    () => _pickTimeForItem(index)),
              if (kpi)
                _metaChip(
                  StudyOsSvgIcons.graduationCapSvg,
                  (item.subjectName ?? '').isEmpty
                      ? tr('Предмет', 'Subject')
                      : item.subjectName!,
                  () => _pickSubject(index),
                ),
              ..._optionChips(index, item),
            ],
          ),
        ],
      ),
    );
  }

  /// A field of a voice result shows when it is on for voice input and,
  /// for a plan item, also on in the day-plan form (Personalization → Add
  /// forms), so voice gives the same form as adding by hand.
  static bool _voiceField(String field, GeminiParsedItem item) {
    final ui = UiPrefsService();
    if (!ui.fieldOn('voice', field)) return false;
    if (item.type == 'scheduled_event') {
      final plan = switch (field) {
        'duration' => 'end',
        'description' => 'description',
        'category' => 'category',
        _ => null,
      };
      if (plan != null && !ui.fieldOn('plan', plan)) return false;
    }
    return true;
  }

  /// "Щодня", "Пн, Ср", "3 р/тиж": as the habit will be saved.
  static String habitPlanText(GeminiParsedItem item) {
    final days = {...?item.repeatDays}.toList()..sort();
    final all = days.isEmpty || days.length == 7;
    final times = item.timesPerWeek;
    if (times != null && times < (all ? 7 : days.length)) {
      return tr('$times р/тиж', '$times/week');
    }
    if (all) return tr('Щодня', 'Daily');
    return [
      for (final d in days)
        tr(DateNames.ukWeekdays[d - 1], DateNames.enWeekdays[d - 1]),
    ].join(', ');
  }

  /// How many times a week: 1 to 7.
  Future<void> _pickHabitTimes(int index) async {
    final item = _extractedItems[index];
    final picked = await showDfSheet<int>(
      context,
      builder: (ctx) => DfSheetBody(
        title: tr('Скільки разів на тиждень', 'Times a week'),
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var n = 1; n <= 7; n++)
                DfChip(
                  label: n == 7 ? tr('Щодня', 'Daily') : '$n',
                  selected: false,
                  onTap: () => Navigator.pop(ctx, n),
                ),
            ],
          ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    _updateItem(
        index,
        item.copyWith(
            repeatDays: const [1, 2, 3, 4, 5, 6, 7], timesPerWeek: picked));
  }

  Widget _metaChip(String svg, String label, VoidCallback onTap,
          {bool on = false}) =>
      DfChip(
        label: label,
        selected: on,
        leading: StudyOsSvgIcons.icon(svg,
            size: 13, color: on ? AppTheme.accentFg : AppTheme.text2),
        onTap: onTap,
      );

  /// "Сьогодні", "Завтра", "Післязавтра" or "Пт, 21 лист."; opens a date
  /// picker for any day ahead.
  Widget _dateChip(int index, GeminiParsedItem item) {
    final today = LogicalDateHelper.currentLogicalDate();
    final day = DateTime.tryParse(item.logicalDate) ?? today;
    // Calendar days (a DST day has 23 or 25 hours).
    final diff = LogicalDateHelper.daysBetween(today, day);
    const ukWd = DateNames.ukWeekdays;
    const enWd = DateNames.enWeekdays;
    final label = switch (diff) {
      0 => tr('Сьогодні', 'Today'),
      1 => tr('Завтра', 'Tomorrow'),
      2 => tr('Післязавтра', 'In 2 days'),
      _ => '${tr(ukWd[day.weekday - 1], enWd[day.weekday - 1])}, '
          '${formatShortDate(day)}',
    };
    return _metaChip(StudyOsSvgIcons.calendarSvg, label, () async {
      // The picker throws when the start date is out of its range.
      final yearOn = LogicalDateHelper.addDays(today, 365);
      final picked = await pickDateSheet(
        context,
        initialDate: day.isBefore(today) ? today : day,
        firstDate: today,
        lastDate: day.isAfter(yearOn) ? day : yearOn,
      );
      if (picked != null && mounted) _setItemDay(index, picked);
    }, on: diff != 0);
  }

  void _setItemDay(int index, DateTime d) {
    final item = _extractedItems[index];
    final t = item.scheduledTime;
    _updateItem(
      index,
      item.copyWith(
        logicalDate: LogicalDateHelper.formatKey(d),
        // A time before the day start (e.g. 01:00 with a 05:00 start)
        // belongs to the next calendar day of that logical day, as in
        // _pickTimeForItem.
        scheduledTime: t == null
            ? null
            : DateTime(
                d.year,
                d.month,
                d.day +
                    (LogicalDateHelper.isBeforeDayStart(t.hour, t.minute)
                        ? 1
                        : 0),
                t.hour,
                t.minute),
      ),
    );
  }

  Future<void> _pickDuration(int index) async {
    final item = _extractedItems[index];
    final mins = await showDfSheet<int>(
      context,
      builder: (ctx) => DfSheetBody(
        title: tr('Тривалість', 'Duration'),
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final m in const [15, 30, 45, 60, 90, 120, 180])
                DfChip(
                  label: AppStrings.formatDuration(m ~/ 60, m % 60),
                  selected: item.durationMinutes == m,
                  onTap: () => Navigator.pop(ctx, m),
                ),
              DfChip(
                label: tr('Інша…', 'Other…'),
                onTap: () => Navigator.pop(ctx, -1),
              ),
            ],
          ),
        ],
      ),
    );
    if (mins == null || !mounted) return;
    if (mins == -1) {
      await _pickCustomDuration(index);
      return;
    }
    final start = item.scheduledTime;
    final end = start?.add(Duration(minutes: mins));
    _updateItem(
        index,
        item.copyWith(
            durationMinutes: mins,
            endTimeStr: end == null ? null : hhmmOf(end)));
  }

  Future<void> _pickSubject(int index) async {
    final item = _extractedItems[index];
    final subj = await showDfSheet<String>(
      context,
      builder: (ctx) => DfSheetBody(
        title: tr('Предмет', 'Subject'),
        children: [
          DfGroup(
            color: AppTheme.field,
            children: [
              for (final s in _kpiSubjects)
                DfRow(
                  onTap: () => Navigator.pop(ctx, s),
                  leading: DfRadio(selected: item.subjectName == s),
                  body: DfRowText(title: s, titleLines: 1),
                ),
            ],
          ),
        ],
      ),
    );
    if (subj != null && mounted) {
      _updateItem(index, item.copyWith(subjectName: subj));
    }
  }

  /// Multi-line description: grows with the text (up to 6 lines).
  Widget _buildDescriptionField(int index, GeminiParsedItem item) {
    if (index >= _descControllers.length) {
      _syncTitleControllers(_extractedItems);
    }
    final c = _descControllers[index];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.line.withValues(alpha: 0.7)),
      ),
      child: TextField(
        controller: c,
        minLines: 1,
        maxLines: 6,
        keyboardType: TextInputType.multiline,
        textCapitalization: TextCapitalization.sentences,
        onChanged: (v) {
          if (index < _extractedItems.length) {
            _extractedItems[index] =
                _extractedItems[index].copyWith(description: v);
          }
        },
        style: TextStyle(color: AppTheme.text, fontSize: 14, height: 1.4),
        decoration: InputDecoration(
          isDense: true,
          contentPadding: EdgeInsets.zero,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          hintText: tr('Опис', 'Description'),
          hintStyle: TextStyle(color: AppTheme.text3, fontSize: 14),
        ),
      ),
    );
  }

  /// Category and deadline chips (reminders follow Settings).
  List<Widget> _optionChips(int index, GeminiParsedItem item) {
    final plan = item.type == 'scheduled_event';
    final task = item.type == 'task';
    final kpi = item.type == 'kpi_task' || item.type == 'kpi_lesson';
    void update(GeminiParsedItem n) =>
        setState(() => _extractedItems[index] = n);
    return [
      if ((plan || task) && _voiceField('category', item))
        _metaChip(
          StudyOsSvgIcons.layersSvg,
          item.category.isEmpty
              ? tr('Категорія', 'Category')
              : ItemCategories.label(item.category),
          () async {
            final v = await pickItemCategory(context, item.category);
            if (v != null && mounted) {
              update(item.copyWith(category: v));
            }
          },
          on: item.category.isNotEmpty,
        ),
      if ((task || kpi) && _voiceField('deadline', item))
        _metaChip(
          StudyOsSvgIcons.calendarSvg,
          item.deadline == null
              ? tr('Дедлайн', 'Deadline')
              : '${tr('До', 'Due')} ${formatShortDate(item.deadline!)}',
          () async {
            final now = LogicalDateHelper.currentLogicalDate();
            final first = LogicalDateHelper.addDays(now, -1);
            final last = LogicalDateHelper.addDays(now, 730);
            // The picker throws when the start date is out of its range
            // (a past deadline from speech).
            var initial = item.deadline ?? LogicalDateHelper.addDays(now, 1);
            if (initial.isBefore(first)) initial = now;
            if (initial.isAfter(last)) initial = last;
            final d = await pickDateSheet(
              context,
              initialDate: initial,
              firstDate: first,
              lastDate: last,
            );
            if (d != null && mounted) {
              update(item.copyWith(
                  deadline: DateTime(d.year, d.month, d.day, 23, 59)));
            }
          },
          on: item.deadline != null,
        ),
    ];
  }
}
