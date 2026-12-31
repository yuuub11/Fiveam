import 'dart:async';
import 'dart:convert';

import 'package:daily_tracker_app/core/theme/app_theme.dart';
import 'package:daily_tracker_app/core/utils/error_log.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/ai_consent.dart';
import 'package:daily_tracker_app/data/services/alarm_service.dart';
import 'package:daily_tracker_app/data/services/fast_ukrainian_voice_parser.dart';
import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/presentation/screens/settings/zoom_window.dart';
import 'package:daily_tracker_app/presentation/screens/settings_screen.dart';
import 'package:daily_tracker_app/presentation/widgets/df_ui.dart';
import 'package:daily_tracker_app/presentation/widgets/link_sheet.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() {
    LogicalDateHelper.clock = DateTime.now;
    RecordStore.failWritesForTest = false;
    GeminiVoiceService.resetForTest();
  });

  test('an unreadable background error log does not hide the main one',
      () async {
    SharedPreferences.setMockInitialValues({
      ErrorLog.storageKey: jsonEncode(['2026-12-30 10:00 StateError at a']),
      ErrorLog.backgroundKey: '{broken',
    });
    await ErrorLog.load();
    expect(ErrorLog.entries, ['2026-12-30 10:00 StateError at a']);
    final p = await SharedPreferences.getInstance();
    expect(p.containsKey(ErrorLog.backgroundKey), isFalse);
  });

  test('parallel planning keeps the 450 nearest alarms', () async {
    final p = await SharedPreferences.getInstance();
    final evicted = <int>{};
    for (var id = 1000; id > 0; id--) {
      final place = reserveAlarmPlace(p, id, id * 1000);
      expect(place.kept, isTrue);
      if (place.evicted case final int far) evicted.add(far);
    }
    final left = [
      for (final k in p.getKeys()) int.parse(k.substring('alarm_at_'.length)),
    ]..sort();
    expect(left, [for (var id = 1; id <= maxPlannedAlarms; id++) id]);
    expect(evicted, hasLength(1000 - maxPlannedAlarms));
    expect(reserveAlarmPlace(p, 2000, 2000 * 1000).kept, isFalse);
  });

  group('a day of the month that the month does not have', () {
    void check(String text, DateTime now, String day) =>
        test('$text on ${now.month}/${now.day}', () {
          LogicalDateHelper.clock = () => now;
          final items = FastUkrainianVoiceParser.parse(text, targetLang: 'uk');
          expect(items.single.logicalDate, day);
        });
    check('зустріч 31-го числа', DateTime(2026, 4, 10, 12), '2026-05-31');
    check('зустріч 31-го числа', DateTime(2026, 2, 10, 12), '2026-03-31');
    check('зустріч 30-го числа', DateTime(2027, 1, 31, 12), '2027-03-30');
    check('зустріч 15 числа', DateTime(2026, 12, 20, 12), '2027-01-15');
  });

  group('an answer of the wrong shape goes to the parser on the device', () {
    for (final body in [
      '{"choices":"none"}',
      '{"choices":["x"]}',
      '{"choices":[{"message":{"content":{"a":1}}}]}',
      '[]',
    ]) {
      test(body, () async {
        SharedPreferences.setMockInitialValues({...AiConsent.allForTest});
        LogicalDateHelper.clock = () => DateTime(2026, 12, 21, 10);
        GeminiVoiceService.resetForTest();
        GeminiVoiceService.httpForTest =
            MockClient((_) async => http.Response(body, 200));
        final ai = GeminiVoiceService(apiKey: 'gsk_c');
        final items = await ai.parseSpeechToSchedule('купити хліб завтра',
            targetUiLanguage: 'uk');
        expect(items.single.title, 'Купити хліб');
        expect('${ai.lastAiError}', isNot(contains('is not a subtype')));
      });
    }

    test('Gemini parts of the wrong type give an empty text', () {
      expect(
          GeminiVoiceService.geminiResponseText({
            'candidates': ['x'],
          }),
          '');
      expect(
          GeminiVoiceService.geminiResponseText({
            'candidates': [
              {'content': 'x'},
            ],
          }),
          '');
      expect(
          GeminiVoiceService.geminiResponseText({'promptFeedback': 'x'}), '');
    });
  });

  for (final body in ['{"message":["error"]}', '{"errors":[1]}', '[]']) {
    test('KPI answer $body is a failure, not a free week', () async {
      LogicalDateHelper.clock = () => DateTime(2026, 12, 7, 12);
      final kpi = KpiScheduleService();
      KpiScheduleService.httpForTest =
          MockClient((_) async => http.Response(body, 200));
      addTearDown(() => KpiScheduleService.httpForTest = null);
      final id = 'shape${body.hashCode}';
      await kpi.fetchSchedule(groupId: id, forceRefresh: true);
      expect(kpi.scheduleMissing(id), isTrue);
    });
  }

  group('habits', () {
    final habits = HabitsStorageService();
    StoredHabit habit(String id, String title, {bool archived = false}) =>
        StoredHabit(
          id: id,
          title: title,
          category: 'Health',
          colorHex: '#00E676',
          iconCodePoint: 1,
          isArchived: archived,
        );

    test('a habit from the archive has its marks at once', () async {
      LogicalDateHelper.clock = () => DateTime(2026, 11, 17, 12);
      await habits.clearAllHabitsData();
      await habits.saveAllHabits([habit('back', 'Біг')]);
      await habits.toggleHabitCompletion('back');
      await habits.archiveHabit('back', true);
      LogicalDateHelper.clock = () => DateTime(2026, 11, 18, 12);
      final back = await habits
          .upsertHabitWithDeduplication(habit('new', 'Біг'));
      expect(back.id, 'back');
      expect(back.isArchived, isFalse);
      expect(back.isCompletedToday, isFalse);
    });

    test('an unsaved delete keeps the names of the habit', () async {
      await habits.clearAllHabitsData();
      await habits.saveAllHabits([habit('keep', 'Читання')]);
      final p = await SharedPreferences.getInstance();
      await p.setString('habit_id_aliases_v1', '{"old":"keep"}');
      RecordStore.failWritesForTest = true;
      await expectLater(
          habits.deleteHabitPermanently('keep'), throwsA(anything));
      expect(p.getString('habit_id_aliases_v1'), contains('old'));
    });
  });

  Future<BuildContext> open(WidgetTester tester,
      {bool still = false, Widget? home}) async {
    late BuildContext context;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.darkTheme,
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(disableAnimations: still),
        child: child!,
      ),
      home: Scaffold(
        body: Builder(builder: (c) {
          context = c;
          return home ?? const SizedBox();
        }),
      ),
    ));
    return context;
  }

  testWidgets('a class cannot be deleted while its link is being saved',
      (tester) async {
    final context = await open(tester);
    final saved = Completer<void>();
    var deletes = 0;
    unawaited(showLinkSheet(
      context,
      title: 'Хімія',
      link: 'https://zoom.us/j/1',
      onSave: (_, _) => saved.future,
      onDelete: () async {
        deletes++;
        return true;
      },
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Зберегти'));
    await tester.pump();
    await tester.tap(find.byType(DfIconButton).first, warnIfMissed: false);
    await tester.pump();
    expect(deletes, 0);
    saved.complete();
    await tester.pumpAndSettle();
    expect(find.text('Хімія'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('with animations off sheets and messages appear at once',
      (tester) async {
    final context = await open(tester, still: true);
    unawaited(showDfSheet<void>(context,
        builder: (_) => const SizedBox(height: 80, child: Text('лист'))));
    await tester.pump();
    await tester.pump();
    final at = tester.getTopLeft(find.text('лист'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.getTopLeft(find.text('лист')), at);

    DfToast.show(context, 'готово');
    await tester.pump();
    final fade = tester.widget<FadeTransition>(find
        .ancestor(
            of: find.text('готово'), matching: find.byType(FadeTransition))
        .first);
    expect(fade.opacity.value, 1);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('готово'), findsNothing);
  });

  testWidgets('a setting changed elsewhere keeps the group being typed',
      (tester) async {
    tester.view.physicalSize = const Size(420, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final settings = SettingsService();
    await open(tester,
        home: const SettingsScreen(initialWindow: 'kpi_group'));
    await tester.runAsync(() => settings.getSettings());
    await tester.pump(const Duration(seconds: 1));
    final field = find.byType(EditableText).first;
    await tester.enterText(field, 'МА-6');
    await tester.runAsync(() => settings.saveSettings(
        settings.cachedSettings.copyWith(weeklyGoal: 'нова ціль')));
    await tester.pump();
    expect(tester.widget<EditableText>(field).controller.text, 'МА-6');
  });

  testWidgets('a second tap on Save does not save the link twice',
      (tester) async {
    var changes = 0;
    tester.view.physicalSize = const Size(420, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await open(tester,
        home: ZoomWindow(
          links: const {},
          groupSubjects: const [],
          onLinksChanged: (_) => changes++,
        ));
    await tester.tap(find.textContaining('Додати').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).first, 'Хімія');
    await tester.enterText(
        find.byType(EditableText).last, 'https://zoom.us/j/1');
    await tester.pump();
    final save = find.text('Зберегти').last;
    await tester.tap(save);
    await tester.tap(save, warnIfMissed: false);
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 60));
    }
    expect(changes, 1);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a small button takes 48 px of touch and looks the same',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    var taps = 0;
    await open(tester,
        home: Center(
            child:
                DfButton(label: 'Ок', small: true, onTap: () => taps++)));
    final button = tester.getRect(find.byType(DfButton));
    expect(button.height, greaterThanOrEqualTo(48));
    final box = find.descendant(
        of: find.byType(AnimatedContainer), matching: find.byType(DecoratedBox));
    expect(tester.getSize(box.first).height, 36);
    await tester.tapAt(button.topCenter + const Offset(0, 2));
    expect(taps, 1);
    debugDefaultTargetPlatformOverride = null;
  });
}
