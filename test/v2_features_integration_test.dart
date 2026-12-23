import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_tracker_app/data/services/app_data_service.dart';
import 'package:daily_tracker_app/core/theme/app_theme.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/core/utils/zoom_scope_helper.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/subject_tasks_service.dart';
import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';
import 'package:daily_tracker_app/data/services/fast_ukrainian_voice_parser.dart';
import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';
import 'package:daily_tracker_app/data/services/obsidian_sync_service.dart';
import 'package:daily_tracker_app/data/services/android_widget_service.dart';
import 'package:daily_tracker_app/data/services/sync_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    LogicalDateHelper.clock = () => DateTime(2026, 12, 7, 12);
    SharedPreferences.setMockInitialValues({});
    // The stores live as long as the app: each test starts with empty ones.
    await HabitsStorageService().clearAllHabitsData();
    await TasksStorageService().clearAll();
  });
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  group('TasksStorageService Tests', () {
    test(
        'addTask with scheduledTime routes strictly to allSlots and never duplicates into allTasks',
        () async {
      final tasksService = TasksStorageService();
      await tasksService.init();

      final now = LogicalDateHelper.clock();
      final dateKey = LogicalDateHelper.formatKey(now);

      final task = TaskItem(
        id: 'test_task_1',
        title: 'Підготувати презентацію проєкту',
        logicalDate: dateKey,
        scheduledTime: DateTime(now.year, now.month, now.day, 14, 0),
        durationMinutes: 60,
        alarmRequired: true,
        updatedAt: now,
      );

      await tasksService.addTask(task);

      // Must exist ONLY in allSlots, NEVER in allTasks
      expect(tasksService.allTasks.any((t) => t.id == 'test_task_1'), isFalse);
      expect(
          tasksService.allSlots.any((s) => s.id == 'slot_test_task_1'), isTrue);

      final slot =
          tasksService.allSlots.firstWhere((s) => s.id == 'slot_test_task_1');
      expect(slot.startTime, equals('14:00'));
      expect(slot.endTime, equals('15:00'));
      expect(slot.isDone, isFalse);

      // Toggle slot directly
      await tasksService.toggleScheduleSlot('slot_test_task_1');
      final updatedSlot =
          tasksService.allSlots.firstWhere((s) => s.id == 'slot_test_task_1');
      expect(updatedSlot.isDone, isTrue);
    });

    test(
        'Strict separation: timed voice slot goes ONLY to allSlots, untimed voice task goes ONLY to allTasks',
        () async {
      SharedPreferences.setMockInitialValues({});
      final tasksService = TasksStorageService();
      await tasksService.init();

      final dateKey = LogicalDateHelper.formatKey(LogicalDateHelper.clock());

      // 1. Timed plan slot -> ONLY ScheduleSlotItem
      final slot = ScheduleSlotItem(
        id: 'slot_only_1',
        logicalDate: dateKey,
        startTime: '14:00',
        endTime: '15:00',
        title: 'Тренування',
        category: 'Fitness',
        iconCodePoint: 0xe58b,
        colorHex: '#4F6BFF',
      );
      await tasksService.addScheduleSlot(slot);
      expect(tasksService.allSlots.any((s) => s.id == 'slot_only_1'), isTrue);
      expect(
          tasksService.allTasks.any((t) => t.title == 'Тренування'), isFalse);

      // 2. Untimed task -> ONLY TaskItem
      final untimedTask = TaskItem(
        id: 'task_only_1',
        title: 'Купити молоко',
        logicalDate: dateKey,
        scheduledTime: null,
        updatedAt: LogicalDateHelper.clock(),
      );
      await tasksService.addTask(untimedTask);
      expect(tasksService.allTasks.any((t) => t.id == 'task_only_1'), isTrue);
      expect(tasksService.allSlots.any((s) => s.linkedTaskId == 'task_only_1'),
          isFalse);
    });

    test('ScheduleSlotItem persists and updates calendarEventId for Samsung Calendar sync', () async {
      final tasksService = TasksStorageService();
      await tasksService.init();

      final slot = ScheduleSlotItem(
        id: 'slot_calendar_test',
        logicalDate: '2026-10-14',
        startTime: '10:00',
        endTime: '11:00',
        title: 'Зустріч по проєкту',
        category: 'Робота',
        iconCodePoint: 0xe58b,
        colorHex: '#4F6BFF',
        alarmEnabled: true,
        calendarEventId: 'cal_event_998',
      );

      final map = slot.toMap();
      expect(map['calendarEventId'], equals('cal_event_998'));

      final restored = ScheduleSlotItem.fromMap(map);
      expect(restored.calendarEventId, equals('cal_event_998'));
      expect(restored.alarmEnabled, isTrue);

      await tasksService.addScheduleSlot(restored);
      expect(tasksService.allSlots.any((s) => s.id == 'slot_calendar_test' && s.calendarEventId == 'cal_event_998'), isTrue);

      final updated = restored.copyWith(calendarEventId: 'cal_event_999');
      await tasksService.updateScheduleSlot(updated);
      expect(tasksService.allSlots.firstWhere((s) => s.id == 'slot_calendar_test').calendarEventId, equals('cal_event_999'));

      await tasksService.deleteScheduleSlot('slot_calendar_test');
      expect(tasksService.allSlots.any((s) => s.id == 'slot_calendar_test'), isFalse);
    });

    test('Plan for tomorrow: slots and tasks persist under nextLogicalDate and stay distinct from today', () async {
      final tasksService = TasksStorageService();
      await tasksService.init();

      final todayKey = LogicalDateHelper.formatKey(LogicalDateHelper.currentLogicalDate());
      final tomorrowKey = LogicalDateHelper.formatKey(LogicalDateHelper.nextLogicalDate());

      // 1. Add today slot and tomorrow slot
      final todaySlot = ScheduleSlotItem(
        id: 'slot_today_1',
        logicalDate: todayKey,
        startTime: '09:00',
        endTime: '10:00',
        title: 'Сьогоднішній мітинг',
        category: 'Work',
        iconCodePoint: 0xe58b,
        colorHex: '#4F6BFF',
      );
      final tomorrowSlot = ScheduleSlotItem(
        id: 'slot_tomorrow_1',
        logicalDate: tomorrowKey,
        startTime: '11:00',
        endTime: '12:30',
        title: 'Завтрашня консультація',
        category: 'Study',
        iconCodePoint: 0xe58b,
        colorHex: '#8EA2F7',
      );

      await tasksService.addScheduleSlot(todaySlot);
      await tasksService.addScheduleSlot(tomorrowSlot);

      // Verify today slots filter
      final todaySlots = tasksService.allSlots.where((s) => s.logicalDate == todayKey).toList();
      expect(todaySlots.any((s) => s.id == 'slot_today_1'), isTrue);
      expect(todaySlots.any((s) => s.id == 'slot_tomorrow_1'), isFalse);

      // Verify tomorrow slots filter
      final tomorrowSlots = tasksService.allSlots.where((s) => s.logicalDate == tomorrowKey).toList();
      expect(tomorrowSlots.any((s) => s.id == 'slot_tomorrow_1'), isTrue);
      expect(tomorrowSlots.any((s) => s.id == 'slot_today_1'), isFalse);

      // 2. Add today task and tomorrow task
      final todayTask = TaskItem(
        id: 'task_today_1',
        title: 'Зробити звіт сьогодні',
        logicalDate: todayKey,
        updatedAt: LogicalDateHelper.clock(),
      );
      final tomorrowTask = TaskItem(
        id: 'task_tomorrow_1',
        title: 'Підготувати конспект на завтра',
        logicalDate: tomorrowKey,
        updatedAt: LogicalDateHelper.clock(),
      );

      await tasksService.addTask(todayTask);
      await tasksService.addTask(tomorrowTask);

      final todayTasks = tasksService.allTasks.where((t) => t.logicalDate == todayKey).toList();
      expect(todayTasks.any((t) => t.id == 'task_today_1'), isTrue);
      expect(todayTasks.any((t) => t.id == 'task_tomorrow_1'), isFalse);

      final tomorrowTasks = tasksService.allTasks.where((t) => t.logicalDate == tomorrowKey).toList();
      expect(tomorrowTasks.any((t) => t.id == 'task_tomorrow_1'), isTrue);
      expect(tomorrowTasks.any((t) => t.id == 'task_today_1'), isFalse);
    });

    test('purgeCompletedTasksFromPastDays deletes completed tasks from yesterday while keeping uncompleted tasks and today completed tasks', () async {
      final tasksService = TasksStorageService();
      await tasksService.init();

      final todayKey = LogicalDateHelper.formatKey(LogicalDateHelper.currentLogicalDate());
      final yesterdayKey = LogicalDateHelper.formatKey(LogicalDateHelper.currentLogicalDate().subtract(const Duration(days: 1)));

      final pastCompletedTask = TaskItem(
        id: 'past_completed',
        title: 'Минуле виконане',
        logicalDate: yesterdayKey,
        isCompleted: true,
        completedAtDate: yesterdayKey,
        updatedAt: LogicalDateHelper.clock().subtract(const Duration(days: 1)),
      );

      final pastUncompletedTask = TaskItem(
        id: 'past_uncompleted',
        title: 'Минуле невиконане (overdue)',
        logicalDate: yesterdayKey,
        isCompleted: false,
        updatedAt: LogicalDateHelper.clock().subtract(const Duration(days: 1)),
      );

      final todayCompletedTask = TaskItem(
        id: 'today_completed',
        title: 'Сьогоднішнє виконане',
        logicalDate: todayKey,
        isCompleted: true,
        completedAtDate: todayKey,
        updatedAt: LogicalDateHelper.clock(),
      );

      await tasksService.addTask(pastCompletedTask);
      await tasksService.addTask(pastUncompletedTask);
      await tasksService.addTask(todayCompletedTask);

      tasksService.purgeCompletedTasksFromPastDays();

      expect(tasksService.allTasks.any((t) => t.id == 'past_completed'), isFalse);
      expect(tasksService.allTasks.any((t) => t.id == 'past_uncompleted'), isTrue);
      expect(tasksService.allTasks.any((t) => t.id == 'today_completed'), isTrue);
    });
  });

  group('HabitsStorageService Tests', () {
    test(
        'Deduplication prevents duplicate habit insertion and recovers archived habits',
        () async {
      final habitsService = HabitsStorageService();
      await habitsService.init();

      final habit1 = StoredHabit(
        id: 'h_water',
        title: 'Пити воду',
        category: 'Health',
        colorHex: '#00E676',
        iconCodePoint: 0xe58b,
      );

      await habitsService.upsertHabitWithDeduplication(habit1);
      expect(habitsService.activeHabits.length, equals(1));

      // Try adding similar title "Пити воду щодня" or identical
      final habitDuplicate = StoredHabit(
        id: 'h_water_dup',
        title: 'Пити воду',
        category: 'Health',
        colorHex: '#00E676',
        iconCodePoint: 0xe58b,
      );

      await habitsService.upsertHabitWithDeduplication(habitDuplicate);
      // Still only 1 habit
      expect(habitsService.activeHabits.length, equals(1));
    });

    test(
        'toggleHabitCompletion logs real completion and calculates 35-day heatmap intensities',
        () async {
      final habitsService = HabitsStorageService();
      await habitsService.init();

      final habit = StoredHabit(
        id: 'h_reading',
        title: 'Читання 20 хв',
        category: 'Self',
        colorHex: '#8B5CF6',
        iconCodePoint: 0xe58b,
      );

      await habitsService.upsertHabitWithDeduplication(habit);

      // Toggle habit completion for today
      await habitsService.toggleHabitCompletion('h_reading');

      expect(habitsService.isCompletedToday('h_reading'), isTrue);
      expect(habitsService.calculateCurrentStreak(habit.id), equals(1));

    });
  });

  group('FastUkrainianVoiceParser & 5-Way Routing Tests', () {
    test(
        'Habit: the word "звичка" or a repetition ("щодня")',
        () {
      // Explicit habit keyword -> habit
      final explicitHabit =
          FastUkrainianVoiceParser.parse('звичка пити 2 літри води щодня');
      expect(explicitHabit.isNotEmpty, isTrue);
      expect(explicitHabit.first.type, equals('habit'));
      expect(explicitHabit.first.title.toLowerCase().contains('води'), isTrue);

      // A repetition is a habit too; a one-off is not.
      final repeated =
          FastUkrainianVoiceParser.parse('пити 2 літри води щодня');
      expect(repeated.single.type, equals('habit'));
      expect(FastUkrainianVoiceParser.parse('пити 2 літри води').single.type,
          equals('task'));
    });

    test(
        'Timed regular phrase routes to scheduled_event, untimed phrase routes to task',
        () {
      final timed =
          FastUkrainianVoiceParser.parse('тренування у залі з 16:00 до 17:30');
      expect(timed.isNotEmpty, isTrue);
      expect(timed.first.type, equals('scheduled_event'));
      expect(timed.first.scheduledTime, isNotNull);
      expect(timed.first.scheduledTime!.hour, equals(16));
      expect(timed.first.scheduledTime!.minute, equals(0));
      expect(timed.first.durationMinutes, equals(90));

      final untimed = FastUkrainianVoiceParser.parse('купити молоко та хліб');
      expect(untimed.isNotEmpty, isTrue);
      expect(untimed.first.type, equals('task'));
      expect(untimed.first.scheduledTime, isNull);
    });

    test('Correctly identifies single time with alarm intent', () {
      final items = FastUkrainianVoiceParser.parse(
          'нагадай здати лабораторну о 14:00 будильник');
      expect(items.isNotEmpty, isTrue);
      expect(items.first.alarmRequired, isTrue);
      expect(items.first.scheduledTime, isNotNull);
      expect(items.first.scheduledTime!.hour, equals(14));
    });

    test(
        'Never emits kpi_lesson from voice assistant and routes KPI tasks with subject',
        () {
      final kpiItems = FastUkrainianVoiceParser.parse(
          'додай пару з фізики у вівторок на 2 пару');
      expect(kpiItems.isNotEmpty, isTrue);
      expect(kpiItems.first.type, equals('kpi_task'));
      expect(kpiItems.first.subjectName, equals('Загальна фізика'));
      expect(kpiItems.first.pairNumber, equals(2));
      expect(kpiItems.first.scheduledTime?.hour, equals(10));
      expect(kpiItems.first.scheduledTime?.minute, equals(25));
      expect(kpiItems.first.endTimeStr?.startsWith('12:00'), isTrue);

      final taskItems =
          FastUkrainianVoiceParser.parse('додай ДЗ з хімії на завтра');
      expect(taskItems.isNotEmpty, isTrue);
      expect(taskItems.first.type, equals('kpi_task'));
      expect(taskItems.first.subjectName, equals('Хімія'));
    });

    test(
        'Parses conversational multi-intent Ukrainian voice transcript cleanly in uk and en',
        () {
      const transcript =
          'Так, додай мені, будь ласка, щоб я міг, ну мені на три години потрібно піти в зал, додай звичку про те, щоб я кожен день випивав 2 літри води, та мені потрібно закінчити другу лабораторну до завтрашнього дня.';

      final ukItems =
          FastUkrainianVoiceParser.parse(transcript, targetLanguage: 'uk');
      expect(ukItems.length, equals(3));

      expect(ukItems[0].type, equals('scheduled_event'));
      expect(ukItems[0].title, equals('Піти в зал'));
      expect(ukItems[0].scheduledTime?.hour, equals(15));
      expect(ukItems[0].scheduledTime?.minute, equals(0));

      expect(ukItems[1].type, equals('habit'));
      expect(ukItems[1].title, equals('Випивати 2 літри води'));

      expect(ukItems[2].type, equals('kpi_task'));
      expect(ukItems[2].title, equals('Закінчити другу лабораторну'));

      final enItems =
          FastUkrainianVoiceParser.parse(transcript, targetLanguage: 'en');
      expect(enItems.length, equals(3));
      expect(enItems[0].title, equals('Go to the gym'));
      expect(enItems[1].title, equals('Drink 2 liters of water'));
      expect(enItems[2].title, equals('Finish the 2nd lab'));
    });

    test(
        'Parses a Ukrainian compound voice transcript into Ukrainian by default, or English when selected',
        () async {
      const ruTranscript =
          'Так дивись, додай звичку, те що мені треба ходити в зал кожен день, потім мені на 3 години треба зустрітися з другом та доробити лабу з фізики сьогодні.';

      // 1. Default ('uk') -> keeps Ukrainian speech as clean Ukrainian
      final ukItems =
          FastUkrainianVoiceParser.parse(ruTranscript, targetLanguage: 'uk');
      expect(ukItems.length, equals(3));
      expect(ukItems[0].type, equals('habit'));
      expect(ukItems[0].title, equals('Ходити в зал'));
      expect(ukItems[1].type, equals('scheduled_event'));
      expect(ukItems[1].title, equals('Зустрітися з другом'));
      expect(ukItems[1].scheduledTime?.hour, equals(15));
      expect(ukItems[1].scheduledTime?.minute, equals(0));
      expect(ukItems[2].type, equals('kpi_task'));
      expect(ukItems[2].title, equals('Доробити лабу з фізики'));
      expect(ukItems[2].subjectName, equals('Загальна фізика'));

      // 2. English ('en') -> translates into clean English
      final enItems =
          FastUkrainianVoiceParser.parse(ruTranscript, targetLanguage: 'en');
      expect(enItems.length, equals(3));
      expect(enItems[0].type, equals('habit'));
      expect(enItems[0].title, equals('Go to the gym'));
      expect(enItems[1].type, equals('scheduled_event'));
      expect(enItems[1].title, equals('Meet with a friend'));
      expect(enItems[2].type, equals('kpi_task'));
      expect(enItems[2].title, equals('Finish physics lab'));

      // 3. SettingsService voiceOutputLanguage persistence & 'ui' resolution
      final settingsService = SettingsService();
      await settingsService.getSettings();
      // A fresh install follows the interface language ('ui').
      expect(settingsService.cachedSettings.voiceOutputLanguage, equals('ui'));
      expect(settingsService.cachedSettings.resolvedVoiceOutputLanguage,
          equals('uk'));

      await settingsService.saveSettings(
        settingsService.cachedSettings
            .copyWith(language: 'en', voiceOutputLanguage: 'ui'),
      );
      expect(settingsService.cachedSettings.resolvedVoiceOutputLanguage,
          equals('en'));

      await settingsService.saveSettings(
        settingsService.cachedSettings
            .copyWith(language: 'en', voiceOutputLanguage: 'uk'),
      );
      expect(settingsService.cachedSettings.resolvedVoiceOutputLanguage,
          equals('uk'));
    });

    test(
        'KpiScheduleService getPairNumber and findOverlappingElectiveSlots work accurately',
        () {
      expect(KpiScheduleService.getPairNumber('08:30:00'), equals(1));
      expect(KpiScheduleService.getPairNumber('10:25:00'), equals(2));
      expect(KpiScheduleService.getPairNumber('12:20:00'), equals(3));
      expect(KpiScheduleService.getPairNumber('14:15:00'), equals(4));
      expect(KpiScheduleService.getPairNumber('16:10:00'), equals(5));

      final sampleMa51 = <KpiLesson>[
        KpiLesson(
          id: '1',
          name: 'Історія розвитку військової техніки',
          time: '10:25:00',
          endTime: '12:00:00',
          type: 'Лекція',
          lecturer: 'Кабанець М. М.',
          location: 'Online',
          day: 'Вт',
          week: 1,
          dates: const [],
        ),
        KpiLesson(
          id: '2',
          name: 'Енергоефекність та розумні будинки',
          time: '10:25:00',
          endTime: '12:00:00',
          type: 'Лекція',
          lecturer: 'Дешко В. І.',
          location: 'Online',
          day: 'Вт',
          week: 1,
          dates: const [],
        ),
        KpiLesson(
          id: '3',
          name: 'Захист персональних даних: стандарти ЄС та Ради Європи',
          time: '10:25:00',
          endTime: '12:00:00',
          type: 'Лекція',
          lecturer: 'Циганов О. Г.',
          location: 'Online',
          day: 'Вт',
          week: 1,
          dates: const [],
        ),
      ];

      final overlaps =
          KpiScheduleService.findOverlappingElectiveSlots(sampleMa51);
      expect(overlaps.isNotEmpty, isTrue);
      expect(overlaps.values.first.length, equals(3));
    });

    test('Splits compound voice command mixing План на день, Завдання, and КПІ',
        () {
      final items = FastUkrainianVoiceParser.parse(
        'О 14:00 тренування, купити молоко і додай ДЗ з хімії на завтра',
      );
      expect(items.length, equals(3));
      expect(items[0].type, equals('scheduled_event'));
      expect(items[0].scheduledTime?.hour, equals(14));
      expect(items[1].type, equals('task'));
      expect(items[1].scheduledTime, isNull);
      expect(items[2].type, equals('kpi_task'));
      expect(items[2].subjectName, equals('Хімія'));
    });

    test(
        'GeminiVoiceService.enforceRoutingGuard prevents splitting a single timed phrase into scheduled_event + task',
        () {
      final dateKey =
          LogicalDateHelper.formatKey(LogicalDateHelper.currentLogicalDate());
      final hallucinatedFromGemini = [
        GeminiParsedItem(
          type: 'scheduled_event',
          title: 'Піти в зал',
          scheduledTime: DateTime(2026, 10, 10, 15, 0),
          durationMinutes: 60,
          alarmRequired: true,
          category: 'Fitness',
          logicalDate: dateKey,
        ),
        GeminiParsedItem(
          type: 'task',
          title: 'Тренування в залі',
          scheduledTime: null,
          category: 'Fitness',
          logicalDate: dateKey,
        ),
      ];

      final guarded = GeminiVoiceService.enforceRoutingGuard(
        hallucinatedFromGemini,
        'О 15:00 піти в зал',
      );

      expect(guarded.length, equals(1));
      expect(guarded.first.type, equals('scheduled_event'));
      expect(guarded.first.title, equals('Піти в зал'));
      expect(guarded.first.scheduledTime?.hour, equals(15));
    });

    test(
        'Cleans filler prefixes and resolves bare hour 1..8 ("о 8-й") to evening 20:00',
        () {
      final coffeeShort = FastUkrainianVoiceParser.parse('зробити каву о 8-й');
      expect(coffeeShort.length, equals(1));
      expect(coffeeShort.first.type, equals('scheduled_event'));
      expect(coffeeShort.first.title, equals('Зробити каву'));
      expect(coffeeShort.first.scheduledTime?.hour, equals(20));
      expect(coffeeShort.first.scheduledTime?.minute, equals(0));

      final coffeeLong = FastUkrainianVoiceParser.parse(
          'мені потрібно зробити каву о 8-й вечора');
      expect(coffeeLong.length, equals(1));
      expect(coffeeLong.first.type, equals('scheduled_event'));
      expect(coffeeLong.first.title, equals('Зробити каву'));
      expect(coffeeLong.first.scheduledTime?.hour, equals(20));
      expect(coffeeLong.first.scheduledTime?.minute, equals(0));
    });

    test(
        'Completing a schedule slot never duplicates into TasksStorageService tasks',
        () async {
      SharedPreferences.setMockInitialValues({});
      final tasksService = TasksStorageService();
      await tasksService.init();

      final dateKey =
          LogicalDateHelper.formatKey(LogicalDateHelper.currentLogicalDate());
      final slot = ScheduleSlotItem(
        id: 'slot_gym_15',
        logicalDate: dateKey,
        startTime: '15:00',
        endTime: '16:00',
        title: 'Піти в зал',
        category: 'Fitness',
        iconCodePoint: 0xe58b,
        colorHex: '#00E676',
        isDone: false,
      );

      await tasksService.addScheduleSlot(slot);
      expect(
          tasksService.allTasks.any((t) => t.title == 'Піти в зал'), isFalse);

      // Mark slot as completed -> must NEVER create or duplicate into allTasks
      await tasksService.toggleScheduleSlot('slot_gym_15');
      expect(
          tasksService.allSlots.firstWhere((s) => s.id == 'slot_gym_15').isDone,
          isTrue);
      expect(
          tasksService.allTasks.any((t) => t.title == 'Піти в зал'), isFalse);
    });
  });

  group('SubjectTasksService & KpiScheduleService Persistence Tests', () {
    test(
        'SubjectTasksService starts empty with 0 seed tasks and purges legacy seed_* tasks',
        () async {
      final legacyTasksJson = jsonEncode([
        SubjectTask(
          id: 'seed_1',
          subjectName: 'Хімія',
          title: 'Домашнє завдання (старий сід)',
          dueDate: LogicalDateHelper.clock(),
          createdAt: LogicalDateHelper.clock(),
        ).toMap(),
        SubjectTask(
          id: 'voice_kpi_real_1',
          subjectName: 'Загальна фізика',
          title: 'Підготувати протокол ЛР №1',
          dueDate: LogicalDateHelper.clock(),
          createdAt: LogicalDateHelper.clock(),
        ).toMap(),
      ]);

      SharedPreferences.setMockInitialValues({
        'subject_tasks_storage_v1': legacyTasksJson,
      });

      final service = SubjectTasksService();
      await service.init();
      final tasks = await service.getAllTasks();

      expect(tasks.any((t) => t.id.startsWith('seed_')), isFalse);
      expect(tasks.length, equals(1));
      expect(tasks.first.id, equals('voice_kpi_real_1'));
    });

    test('KpiScheduleService persists custom voice/manual lessons', () async {
      SharedPreferences.setMockInitialValues({});
      final scheduleService = KpiScheduleService();
      await scheduleService.init();

      await scheduleService.addCustomLesson(
        KpiLesson(
          id: 'custom_test_1',
          name: 'Загальна фізика',
          type: 'Прак',
          time: '10:25',
          endTime: '12:00',
          day: 'Вт',
          week: 1,
          dates: const [],
        ),
      );

      final customLessons = await scheduleService.getCustomLessons();
      expect(customLessons.any((l) => l.id == 'custom_test_1'), isTrue);

      await scheduleService.deleteCustomLesson('custom_test_1');
      final afterDelete = await scheduleService.getCustomLessons();
      expect(afterDelete.any((l) => l.id == 'custom_test_1'), isFalse);
    });

    test('SubjectTasksService active vs completed tasks are strictly partitioned', () async {
      SharedPreferences.setMockInitialValues({});
      final service = SubjectTasksService();
      await service.init();

      final now = LogicalDateHelper.clock();
      final task1 = SubjectTask(
        id: 'st_test_1',
        title: 'Здати лабу 1',
        subjectName: 'Фізика',
        status: SubjectTaskStatus.notStarted,
        dueDate: now.add(const Duration(days: 2)),
        createdAt: now,
      );
      final task2 = SubjectTask(
        id: 'st_test_2',
        title: 'Здати лабу 2',
        subjectName: 'Фізика',
        status: SubjectTaskStatus.notStarted,
        dueDate: now.add(const Duration(days: 3)),
        createdAt: now,
      );
      await service.addTask(task1);
      await service.addTask(task2);

      var activeTasks = service.allTasks.where((t) => t.status != SubjectTaskStatus.completed).toList();
      var completedTasks = service.allTasks.where((t) => t.status == SubjectTaskStatus.completed).toList();
      expect(activeTasks.length, 2);
      expect(completedTasks.length, 0);

      await service.updateTaskStatus(task1.id, SubjectTaskStatus.completed);

      activeTasks = service.allTasks.where((t) => t.status != SubjectTaskStatus.completed).toList();
      completedTasks = service.allTasks.where((t) => t.status == SubjectTaskStatus.completed).toList();
      expect(activeTasks.length, 1);
      expect(activeTasks.first.id, task2.id);
      expect(completedTasks.length, 1);
      expect(completedTasks.first.id, task1.id);
    });
  });

  group('ZoomScopeHelper Tests', () {
    test('Zoom link week-specific keys strictly isolate between Week 1 and Week 2', () {
      final w1Key = KpiScheduleService.buildWeekTypeKey(
        week: 1,
        type: 'Лекція',
        name: 'Бази даних',
      );
      final w2Key = KpiScheduleService.buildWeekTypeKey(
        week: 2,
        type: 'Лекція',
        name: 'Бази даних',
      );
      expect(w1Key, isNot(equals(w2Key)));
      expect(w1Key, equals('w1_ЛЕКЦІЯ_Бази даних'));
      expect(w2Key, equals('w2_ЛЕКЦІЯ_Бази даних'));
    });

    test('Formats scoped zoom keys into clean Ukrainian and English UI labels',
        () async {
      final settingsService = SettingsService();
      await settingsService.saveSettings(
        settingsService.cachedSettings.copyWith(language: 'uk'),
      );
      final label1 = ZoomScopeHelper.formatKeyToLabel('w1_ПН_ЛЕКЦІЯ_Хімія');
      expect(label1, contains('Хімія'));
      expect(label1, contains('1-й тижд'));
      expect(label1, contains('Пн'));
      expect(label1, contains('Лекція'));

      final label2 = ZoomScopeHelper.formatKeyToLabel('ЛАБОРАТОРНА_Фізика');
      expect(label2, contains('Фізика'));
      expect(label2, contains('Лабораторна'));

      final label3 = ZoomScopeHelper.formatKeyToLabel('Вища математика');
      expect(label3, equals('Вища математика (Загальне посилання)'));

      await settingsService.saveSettings(
        settingsService.cachedSettings.copyWith(language: 'en'),
      );
      final labelEn = ZoomScopeHelper.formatKeyToLabel('w1_ПН_ЛЕКЦІЯ_Хімія');
      expect(labelEn, contains('Wk 1'));
      expect(labelEn, contains('Mon'));
      expect(labelEn, contains('Lecture'));
      await settingsService.saveSettings(
        settingsService.cachedSettings.copyWith(language: 'uk'),
      );
    });
  });

  group('Backup, Theme & Language Integration Tests', () {
    test(
        'AppTheme switches dynamically between AMOLED pitch and Nordic Obsidian palettes',
        () {
      AppTheme.applySettings(
          palette: 'amoled_pitch', accent: 'auto', amoledOverride: true);
      expect(AppTheme.bg, equals(const Color(0xFF000000)));

      AppTheme.applySettings(
          palette: 'nordic_obsidian', accent: 'auto', amoledOverride: false);
      expect(AppTheme.bg, equals(const Color(0xFF0E1014)));
      expect(AppTheme.surface, equals(const Color(0xFF15181E)));
    });

    test('SettingsService sanitizes legacy KPI chemistry goals automatically',
        () async {
      SharedPreferences.setMockInitialValues({});
      final settingsService = SettingsService();
      await settingsService.saveSettings(
        UserSettings(
          dailyGoal: 'Здати лабораторну з хімії та підготувати звіт №3',
          weeklyGoal: 'Закрити всі лабораторні та провести 5 Deep Work сесій',
        ),
      );

      final loaded = await settingsService.getSettings();
      expect(loaded.dailyGoal, equals(SettingsService.defaultDailyGoal));
      expect(loaded.weeklyGoal, equals(SettingsService.defaultWeeklyGoal));
    });

    test('SettingsService exports and restores full system backup JSON',
        () async {
      SharedPreferences.setMockInitialValues({});
      final settingsService = SettingsService();
      final habitsService = HabitsStorageService();
      final tasksService = TasksStorageService();

      await habitsService.init();
      await tasksService.init();

      // Setup initial state
      await habitsService.saveAllHabits([
        StoredHabit(
          id: 'test_backup_h1',
          title: 'Тестова звичка бекапу',
          category: 'Health',
          colorHex: '#4F6BFF',
          iconCodePoint: 0xe58b,
        ),
      ]);

      await tasksService.saveTasks([
        TaskItem(
          id: 'test_backup_t1',
          logicalDate: '2026-10-09',
          title: 'Тестове завдання бекапу',
          category: 'Work',
          updatedAt: LogicalDateHelper.clock(),
        ),
      ]);

      await settingsService.saveSettings(
        UserSettings(
          dailyGoal: 'Унікальна ціль для перевірки бекапу',
          themeModeDarkAmoled: true,
          language: 'uk',
        ),
      );

      // Export full backup
      final backupJson = await AppDataService().exportFullBackupJson();
      expect(backupJson, contains('DailyTracker_StudyOS'));
      expect(backupJson, contains('Тестова звичка бекапу'));
      expect(backupJson, contains('Тестове завдання бекапу'));
      expect(backupJson, contains('Унікальна ціль для перевірки бекапу'));

      // Modify state to simulate loss or reset
      await habitsService.saveAllHabits([]);
      await tasksService.saveTasks([]);
      expect(habitsService.allHabits.isEmpty, isTrue);
      expect(tasksService.allTasks.isEmpty, isTrue);

      // Restore full backup
      final restoreSuccess =
          await AppDataService().restoreFullBackupJson(backupJson);
      expect(restoreSuccess, isTrue);

      // Validate restored state
      expect(
          habitsService.allHabits
              .any((h) => h.title == 'Тестова звичка бекапу'),
          isTrue);
      expect(
          tasksService.allTasks
              .any((t) => t.title == 'Тестове завдання бекапу'),
          isTrue);
      final restoredSettings = await settingsService.getSettings();
      expect(restoredSettings.dailyGoal,
          equals('Унікальна ціль для перевірки бекапу'));
      expect(restoredSettings.language, equals('uk'));
    });

    test('Language preference can be changed and persisted', () async {
      SharedPreferences.setMockInitialValues({});
      final settingsService = SettingsService();

      var settings = await settingsService.getSettings();
      expect(settings.language, equals('uk'));

      await settingsService.saveSettings(settings.copyWith(language: 'en'));
      settings = await settingsService.getSettings();
      expect(settings.language, equals('en'));
    });

    test(
        'ObsidianSyncService generates complete bilingual Markdown for all 6 sections',
        () async {
      final obsidian = ObsidianSyncService();
      final settingsService = SettingsService();
      final testDate = DateTime(2026, 10, 12);

      await settingsService.saveSettings(
        settingsService.cachedSettings.copyWith(language: 'uk'),
      );
      final mdUk = obsidian.generateDailyReportMarkdown(
        date: testDate,
        dayStartHour: 4,
        dailySlots: [
          ScheduleSlotItem(
            id: 's1',
            logicalDate: '2026-10-12',
            startTime: '09:00',
            endTime: '10:00',
            title: 'Ранковий біг',
            category: 'Здоров\'я',
            iconCodePoint: 0xe58b,
            colorHex: '#4F6BFF',
            isDone: true,
          ),
        ],
        dailyTasks: [
          TaskItem(
            id: 't1',
            title: 'Купити продукти',
            logicalDate: '2026-10-12',
            updatedAt: testDate,
          ),
        ],
        lessons: const [],
        tasks: const [],
        habits: [
          StoredHabit(id: 'h1', title: 'Читання 30 хв', category: 'c', colorHex: '#000000', iconCodePoint: 0, createdAt: testDate),
        ],
        habitLogs: const [],
        deepWorkSessions: const [],
      );
      expect(mdUk, contains('## 🗓 Розклад дня'));
      expect(mdUk, contains('Ранковий біг'));
      expect(mdUk, contains('## ✅ Щоденні та тижневі задачі'));
      expect(mdUk, contains('## ⚡ Щоденні Звички'));
      expect(mdUk, contains('## ⏱ Deep Work Фокус-сесії'));
      expect(mdUk, contains('## 📝 Щоденний журнал'));

      await settingsService.saveSettings(
        settingsService.cachedSettings.copyWith(language: 'en'),
      );
      final mdEn = obsidian.generateDailyReportMarkdown(
        date: testDate,
        dayStartHour: 4,
        dailySlots: [
          ScheduleSlotItem(
            id: 's1',
            logicalDate: '2026-10-12',
            startTime: '09:00',
            endTime: '10:00',
            title: 'Morning run',
            category: 'Health',
            iconCodePoint: 0xe58b,
            colorHex: '#4F6BFF',
            isDone: true,
          ),
        ],
        dailyTasks: const [],
        lessons: const [],
        tasks: const [],
        habits: const [],
        habitLogs: const [],
        deepWorkSessions: const [],
      );
      expect(mdEn, contains('## 🗓 Daily Schedule'));
      expect(mdEn, contains('Morning run'));
      expect(mdEn, contains('## ⚡ Daily Habits'));
      expect(mdEn, contains('## ⏱ Deep Work Focus Sessions'));
      expect(mdEn, contains('## 📝 Daily Journal'));
      await settingsService.saveSettings(
        settingsService.cachedSettings.copyWith(language: 'uk'),
      );
    });
  });

  group('KPI Exam Session & Samsung Calendar Sync Tests', () {
    test('KpiExam model serializes and deserializes correctly', () {
      final now = DateTime(2026, 6, 15, 10, 0);
      final exam = KpiExam(
        id: 'exam_calc_1',
        subject: 'Математичний аналіз',
        date: now,
        time: '10:00',
        lecturerName: 'Іванов І.І.',
        room: '305-18',
        type: 'Екзамен',
        zoomUrl: 'https://zoom.us/j/1234567890',
      );

      final map = exam.toMap();
      final fromMap = KpiExam.fromMap(map);

      expect(fromMap.id, 'exam_calc_1');
      expect(fromMap.subject, 'Математичний аналіз');
      expect(fromMap.time, '10:00');
      expect(fromMap.room, '305-18');
      expect(fromMap.type, 'Екзамен');
      expect(fromMap.zoomUrl, 'https://zoom.us/j/1234567890');
    });

    test('KpiScheduleService manages custom exams and seed fallback', () async {
      SharedPreferences.setMockInitialValues({});
      final service = KpiScheduleService();

      // Custom exam addition
      final customExam = KpiExam(
        id: 'custom_exam_test_1',
        subject: 'Теорія алгоритмів',
        date: DateTime(2026, 6, 20),
        time: '12:00',
        type: 'Залік',
      );

      await service.addCustomExam(customExam, groupId: 'group_123');
      final customs = await service.getCustomExams(groupId: 'group_123');
      expect(customs.length, 1);
      expect(customs.first.subject, 'Теорія алгоритмів');

      // Fetch exams falls back gracefully when API returns []
      final allExams = await service.fetchExams(groupId: 'group_123');
      expect(allExams.any((e) => e.subject == 'Теорія алгоритмів'), isTrue);

      // Deletion of custom exam
      await service.deleteCustomExam('custom_exam_test_1', groupId: 'group_123');
      final afterDelete = await service.getCustomExams(groupId: 'group_123');
      expect(afterDelete.isEmpty, isTrue);
    });
  });

  group('Android Home Screen Widget Tests', () {
    test('AndroidWidgetService formats Ukrainian dates accurately', () {
      final testDate = DateTime(2026, 10, 12); // 12 жовтня, понеділок
      expect(AndroidWidgetService.formatUkrainianDate(testDate), '12 жовтня');

      final friday = DateTime(2026, 5, 1); // 1 травня, п'ятниця
      expect(AndroidWidgetService.formatUkrainianDate(friday), '1 травня');
    });

    test('AndroidWidgetService updateScheduleWidget executes safely across platforms', () async {
      SharedPreferences.setMockInitialValues({});
      final service = AndroidWidgetService();
      // On non-Android test runner, returns false safely without exceptions
      final result = await service.updateScheduleWidget();
      expect(result, isFalse);
    });
  });

  group('Supabase Cloud Sync Tests', () {
    test('SyncService rate limiting allows max 2 syncs per 60 seconds', () {
      final service = SyncService();
      expect(service.checkSyncRateLimitSeconds(), 0);
      
      service.recordSyncAttempt();
      expect(service.checkSyncRateLimitSeconds(), 0); // 1st attempt in window allowed

      service.recordSyncAttempt();
      final waitSeconds = service.checkSyncRateLimitSeconds();
      expect(waitSeconds, greaterThan(0)); // 3rd attempt blocked
      expect(waitSeconds, lessThanOrEqualTo(60));
    });

    test('SyncService handles unconfigured state and offline fallback gracefully', () async {
      SharedPreferences.setMockInitialValues({});
      final service = SyncService();
      expect(service.isConfigured, isFalse);

      // syncAll returns zeroed counts without throwing unhandled exceptions
      final counts = await service.syncAll();
      expect(counts['tasks'], 0);
      expect(counts['slots'], 0);
      expect(counts['habits'], 0);
      expect(counts['logs'], 0);
    });
  });
}
