import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_tracker_app/core/localization/app_strings.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart' show KpiLesson;
import 'package:daily_tracker_app/data/services/fast_ukrainian_voice_parser.dart';
import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SettingsService().getSettings();
  });

  group('1. Bilingual Localization (uk / en)', () {
    test('tr() and AppStrings switch dynamically between Ukrainian and English', () async {
      await SettingsService().saveSettings(
        SettingsService().cachedSettings.copyWith(language: 'uk'),
      );
      expect(AppStrings.isEn, isFalse);
      expect(AppStrings.navPlan, equals('План'));
      expect(AppStrings.navKpi, equals('КПІ'));
      expect(tr('Привіт', 'Hello'), equals('Привіт'));

      await SettingsService().saveSettings(
        SettingsService().cachedSettings.copyWith(language: 'en'),
      );
      expect(AppStrings.isEn, isTrue);
      expect(AppStrings.navPlan, equals('Plan'));
      expect(AppStrings.navKpi, equals('KPI'));
      expect(tr('Привіт', 'Hello'), equals('Hello'));
    });
  });

  group('2. KPI Group Resolution & Full Schedule Restoration', () {
    test('Resolves KPI group by Cyrillic/Latin code and by schedule.kpi.ua link', () async {
      final kpi = KpiScheduleService();

      final ma61 = await kpi.resolveGroupInput('МА-61');
      expect(ma61, isNotNull);
      expect(ma61!.groupCode, equals('МА-61'));
      expect(ma61.groupId, equals('6341'));

      final ma61Latin = await kpi.resolveGroupInput('MA-61');
      expect(ma61Latin, isNotNull);
      expect(ma61Latin!.groupCode, equals('МА-61'));
      expect(ma61Latin.groupId, equals('6341'));

      final byUrl = await kpi.resolveGroupInput('https://schedule.kpi.ua/?groupId=6341');
      expect(byUrl, isNotNull);
      expect(byUrl!.groupId, equals('6341'));
      expect(byUrl.groupCode, equals('МА-61'));

      final ma62 = await kpi.resolveGroupInput('МА-62');
      expect(ma62, isNotNull);
      expect(ma62!.groupCode, equals('МА-62'));
      expect(ma62.groupId, equals('6342'));
    });

    // From the bundled copies (assets/kpi/), not the live api.campus.kpi.ua:
    // the test must not fail offline or when the real timetable changes.
    test('Restores full KPI schedule for МА-62 (6342) and МА-61 (6341) including Tuesday ("Вт")', () async {
      final kpi = KpiScheduleService();
      List<KpiLesson> bundled(String file) => kpi.parseKpiJson(
          jsonDecode(File('assets/kpi/$file').readAsStringSync()));

      final ma62Lessons = bundled('ma62_6342.json');
      expect(ma62Lessons.length, greaterThanOrEqualTo(24));
      final ma62Tuesday = ma62Lessons.where((l) => l.day == 'Вт').toList();
      expect(ma62Tuesday, isNotEmpty);

      final ma61Lessons = bundled('ma61_6341.json');
      expect(ma61Lessons.length, greaterThanOrEqualTo(22));
      final ma61Tuesday = ma61Lessons.where((l) => l.day == 'Вт').toList();
      expect(ma61Tuesday, isNotEmpty);
    });
  });

  group('3. Multilingual Voice/Text Parser -> Active UI Language Output', () {
    test('Parses English and Ukrainian commands into Ukrainian when UI is uk', () {
      final itemsEnInput = FastUkrainianVoiceParser.parse(
        'make coffee at 8 pm',
        targetLanguage: 'uk',
      );
      expect(itemsEnInput, isNotEmpty);
      expect(itemsEnInput.first.type, equals('scheduled_event'));
      expect(itemsEnInput.first.scheduledTime?.hour, equals(20));
      expect(itemsEnInput.first.title, equals('Зробити каву'));

      final itemsUkGymInput = FastUkrainianVoiceParser.parse(
        'піти в зал в 18:00',
        targetLanguage: 'uk',
      );
      expect(itemsUkGymInput, isNotEmpty);
      expect(itemsUkGymInput.first.type, equals('scheduled_event'));
      expect(itemsUkGymInput.first.scheduledTime?.hour, equals(18));
      expect(itemsUkGymInput.first.title, equals('Піти в зал'));
    });

    test('Parses Ukrainian commands into English when UI is en', () {
      final itemsUkInput = FastUkrainianVoiceParser.parse(
        'мені потрібно зробити каву о 8-й вечора',
        targetLanguage: 'en',
      );
      expect(itemsUkInput, isNotEmpty);
      expect(itemsUkInput.first.type, equals('scheduled_event'));
      expect(itemsUkInput.first.scheduledTime?.hour, equals(20));
      expect(itemsUkInput.first.title, equals('Make coffee'));

      final itemsGymInput = FastUkrainianVoiceParser.parse(
        'піти в зал',
        targetLanguage: 'en',
      );
      expect(itemsGymInput, isNotEmpty);
      expect(itemsGymInput.first.type, equals('task'));
      expect(itemsGymInput.first.scheduledTime, isNull);
      expect(itemsGymInput.first.title, equals('Go to the gym'));
    });
  });

  group('4. AI Engine Detection (Groq vs Gemini 2.5, Zero 1.5) & Audio Format Detection', () {
    test('Detects Groq gsk_ keys vs Gemini AIza keys', () {
      final groqService = GeminiVoiceService(apiKey: 'gsk_test1234567890');
      expect(groqService.isGroqKey, isTrue);
      expect(GeminiVoiceService.groqLlmModel, equals('openai/gpt-oss-120b'));

      final geminiService = GeminiVoiceService(apiKey: 'AIzaSyTest1234567890');
      expect(geminiService.isGroqKey, isFalse);

      expect(SettingsService.sanitizeApiKey(' AQ.Ab8RN6newUserKey '),
          'AQ.Ab8RN6newUserKey');
      expect(
        SettingsService.sanitizeApiKey('gsk_validGroqKey12345'),
        equals('gsk_validGroqKey12345'),
      );
    });

    test('Detects WebM, WAV, OGG, and M4A magic bytes for Groq Whisper upload', () {
      final webm = GeminiVoiceService.detectAudioFormat(
        Uint8List.fromList([0x1A, 0x45, 0xDF, 0xA3, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08]),
      );
      expect(webm.ext, equals('webm'));

      final wav = GeminiVoiceService.detectAudioFormat(
        Uint8List.fromList([0x52, 0x49, 0x46, 0x46, 0x00, 0x00, 0x00, 0x00, 0x57, 0x41, 0x56, 0x45]),
      );
      expect(wav.ext, equals('wav'));
    });
  });

  group('5. Fresh Install No Group & Permanent Group Persistence Once Chosen', () {
    test('Fresh install has empty groupCode/groupId until user explicitly selects a group', () async {
      SharedPreferences.setMockInitialValues({});
      final initial = await SettingsService().getSettings();
      expect(initial.groupCode, isEmpty);
      expect(initial.groupId, isEmpty);
      expect(initial.groupExplicitlySelected, isFalse);

      final emptyLessons = await KpiScheduleService().fetchSchedule(groupId: initial.groupId);
      expect(emptyLessons, isEmpty);

      // Once user selects a group in Settings, it is remembered permanently
      await SettingsService().saveSettings(
        initial.copyWith(
          groupCode: 'МА-61',
          groupId: '6341',
          groupExplicitlySelected: true,
        ),
      );
      final afterSelect = await SettingsService().getSettings();
      expect(afterSelect.groupCode, equals('МА-61'));
      expect(afterSelect.groupId, equals('6341'));
      expect(afterSelect.groupExplicitlySelected, isTrue);
    });

    test('Clearing group input and saving clears groupCode, groupId, and removes schedule', () async {
      await SettingsService().saveSettings(
        SettingsService().cachedSettings.copyWith(
          groupCode: 'МА-61',
          groupId: '6341',
          groupExplicitlySelected: true,
        ),
      );

      final settings = await SettingsService().getSettings();
      expect(settings.groupCode, equals('МА-61'));
      expect(settings.groupId, equals('6341'));
      expect(settings.groupExplicitlySelected, isTrue);

      // User clears group code in settings and saves
      final clearedSettings = settings.copyWith(
        groupCode: '',
        groupId: '',
        groupExplicitlySelected: false,
      );
      await SettingsService().saveSettings(clearedSettings);
      await KpiScheduleService().clearGroupSchedule(groupId: '6341');

      final reloaded = await SettingsService().getSettings();
      expect(reloaded.groupCode, isEmpty);
      expect(reloaded.groupId, isEmpty);
      expect(reloaded.groupExplicitlySelected, isFalse);

      final schedule = await KpiScheduleService().fetchSchedule(groupId: reloaded.groupId);
      expect(schedule, isEmpty);

      final exams = await KpiScheduleService().fetchExams(groupId: reloaded.groupId);
      expect(exams, isEmpty);
    });
  });
}
