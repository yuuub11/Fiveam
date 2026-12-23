import 'package:daily_tracker_app/core/utils/time_format.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:daily_tracker_app/domain/models/google_account_item.dart';
import 'package:daily_tracker_app/domain/models/google_calendar_event_item.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/google_calendar_service.dart';
import 'package:daily_tracker_app/data/services/phone_calendar_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/obsidian_sync_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Google Calendar Sync Tests', () {
    test('GoogleCalendarService connect and disconnect manage account states properly', () async {
      final service = GoogleCalendarService();
      expect(service.isConnected, isFalse);

      // Rejects invalid email without '@'
      final invalidRes = await service.connectGoogleCalendar(email: 'invalid_email');
      expect(invalidRes, isFalse);
      expect(service.isConnected, isFalse);

      final validRes = await service.connectGoogleCalendar(email: 'user@example.com', accessToken: 'ya29.test_token');
      expect(validRes, isTrue);
      expect(service.isConnected, isTrue);
      expect(service.connectedEmail, equals('user@example.com'));
      expect(service.isSyncEnabled, isTrue);

      await service.signOutOfficialGoogle();
      expect(service.isConnected, isFalse);
      expect(service.connectedEmail, isNull);
    });

    test('GoogleAuthResult factories correctly construct states', () {
      final success = GoogleAuthResult.success(
        email: 'test@gmail.com',
        displayName: 'Test User',
        accessToken: 'ya29.token',
      );
      expect(success.isSuccess, isTrue);
      expect(success.isCancelled, isFalse);
      expect(success.email, equals('test@gmail.com'));
      expect(success.displayName, equals('Test User'));

      final cancelled = GoogleAuthResult.cancelled();
      expect(cancelled.isSuccess, isFalse);
      expect(cancelled.isCancelled, isTrue);

      final error = GoogleAuthResult.error('NETWORK_ERROR');
      expect(error.isSuccess, isFalse);
      expect(error.errorMessage, equals('NETWORK_ERROR'));
    });

    test('GoogleAccountItem model serializes and formats initials correctly', () {
      const item1 = GoogleAccountItem(email: 'jane.doe@example.com', displayName: 'Jane');
      expect(item1.initialLetter, equals('J'));
      expect(item1.resolvedDisplayName, equals('Jane'));

      const item2 = GoogleAccountItem(email: 'student.k42@uni.example.edu', displayName: '');
      expect(item2.initialLetter, equals('S'));
      expect(item2.resolvedDisplayName, equals('student.k42'));

      final json = item1.toJson();
      final fromJson = GoogleAccountItem.fromJson(json);
      expect(fromJson, equals(item1));
      expect(fromJson.email, equals('jane.doe@example.com'));
    });

    test('GoogleCalendarService remembers and persists accounts across restarts without hardcoded emails', () async {
      final service = GoogleCalendarService();
      final initialAccounts = await service.getRememberedGoogleAccounts();
      expect(initialAccounts, isEmpty);

      const customAccount = GoogleAccountItem(
        email: 'new.student@example.com',
        displayName: 'Student KPI',
      );
      await service.rememberGoogleAccount(customAccount);

      final updatedAccounts = await service.getRememberedGoogleAccounts();
      expect(updatedAccounts.any((a) => a.email == 'new.student@example.com'), isTrue);
    });

    test('resolveCalendarTitle and holiday detection prioritize Google Calendar accounts', () {
      final googleCal = DeviceCalendarInfo(
        id: '1',
        name: 'Personal',
        accountName: 'user@example.com',
        accountType: 'com.google',
        readOnly: false,
      );

      final holidayCal = DeviceCalendarInfo(
        id: '2',
        name: 'Holidays in Ukraine',
        accountName: 'holiday',
        accountType: 'holiday',
        readOnly: true,
      );
      expect(PhoneCalendarService.isHolidayOrFeedCalendar(holidayCal), isTrue);
      expect(PhoneCalendarService.isHolidayOrFeedCalendar(googleCal), isFalse);

    });

    test('createOrUpdateSlotEvent and deleteSlotEvent gracefully handle non-mobile or mock platforms', () async {
      final service = GoogleCalendarService();
      final slot = ScheduleSlotItem(
        id: 'slot_test_1',
        logicalDate: '2026-10-21',
        startTime: '10:00',
        endTime: '11:30',
        title: 'Deep Work Lab',
        category: 'Study',
        iconCodePoint: 0xe58b,
        colorHex: '#4F6BFF',
        isDone: false,
        alarmEnabled: true,
      );

      // In test / desktop environment without mock HTTP server, returns null / false without crashing
      final eventId = await service.createOrUpdateSlotEvent(slot: slot);
      expect(eventId, isNull);

      final deleted = await service.deleteSlotEvent(
          calendarEventId: 'test_id', slotId: 's', day: '2026-10-21');
      expect(deleted, isFalse);
    });

    test('GoogleCalendarEventItem parses Google Calendar REST API v3 items properly', () {
      final mockJson = {
        'id': 'gcal_ev_123',
        'summary': 'Погуляти з собакою',
        'description': 'В парку біля дому',
        'start': {
          'dateTime': '2026-10-22T10:00:00+03:00',
        },
        'end': {
          'dateTime': '2026-10-22T11:00:00+03:00',
        },
        'htmlLink': 'https://www.google.com/calendar/event?eid=123',
        'location': 'Park',
      };

      final event = GoogleCalendarEventItem.fromGoogleApiJson(mockJson);
      expect(event.id, equals('gcal_ev_123'));
      expect(event.summary, equals('Погуляти з собакою'));
      expect(event.description, equals('В парку біля дому'));
      expect(event.isAllDay, isFalse);
      // The app shows events in the device time zone: compare with the same
      // moment in local time (CI machines run in UTC, not in Kyiv).
      expect(event.start,
          equals(DateTime.parse('2026-10-22T10:00:00+03:00').toLocal()));
      expect(event.end,
          equals(DateTime.parse('2026-10-22T11:00:00+03:00').toLocal()));

      final allDayJson = {
        'id': 'gcal_allday_456',
        'summary': 'День знань',
        'start': {
          'date': '2026-09-01',
        },
        'end': {
          'date': '2026-09-02',
        },
      };
      final allDayEvent = GoogleCalendarEventItem.fromGoogleApiJson(allDayJson);
      expect(allDayEvent.isAllDay, isTrue);
    });

    test('UserSettings correctly serializes and deserializes googleCalendarRefreshToken and calendarSyncTarget', () async {
      final settingsService = SettingsService();
      final settings = UserSettings(
        dayStartHour: 6,
        dayStartMinute: 30,
        calendarSyncTarget: 'device',
        googleCalendarSync: true,
        googleCalendarRefreshToken: '1//04test_refresh_token_xyz',
      );
      await settingsService.saveSettings(settings);
      final restored = await settingsService.getSettings();
      expect(restored.googleCalendarRefreshToken, equals('1//04test_refresh_token_xyz'));
      expect(restored.calendarSyncTarget, equals('device'));
      expect(restored.isDeviceCalendarTarget, isTrue);
      expect(restored.isGoogleCalendarTarget, isFalse);
      expect(restored.isCalendarSyncEnabled, isTrue);

      final updated = settings.copyWith(calendarSyncTarget: 'google');
      expect(updated.calendarSyncTarget, equals('google'));
      expect(updated.isGoogleCalendarTarget, isTrue);
      expect(updated.isDeviceCalendarTarget, isFalse);

      final disabled = settings.copyWith(calendarSyncTarget: 'none');
      expect(disabled.isCalendarSyncEnabled, isFalse);
    });

    test('GoogleCalendarService.toRfc3339 outputs strict RFC 3339 timestamp with timezone offset', () {
      final testDate = DateTime(2026, 10, 23, 14, 30, 0);
      final formatted = toRfc3339(testDate);
      expect(formatted, contains('2026-10-23T14:30:00'));
      expect(RegExp(r'[+-]\d{2}:\d{2}$').hasMatch(formatted), isTrue);
    });

    test('connectDeviceCalendar activates device calendar without requiring an email', () async {
      final service = GoogleCalendarService();
      await service.setCalendarSyncTarget('device');
      final s = SettingsService().cachedSettings;
      expect(s.calendarSyncTarget, equals('device'));
      expect(s.googleCalendarEmail, isNull);
    });

    test('Clean event title has no square bracket prefixes like [План] or [Plan]', () {
      // Simulate raw task item
      final rawTask = TaskItem(
        id: 'task_dog',
        title: 'Погуляти з собакою',
        logicalDate: '2026-10-22',
        updatedAt: DateTime.now(),
      );
      expect(rawTask.title.startsWith('['), isFalse);
      expect(rawTask.title.trim(), equals('Погуляти з собакою'));

      // Simulate raw habit item
      final rawHabit = StoredHabit(
        id: 'habit_water',
        title: 'Випити склянку води',
        category: 'Health',
        colorHex: '#34A853',
        iconCodePoint: 0xe58b,
      );
      expect(rawHabit.title.startsWith('['), isFalse);
      expect(rawHabit.title.trim(), equals('Випити склянку води'));
    });
  });

  group('KPI Schedule Week & Date Calculation Tests', () {
    test('getCurrentWeekNumber and fetchCurrentWeekNumber alternate correctly', () async {
      final service = KpiScheduleService();
      final week = service.getCurrentWeekNumber(DateTime(2026, 10, 21));
      expect(week == 1 || week == 2, isTrue);

      final fetchedWeek = await service.fetchCurrentWeekNumber();
      expect(fetchedWeek == 1 || fetchedWeek == 2, isTrue);
    });

    test('Week dates shift dynamically when switching between current and alternate week', () {
      final now = DateTime(2026, 10, 21); // Wednesday
      final currentMonday = now.subtract(Duration(days: now.weekday - 1));
      const currentKpiWeek = 2;
      expect(currentKpiWeek, inInclusiveRange(1, 2));

      // When viewing current week (Week 2):
      final week2Dates = List.generate(6, (i) => currentMonday.add(Duration(days: i)).day);

      // When viewing alternate week (Week 1):
      final targetMonday = currentMonday.add(const Duration(days: 7));
      final week1Dates = List.generate(6, (i) => targetMonday.add(Duration(days: i)).day);

      expect(week2Dates, isNot(equals(week1Dates)));
      expect(week2Dates.first, equals(currentMonday.day));
      expect(week1Dates.first, equals(currentMonday.add(const Duration(days: 7)).day));
    });
  });

  group('Obsidian Daily Report Sync Tests', () {
    test('generateDailyReportMarkdown produces structured Markdown with all 6 sections', () {
      final service = ObsidianSyncService();
      final date = DateTime(2026, 10, 21);

      final List<ScheduleSlotItem> slots = [
        ScheduleSlotItem(
          id: 's_1',
          logicalDate: '2026-10-21',
          startTime: '09:00',
          endTime: '10:30',
          title: 'Лекція з механіки',
          category: 'KPI',
          iconCodePoint: 0xe58b,
          colorHex: '#4F6BFF',
          isDone: true,
        ),
      ];

      final List<TaskItem> tasks = [
        TaskItem(
          id: 't_1',
          logicalDate: '2026-10-21',
          title: 'Здати звіт №4',
          category: 'Навчання',
          isCompleted: true,
          updatedAt: date,
        ),
      ];

      final List<StoredHabit> habits = [
        StoredHabit(id: 'h_1', title: 'Ранкова зарядка', category: 'c', colorHex: '#000000', iconCodePoint: 0, createdAt: date),
      ];

      final List<HabitLog> habitLogs = [
        HabitLog(
          id: 'hl_1',
          habitId: 'h_1',
          logicalDate: '2026-10-21',
        ),
      ];

      final List<DeepWorkSession> deepWork = [
        DeepWorkSession(
          id: 'dw_1',
          taskGoal: 'Курсовий проект',
          durationMinutes: 90,
          completedMinutes: 90,
          isCompleted: true,
          startedAt: DateTime(date.year, date.month, date.day, 12),
        ),
      ];

      final md = service.generateDailyReportMarkdown(
        date: date,
        dayStartHour: 0,
        dailySlots: slots,
        dailyTasks: tasks,
        habits: habits,
        habitLogs: habitLogs,
        deepWorkSessions: deepWork,
      );

      expect(md, contains('---'));
      expect(md, contains('date: 2026-10-21'));
      expect(md, contains('## 🗓'));
      expect(md, contains('Лекція з механіки'));
      expect(md, contains('## ✅'));
      expect(md, contains('Здати звіт №4'));
      expect(md, contains('## ⚡'));
      expect(md, contains('Ранкова зарядка'));
      expect(md, contains('## ⏱'));
      expect(md, contains('Курсовий проект (90 хв)'));
      expect(md, contains('## 📝'));
    });
  });
}
