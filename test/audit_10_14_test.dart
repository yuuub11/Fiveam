import 'dart:async';
import 'dart:convert';

import 'package:daily_tracker_app/core/utils/error_log.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/core/utils/text_fold.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/ai_consent.dart';
import 'package:daily_tracker_app/data/services/backup_service.dart';
import 'package:daily_tracker_app/data/services/corrupt_copy.dart';
import 'package:daily_tracker_app/data/services/deep_work_service.dart';
import 'package:daily_tracker_app/data/services/feedback_service.dart';
import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';
import 'package:daily_tracker_app/data/services/sync_failure.dart';
import 'package:daily_tracker_app/data/services/sync_service.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/ui_prefs_service.dart';
import 'package:daily_tracker_app/presentation/screens/habits_screen.dart';
import 'package:daily_tracker_app/main.dart' show DailyTrackerApp, fontLicense;
import 'package:daily_tracker_app/presentation/widgets/form_draft.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ErrorLog.clearForTest();
    RecordStore.useInMemorySqliteForTest(true);
  });

  tearDown(() {
    RecordStore.useInMemorySqliteForTest(false);
  });

  group('deep work clock', () {
    final end = DateTime(2026, 12, 23, 13);
    DateTime fix(int clockMin, int realMin) =>
        DeepWorkService.endAfterClockChange(
          end: end,
          passedByClock: Duration(minutes: clockMin),
          passed: Duration(minutes: realMin),
        );

    test('a changed clock moves the end with it', () {
      expect(fix(65, 5), end.add(const Duration(hours: 1)));
      expect(fix(-55, 5), end.subtract(const Duration(hours: 1)));
    });
    test('normal time and small corrections change nothing', () {
      expect(fix(5, 5), end);
      expect(
        DeepWorkService.endAfterClockChange(
          end: end,
          passedByClock: const Duration(seconds: 63),
          passed: const Duration(seconds: 60),
        ),
        end,
      );
    });
  });

  group('error log', () {
    test('a caught error has its tag and code, not the message', () {
      ErrorLog.note(
          'SYNC', const PostgrestException(message: 'secret', code: '42501'));
      expect(ErrorLog.entries.single, contains('[SYNC]'));
      expect(ErrorLog.entries.single, contains('(42501)'));
      expect(ErrorLog.entries.single, isNot(contains('secret')));
    });
    test('repeats are counted in one line', () {
      for (var i = 0; i < 3; i++) {
        ErrorLog.note('A', StateError('x'));
      }
      ErrorLog.note('B', StateError('x'));
      expect(ErrorLog.entries.length, 2);
      expect(ErrorLog.entries.last, endsWith('x3'));
    });
    test('no network is one line, and a crash comes first in a letter', () {
      ErrorLog.record(StateError('x'), null);
      for (final tag in ['SYNC', 'KV', 'R2']) {
        ErrorLog.note(tag, TimeoutException('x'));
      }
      expect(ErrorLog.entries.length, 2);
      expect(ErrorLog.forLetter(1).single, contains('StateError'));
    });
    test('lines of a background isolate reach the app', () async {
      await ErrorLog.loadInBackground();
      ErrorLog.note('ALARM', StateError('x'));
      await pumpEventQueue();
      ErrorLog.clearForTest();
      await ErrorLog.load();
      expect(ErrorLog.entries.single, contains('[ALARM]'));
      final p = await SharedPreferences.getInstance();
      expect(p.getKeys().where((k) => k.contains('background')), isEmpty);
      expect(p.getString(ErrorLog.storageKey), contains('[ALARM]'));
    });
    test('a long Windows letter keeps the errors and the version', () {
      FeedbackService.windowsLimitForTest = true;
      addTearDown(() => FeedbackService.windowsLimitForTest = null);
      ErrorLog.note('SYNC', StateError('x'));
      final uri = FeedbackService.mailUri(
          kind: 'bug', text: 'Не працює ' * 60, platform: 'Windows 11');
      expect(uri.toString().length,
          lessThanOrEqualTo(FeedbackService.windowsMaxUrl));
      final body = Uri.decodeComponent(uri.toString().split('body=').last);
      expect(body, startsWith('Не працює'));
      expect(body, contains('[SYNC] StateError'));
      expect(body, endsWith('Windows 11'));
    });
  });

  test('a sync failure tells what to do', () {
    expect(SyncFailure.of(const PostgrestException(message: '', code: '503')),
        SyncFailure.busy);
    expect(
        SyncFailure.of(const PostgrestException(message: '', code: 'PGRST301')),
        SyncFailure.signIn);
    expect(SyncFailure.of(const PostgrestException(message: '', code: '23505')),
        SyncFailure.other);
    expect(SyncFailure.of(Exception('SocketException: no route')),
        SyncFailure.offline);
  });

  group('privacy', () {
    test('a yes to one AI service is not a yes to another', () async {
      await AiConsent.give('gsk_a');
      expect(await AiConsent.isGiven('gsk_b'), isTrue);
      expect(await AiConsent.isGiven('sk-proj-a'), isFalse);
      expect(await AiConsent.isGiven('AIzaX'), isFalse);
      expect(BackupService.isBackedUpKey(AiConsent.prefKeyOf('gsk_a')), isFalse);
      expect(BackupService.isBackedUpKey('ai_data_consent_v1'), isFalse);
    });

    test('unreadable copies go after half a year', () async {
      await RecordStore.writeText('habits_backup', 'x');
      await RecordStore.writeText('other', 'y');
      final t = DateTime(2026, 1, 1);
      await pruneCorruptCopies(now: t);
      await pruneCorruptCopies(now: t.add(const Duration(days: 100)));
      expect(await RecordStore.readText('habits_backup'), 'x');
      await pruneCorruptCopies(now: t.add(const Duration(days: 181)));
      expect(await RecordStore.readText('habits_backup'), isNull);
      expect(await RecordStore.readText('other'), 'y');
    });

    test('the copy of a previous account goes after 90 days', () async {
      final key = SyncService.accountBackupKey('a');
      SharedPreferences.setMockInitialValues(
          {'sync_account_backup_owner_v1': 'a|a@x'});
      await RecordStore.writeText(key, '{}');
      final t = DateTime(2026, 1, 1);
      await SyncService.pruneAccountBackup(now: t);
      await SyncService.pruneAccountBackup(now: t.add(const Duration(days: 89)));
      expect(await RecordStore.readText(key), '{}');
      await SyncService.pruneAccountBackup(now: t.add(const Duration(days: 91)));
      expect(await RecordStore.readText(key), isNull);
    });
  });

  test('a cloud wipe keeps the local copy, an account deletion does not',
      () async {
    final sync = SyncService();
    final key = SyncService.accountBackupKey('a');
    Future<void> start() async {
      SharedPreferences.setMockInitialValues({'sync_last_user_id_v1': 'a'});
      await RecordStore.writeText(key, '{}');
    }

    await start();
    await sync.forgetDeletedAccount();
    expect(await RecordStore.readText(key), '{}');
    await start();
    await sync.forgetDeletedAccount(dropCopy: true);
    expect(await RecordStore.readText(key), isNull);
  });

  testWidgets('a draft is saved after a pause in typing', (tester) async {
    final c = TextEditingController();
    final draft = FormDraft('x', {'t': c});
    c.text = 'typed';
    await tester.pump(const Duration(seconds: 1));
    final p = await SharedPreferences.getInstance();
    expect(jsonDecode(p.getString('form_draft_x')!), {'t': 'typed'});
    draft.close();
    await tester.pump();
    expect(p.getString('form_draft_x'), isNull);
    c.dispose();
  });

  group('text', () {
    test('Ukrainian order and any case', () {
      expect(['Я', 'Ї', 'І', 'ґ', 'Г', 'Д', 'А']..sort(compareUk),
          ['А', 'Г', 'ґ', 'Д', 'І', 'Ї', 'Я']);
    });
    test('search ignores the apostrophe kind, case and split letters', () {
      expect(searchKey(' Компʼютер '), searchKey('комп’ютер'));
      expect(searchKey('и\u0306'), 'й');
      expect(composeLetters('і\u0308жак'), 'їжак');
    });
  });

  group('parser', () {
    setUp(() => LogicalDateHelper.clock = () => DateTime(2026, 12, 23, 12));
    tearDown(() => LogicalDateHelper.clock = DateTime.now);
    GeminiParsedItem one(String s, [String lang = 'uk']) =>
        GeminiVoiceService.parseOfflineUkrainian(s, targetUiLang: lang).single;

    test('Russian weekdays and late hours', () {
      expect(one('суббота в 10 уборка').scheduledTime, DateTime(2026, 12, 26, 10));
      expect(one('пятница в 10 встреча').title, 'Встреча');
      expect(one('встреча в пятнадцать').scheduledTime,
          DateTime(2026, 12, 23, 15));
      expect(one('поезд в двадцать три пятнадцать').scheduledTime,
          DateTime(2026, 12, 23, 23, 15));
      expect(one('купить двадцать яиц').scheduledTime, isNull);
      expect(one('забрать книгу в двадцать первой аудитории').scheduledTime, isNull);
      expect(one('в час пик позвонить').scheduledTime, isNull);
    });
    test('short English days and months', () {
      expect(one('submit report by Fri', 'en').deadline,
          DateTime(2026, 12, 25, 23, 59));
      expect(one('dentist Jan 15 at 10', 'en').scheduledTime,
          DateTime(2027, 1, 15, 10));
      expect(one('buy sun cream', 'en').title, 'Buy sun cream');
    });
    test('"до 31-го" in a short month is the next real 31st', () {
      LogicalDateHelper.clock = () => DateTime(2026, 2, 10, 12);
      expect(one('здати звіт до 31-го').deadline, DateTime(2026, 3, 31, 23, 59));
    });
  });

  test('the font license is on the license page', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final entry = await fontLicense().single;
    expect(entry.packages, ['Geist']);
    expect(entry.paragraphs.map((p) => p.text).join(), contains('SIL OPEN FONT'));
  });

  testWidgets('a week from Sunday starts with the past Sunday', (tester) async {
    LogicalDateHelper.clock = () => DateTime(2026, 12, 22, 12);
    addTearDown(() => LogicalDateHelper.clock = DateTime.now);
    final habits = HabitsStorageService();
    await tester.runAsync(() async {
      await UiPrefsService().setWeekStartsSunday(true);
      await habits.init();
      await habits.addHabit(StoredHabit(
          id: 'h1',
          title: 'Біг',
          category: '',
          colorHex: '#4F6BFF',
          iconCodePoint: 0xe5f9,
          createdAt: DateTime(2026, 12, 1)));
    });
    addTearDown(() => UiPrefsService().setWeekStartsSunday(false));
    await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: HabitsScreen())));
    await tester.pump(const Duration(seconds: 1));
    final week = find.text('Тиждень');
    if (week.evaluate().isNotEmpty) {
      await tester.tap(week.first);
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.tap(find.bySemanticsLabel(RegExp('Біг, Нд')));
    await tester.runAsync(() => Future<void>.delayed(
        const Duration(milliseconds: 100)));
    await tester.pump(const Duration(seconds: 1));
    expect(habits.completedDateKeysView('h1'), {'2026-12-20'});
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('system menus follow the app language', (tester) async {
    await tester.pumpWidget(const DailyTrackerApp());
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.locale, const Locale('uk'));
    final l = await GlobalMaterialLocalizations.delegate.load(app.locale!);
    expect(l.pasteButtonLabel, 'Вставити');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
