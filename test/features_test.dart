import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LogicalDateHelper & Settings Tests', () {
    // The day start is global: later tests must get the default 05:00.
    tearDown(() {
      LogicalDateHelper.dayStartHour = 5;
      LogicalDateHelper.dayStartMinute = 0;
    });
    test('LogicalDateHelper accurately rolls over with custom hour and minute (06:30)', () {
      LogicalDateHelper.dayStartHour = 6;
      LogicalDateHelper.dayStartMinute = 30;

      // 06:29 AM on Oct 9 -> Still logically Oct 8
      final beforeShift = DateTime(2026, 10, 9, 6, 29);
      final logDateBefore = LogicalDateHelper.getLogicalDate(beforeShift);
      expect(logDateBefore.day, 8);

      // 06:31 AM on Oct 9 -> Logically Oct 9
      final afterShift = DateTime(2026, 10, 9, 6, 31);
      final logDateAfter = LogicalDateHelper.getLogicalDate(afterShift);
      expect(logDateAfter.day, 9);

      // getDayStartTime should return exact 06:30:00
      final dayStart = LogicalDateHelper.getDayStartTime(DateTime(2026, 10, 9));
      expect(dayStart.hour, 6);
      expect(dayStart.minute, 30);
      expect(dayStart.second, 0);
    });

    test('SettingsService saves and loads dayStartHour and dayStartMinute', () async {
      SharedPreferences.setMockInitialValues({});
      final service = SettingsService();

      final settings = UserSettings(
        dayStartHour: 6,
        dayStartMinute: 30,
      );

      await service.saveSettings(settings);
      final loaded = await service.getSettings();

      expect(loaded.dayStartHour, 6);
      expect(loaded.dayStartMinute, 30);
      expect(LogicalDateHelper.dayStartHour, 6);
      expect(LogicalDateHelper.dayStartMinute, 30);
    });
  });

  group('KpiScheduleService Zoom Links & Alternate Weeks Tests', () {
    test('getCurrentWeekNumber alternates properly between consecutive Mondays', () {
      final service = KpiScheduleService();

      // Monday in Semester 1 (e.g. Sept 7, 2026)
      final week2Mon = DateTime(2026, 9, 7);
      final w2 = service.getCurrentWeekNumber(week2Mon);

      // Following Monday (Sept 14, 2026 - alternate week)
      final week1Mon = DateTime(2026, 9, 14);
      final w1 = service.getCurrentWeekNumber(week1Mon);

      expect(w2 != w1, isTrue);

      // Following Monday (Sept 21, 2026 - through alternating week)
      final week2Again = DateTime(2026, 9, 21);
      final w2Again = service.getCurrentWeekNumber(week2Again);
      expect(w2Again, equals(w2));
    });

    test('Zoom link persists and resolves across alternating weeks', () {
      final zoomLinks = <String, String>{
        // 1. General type key for both weeks
        'ЛЕКЦІЯ_Вища математика': 'https://zoom.us/j/111111',
        // 2. Subject fallback for chemistry
        'Хімія': 'https://meet.google.com/chem-room',
        // 3. Specific link for physics lab only on week 1
        'w1_ПН_ЛАБОРАТОРНА_Фізика': 'https://zoom.us/j/physics-lab-w1',
      };

      // Week 1 lecture of Higher Math
      final mathWeek1 = KpiScheduleService.resolveZoomLink(
        zoomLinks,
        week: 1,
        day: 'Пн',
        type: 'Лекція',
        name: 'Вища математика',
      );
      expect(mathWeek1, 'https://zoom.us/j/111111');

      // Week 2 lecture of Higher Math (next week / alternating week)
      final mathWeek2 = KpiScheduleService.resolveZoomLink(
        zoomLinks,
        week: 2,
        day: 'Пн',
        type: 'Лекція',
        name: 'Вища математика',
      );
      // Link must persist and resolve for both weeks!
      expect(mathWeek2, 'https://zoom.us/j/111111');

      // Fallback works for any chemistry pair on any week
      final chemWeek1 = KpiScheduleService.resolveZoomLink(
        zoomLinks,
        week: 1,
        day: 'Ср',
        type: 'Практика',
        name: 'Хімія',
      );
      final chemWeek2 = KpiScheduleService.resolveZoomLink(
        zoomLinks,
        week: 2,
        day: 'Ср',
        type: 'Практика',
        name: 'Хімія',
      );
      expect(chemWeek1, 'https://meet.google.com/chem-room');
      expect(chemWeek2, 'https://meet.google.com/chem-room');

      // Specific week 1 lab resolves only on week 1, not week 2
      final physicsW1 = KpiScheduleService.resolveZoomLink(
        zoomLinks,
        week: 1,
        day: 'Пн',
        type: 'Лабораторна',
        name: 'Фізика',
      );
      final physicsW2 = KpiScheduleService.resolveZoomLink(
        zoomLinks,
        week: 2,
        day: 'Пн',
        type: 'Лабораторна',
        name: 'Фізика',
      );
      expect(physicsW1, 'https://zoom.us/j/physics-lab-w1');
      expect(physicsW2, isNull);
    });

    test('Exact single-lesson zoom link isolates strictly to that specific time slot', () {
      final exactKeyW2_1025 = KpiScheduleService.buildExactLessonKey(
        week: 2,
        day: 'Чт',
        time: '10:25:00',
        name: 'Основи національного спротиву',
      );

      final zoomLinks = <String, String>{
        exactKeyW2_1025: 'https://zoom.us/j/single-lecture-1025',
      };

      // Lesson 1 on Week 2 at 10:25:00 -> MATCHES exactKey
      final lesson1 = KpiScheduleService.resolveZoomLink(
        zoomLinks,
        week: 2,
        day: 'Чт',
        time: '10:25:00',
        type: 'Лекція',
        name: 'Основи національного спротиву',
      );
      expect(lesson1, 'https://zoom.us/j/single-lecture-1025');

      // Lesson 2 on Week 2 at 12:20:00 on the SAME DAY -> MUST BE NULL
      final lesson2SameDayDifferentTime = KpiScheduleService.resolveZoomLink(
        zoomLinks,
        week: 2,
        day: 'Чт',
        time: '12:20:00',
        type: 'Лекція',
        name: 'Основи національного спротиву',
      );
      expect(lesson2SameDayDifferentTime, isNull);

      // Lesson 3 on Week 1 at 10:25:00 on DIFFERENT WEEK -> MUST BE NULL
      final lesson3DifferentWeek = KpiScheduleService.resolveZoomLink(
        zoomLinks,
        week: 1,
        day: 'Чт',
        time: '10:25:00',
        type: 'Лекція',
        name: 'Основи національного спротиву',
      );
      expect(lesson3DifferentWeek, isNull);
    });

    test('Exact lesson ID and __NONE__ suppression marker override broad keys', () {
      final zoomLinks = <String, String>{
        // Broad key
        'Основи національного спротиву': 'https://zoom.us/j/general-subject-link',
        // Specific suppressed lesson
        'exact_w2_ЧТ_10:25:00_Основи національного спротиву': '__NONE__',
      };

      // Suppressed lesson must return null even with broad fallback
      final suppressed = KpiScheduleService.resolveZoomLink(
        zoomLinks,
        week: 2,
        day: 'Чт',
        time: '10:25:00',
        type: 'Лекція',
        name: 'Основи національного спротиву',
      );
      expect(suppressed, isNull);

      // Other lesson uses the general fallback
      final other = KpiScheduleService.resolveZoomLink(
        zoomLinks,
        week: 2,
        day: 'Чт',
        time: '12:20:00',
        type: 'Лекція',
        name: 'Основи національного спротиву',
      );
      expect(other, 'https://zoom.us/j/general-subject-link');
    });
  });
}
