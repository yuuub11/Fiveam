import 'dart:convert';
import 'dart:io';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/ai_consent.dart';
import 'package:daily_tracker_app/data/services/calendar_outbox.dart';
import 'package:daily_tracker_app/data/services/deep_work_service.dart';
import 'package:daily_tracker_app/data/services/external_calendar_service.dart';
import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';
import 'package:daily_tracker_app/data/services/google_calendar_rest.dart';
import 'package:daily_tracker_app/data/services/google_calendar_service.dart';
import 'package:daily_tracker_app/data/services/habit_score.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';
import 'package:daily_tracker_app/data/services/local_copies.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/sync_account_switch.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/data/services/voice_rules.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

StoredHabit habit(
  String id,
  String title, {
  String type = 'Daily',
  int frequency = 7,
  bool repeat = true,
  DateTime? made,
}) => StoredHabit(
  id: id,
  title: title,
  category: '',
  colorHex: '#4F6BFF',
  iconCodePoint: 0,
  repeatType: type,
  frequency: frequency,
  repeatEnabled: repeat,
  createdAt: made ?? DateTime(2026, 11, 1, 12),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    LogicalDateHelper.clock = () => DateTime(2026, 11, 27, 12);
    GoogleCalendarRest.backoffScale = 0;
    await HabitsStorageService().clearAllHabitsData();
    await TasksStorageService().clearAll();
  });
  tearDown(() {
    LogicalDateHelper.clock = DateTime.now;
    GeminiVoiceService.httpForTest = null;
  });

  group('habits', () {
    test('a met weekly goal is not a mark of today', () async {
      final s = HabitsStorageService();
      await s.addHabit(habit('w', 'Біг', type: 'Weekly', frequency: 3));
      for (final d in [23, 24, 25]) {
        await s.toggleHabitCompletion('w', timestamp: DateTime(2026, 11, d, 12));
      }
      expect(s.isGoalMet('w'), isTrue);
      expect(s.isCompletedToday('w'), isFalse);
      await s.toggleHabitCompletion('w');
      expect(s.isCompletedToday('w'), isTrue);
      await s.toggleHabitCompletion('w');
      expect(s.isCompletedToday('w'), isFalse);
    });

    test('time in the archive is not missed and keeps the streak', () async {
      final s = HabitsStorageService();
      await s.addHabit(habit('d', 'Йога'));
      for (var d = 1; d <= 10; d++) {
        await s.toggleHabitCompletion('d', timestamp: DateTime(2026, 11, d, 12));
      }
      LogicalDateHelper.clock = () => DateTime(2026, 11, 11, 12);
      await s.archiveHabit('d', true);
      LogicalDateHelper.clock = () => DateTime(2026, 11, 27, 12);
      await s.archiveHabit('d', false);
      final h = s.allHabits.single;
      expect(h.pauses, ['2026-11-11/2026-11-27']);
      expect(StoredHabit.fromMap(h.toMap()).pauses, h.pauses);
      expect(s.calculateCurrentStreak('d'), 10);
      final score = HabitScore.of(
        repeatType: h.planType,
        frequency: h.frequency,
        activeDays: h.plannedDays,
        doneKeys: s.getCompletedDateKeys('d'),
        from: DateTime(2026, 11),
        to: DateTime(2026, 11, 30),
        today: DateTime(2026, 11, 27),
        created: DateTime(2026, 11, 1),
        pauses: h.pauseRanges,
      );
      expect((score.done, score.possible), (10, 10));
    });

    test('a habit without a schedule has no misses', () async {
      final s = HabitsStorageService();
      await s.addHabit(
          habit('n', 'Читання', type: 'Weekly', frequency: 5, repeat: false));
      await s.toggleHabitCompletion('n', timestamp: DateTime(2026, 11, 3, 12));
      await s.toggleHabitCompletion('n', timestamp: DateTime(2026, 11, 20, 12));
      final h = s.allHabits.single;
      expect(s.calculateCurrentStreak('n'), 2);
      final score = HabitScore.of(
        repeatType: h.planType,
        frequency: h.frequency,
        activeDays: h.plannedDays,
        doneKeys: s.getCompletedDateKeys('n'),
        from: DateTime(2026, 11),
        to: DateTime(2026, 11, 30),
        today: DateTime(2026, 11, 27),
        created: DateTime(2026, 11, 1),
      );
      expect((score.done, score.possible), (2, 2));
    });

    test('adding says created, existing or restored with new settings',
        () async {
      final s = HabitsStorageService();
      expect((await s.addHabit(habit('a', 'Читання'))).result, HabitAdd.created);
      expect((await s.addHabit(habit('b', 'читання'))).result,
          HabitAdd.existing);
      await s.archiveHabit('a', true);
      final other = await s.addHabit(habit('c', 'Читання 20'));
      expect(other.result, HabitAdd.created);
      final back = await s
          .addHabit(habit('e', 'Читання', type: 'Weekly', frequency: 3));
      expect(back.result, HabitAdd.restored);
      expect(back.habit.id, 'a');
      expect(back.habit.isArchived, isFalse);
      expect(back.habit.frequency, 3);
    });

    test('an edit does not bring back a habit archived elsewhere', () async {
      final s = HabitsStorageService();
      await s.addHabit(habit('a', 'Перша'));
      await s.addHabit(habit('b', 'Друга'));
      final onScreen = s.activeHabits.map((h) => h.id).toList();
      await s.archiveHabit('a', true);
      await s.reorderHabits(onScreen.reversed.toList());
      expect(s.allHabits.firstWhere((h) => h.id == 'a').isArchived, isTrue);
      await s.updateHabit(habit('gone', 'Немає'));
      expect(s.allHabits, hasLength(2));
    });

    test('repeatType in any case', () {
      expect(StoredHabit.fromMap({'repeatType': 'weekly'}).repeatType, 'Weekly');
      expect(StoredHabit.fromMap({'repeatType': 'MONTHLY'}).repeatType,
          'Monthly');
    });
  });

  group('tasks', () {
    TaskItem task(String id, DateTime? deadline) => TaskItem(
      id: id,
      title: 'Звіт',
      logicalDate: '2026-11-27',
      deadline: deadline,
      updatedAt: DateTime(2026, 11, 27),
    );

    test('the same title with another deadline is another task', () async {
      final s = TasksStorageService();
      await s.addTask(task('1', DateTime(2026, 11, 29, 23, 59)));
      await s.addTask(task('2', DateTime(2026, 12, 4, 23, 59)));
      expect(s.allTasks, hasLength(2));
      await s.addTask(task('3', DateTime(2026, 12, 4, 23, 59)));
      expect(s.allTasks.map((t) => t.id).toSet(), {'1', '3'});
    });

    test('a plan item does not delete tasks of the same title', () async {
      final s = TasksStorageService();
      await s.addTask(task('1', DateTime(2026, 12, 4, 23, 59)));
      await s.addTask(task('2', null));
      await s.addScheduleSlot(ScheduleSlotItem(
        id: 's',
        title: 'Звіт',
        logicalDate: '2026-11-27',
        startTime: '14:00',
        endTime: '15:00',
        category: '',
        iconCodePoint: 0,
        colorHex: '#4F6BFF',
      ));
      expect(s.allTasks.map((t) => t.id).toSet(), {'1', '2'});
    });
  });

  group('calendar', () {
    test('an update clears the other kind of time', () {
      final day = DateTime(2026, 12, 23);
      final all = ExternalCalendarService.googleBody(
          'A', day, day, true, null, null,
          update: true);
      expect(all['start'], {'date': '2026-12-23', 'dateTime': null});
      final timed = ExternalCalendarService.googleBody(
          'A', day, day, false, null, null,
          update: true);
      expect((timed['start'] as Map).containsKey('date'), isTrue);
      final made = ExternalCalendarService.googleBody(
          'A', day, day, true, null, null);
      expect((made['start'] as Map).containsKey('dateTime'), isFalse);
    });

    test('an event over New Year reloads both months', () {
      expect(
        ExternalCalendarService.monthsOf(
            [(DateTime(2026, 12, 30), DateTime(2027, 1, 2))]),
        {DateTime(2026, 12), DateTime(2027, 1)},
      );
    });

    test('changes that wait do not go to another account', () async {
      CalendarOutbox.shared.addWrite('s1');
      CalendarOutbox.shared
          .addDelete('abcde12345', slotId: 's2', day: '2026-11-27');
      await GoogleCalendarService().disconnectGoogleCalendar();
      expect(CalendarOutbox.shared.writes, isEmpty);
      expect(CalendarOutbox.shared.deletes, isEmpty);
    });

    test('an account change clears the calendar connection', () async {
      final p = await SharedPreferences.getInstance();
      final st = await SettingsService().getSettings();
      await SettingsService().saveSettings(st.copyWith(
        googleCalendarConnected: true,
        googleCalendarSync: true,
        calendarSyncTarget: 'google',
        googleCalendarEmail: 'a@gmail.com',
      ));
      await p.setStringList(ExternalCalendarService.hiddenKey, ['x']);
      expect(
          await AccountSwitch.backupAndClearLocal(
              p, 'sync_account_switch_backup_v1_a', (_) {}),
          isTrue);
      final now = SettingsService().cachedSettings;
      expect(now.googleCalendarEmail ?? '', isEmpty);
      expect(now.googleCalendarConnected, isFalse);
      expect(now.calendarSyncTarget, isNot('google'));
      expect(p.getStringList(ExternalCalendarService.hiddenKey), isNull);
    });
  });

  group('KPI', () {
    KpiExam exam(String id, DateTime date, [String? time]) =>
        KpiExam(id: id, subject: id, date: date, time: time, type: 'Екзамен');

    test('exams of one day go by time', () {
      final list = [
        exam('own', DateTime(2026, 12, 14), '14:00'),
        exam('api', DateTime(2026, 12, 14, 8, 30)),
        exam('day before', DateTime(2026, 12, 13), '18:00'),
      ]..sort(KpiScheduleService.compareExams);
      expect(list.map((e) => e.id), ['day before', 'api', 'own']);
    });
  });

  group('Deep Work', () {
    test('XP of two calls at once is not lost', () async {
      final s = DeepWorkService();
      await Future.wait([
        s.addXp(100, sessionId: 'a'),
        s.addXp(250, sessionId: 'b'),
      ]);
      final p = await SharedPreferences.getInstance();
      expect(DeepWorkService.readLedger(p).total, 350);
    });

    test('a session that was not saved stays for the next start', () async {
      SharedPreferences.setMockInitialValues({
        'deep_work_active_end_epoch_ms': 1,
        'deep_work_active_duration_mins': 25,
      });
      final s = DeepWorkService();
      await s.stopLockOverlay(keepSession: true);
      expect((await s.getActiveSessionState()).durationMinutes, 25);
      await s.stopLockOverlay();
      expect((await s.getActiveSessionState()).durationMinutes, isNull);
    });
  });

  test('a reset deletes the database copies', () async {
    final dir = await Directory.systemTemp.createTemp('fiveam_copies_');
    addTearDown(() {
      LocalCopies.dirForTest = null;
      dir.deleteSync(recursive: true);
    });
    LocalCopies.dirForTest = dir;
    for (final n in ['fiveam-auto-1.json', 'fiveam.db.broken-1', 'fiveam.db.pre-v2.bak', 'mine.txt']) {
      File('${dir.path}/$n').writeAsStringSync('x');
    }
    expect(await LocalCopies.deleteAll(), isTrue);
    expect(dir.listSync().map((f) => f.uri.pathSegments.last), ['mine.txt']);
  });

  group('AI', () {
    Future<int> calls(http.Response Function(String url) answer,
        {required String key, bool audio = false}) async {
      SharedPreferences.setMockInitialValues({...AiConsent.allForTest});
      var n = 0;
      GeminiVoiceService.httpForTest = MockClient((r) async {
        n++;
        return answer('${r.url}');
      });
      final s = GeminiVoiceService(apiKey: key);
      try {
        audio
            ? await s.transcribeAudio(utf8.encode('x' * 100))
            : await s.parseSpeechToSchedule('завтра о 10 зарядка');
      } catch (_) {}
      return n;
    }

    test('no network: the recording is sent once', () async {
      expect(
          await calls((_) => throw http.ClientException('offline'),
              key: 'gsk_a', audio: true),
          1);
    });

    test('a bad Gemini key stops after one request', () async {
      expect(await calls((_) => http.Response('{}', 401), key: 'AIzaBad'), 1);
    });

    test('400 about the format steps down, another 400 does not', () async {
      final other =
          await calls((_) => http.Response('bad param', 400), key: 'gsk_b');
      final format = await calls(
          (_) => http.Response('response_format not supported', 400),
          key: 'gsk_c');
      expect(format, other * 3);
    });

    test('how long a limit lasts', () {
      Duration? wait(String t, [String? h]) =>
          GeminiVoiceService.retryWait(t, retryAfter: h);
      expect(wait('x', '30'), const Duration(seconds: 30));
      expect(wait('"retryDelay": "12s"'), const Duration(seconds: 12));
      expect(wait('Please try again in 1m2.5s.'),
          const Duration(seconds: 62, milliseconds: 500));
      expect(wait('try again in 250ms'), const Duration(milliseconds: 250));
      expect(wait('no hint'), isNull);
    });

    test('OpenRouter keys are not taken for OpenAI', () {
      expect(AiConsent.kindOf('sk-or-v1-abc'), isNull);
      expect(AiConsent.kindOf('sk-proj-abc'), AiKind.openAi);
    });

    test('an impossible date from the AI is dropped', () {
      final i = GeminiParsedItem.fromJson({
        'type': 'task',
        'title': 'A',
        'deadline': '2026-02-30T23:59:00',
      });
      expect(i.deadline, isNull);
    });
  });

  group('parser', () {
    List<GeminiParsedItem> parse(String t) => VoiceRules.forReview(
        GeminiVoiceService.parseOfflineUkrainian(t, targetUiLang: 'uk'));

    setUp(() => LogicalDateHelper.clock = () => DateTime(2026, 11, 9, 12));

    for (final (text, at) in [
      ('в семь встреча', DateTime(2026, 11, 9, 19)),
      ('в час дня обед', DateTime(2026, 11, 9, 13)),
      ('в час ночи лечь спать', DateTime(2026, 11, 10, 1)),
    ]) {
      test(text, () => expect(parse(text).single.scheduledTime, at));
    }

    test('через месяц оплатить налог', () {
      expect(parse('через месяц оплатить налог').single.deadline,
          DateTime(2026, 12, 9, 23, 59));
    });

    test('a month after the 31st is the last day', () {
      LogicalDateHelper.clock = () => DateTime(2027, 1, 31, 12);
      expect(parse('через місяць оплатити податок').single.deadline,
          DateTime(2027, 2, 28, 23, 59));
    });

    for (final (text, title) in [
      ('gym no alarm at 6 pm', 'Gym'),
      ('о 15:00 без будильника нарада', 'Нарада'),
    ]) {
      test(text, () {
        final i = parse(text).single;
        expect(i.alarmRequired, isFalse);
        expect(i.title, title);
      });
    }

    test('English days and "in a month"', () {
      expect(parse('gym mon and wed at 6 pm').single.repeatDays, [1, 3]);
      expect(parse('habit gym on monday and wednesday').single.repeatDays,
          [1, 3]);
      expect(parse('buy milk and sun cream').single.repeatDays, isNull);
      final rent = parse('pay rent in a month').single;
      expect(rent.title, 'Pay rent');
      expect(rent.deadline, DateTime(2026, 12, 9, 23, 59));
    });

    test('Russian subjects', () {
      expect(parse('сдать лабу по химии завтра').single.subjectName, 'Хімія');
      expect(parse('лаба по программированию завтра').single.subjectName,
          'Програмування');
    });

    test('a timed item still gets its reminder', () {
      expect(parse('о 15:00 нарада').single.alarmRequired, isTrue);
    });
  });
}
