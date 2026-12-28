import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LogicalDateHelper & Settings Tests', () {
    tearDown(() {
      LogicalDateHelper.dayStartHour = 5;
      LogicalDateHelper.dayStartMinute = 0;
    });
    test('LogicalDateHelper accurately rolls over with custom hour and minute (06:30)', () {
      LogicalDateHelper.dayStartHour = 6;
      LogicalDateHelper.dayStartMinute = 30;

      final beforeShift = DateTime(2026, 10, 9, 6, 29);
      final logDateBefore = LogicalDateHelper.getLogicalDate(beforeShift);
      expect(logDateBefore.day, 8);

      final afterShift = DateTime(2026, 10, 9, 6, 31);
      final logDateAfter = LogicalDateHelper.getLogicalDate(afterShift);
      expect(logDateAfter.day, 9);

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

      final week2Mon = DateTime(2026, 9, 7);
      final w2 = service.getCurrentWeekNumber(week2Mon);

      final week1Mon = DateTime(2026, 9, 14);
      final w1 = service.getCurrentWeekNumber(week1Mon);

      expect(w2 != w1, isTrue);

      final week2Again = DateTime(2026, 9, 21);
      final w2Again = service.getCurrentWeekNumber(week2Again);
      expect(w2Again, equals(w2));
    });

    test('Zoom link persists and resolves across alternating weeks', () {
      final zoomLinks = <String, String>{
        'ЛЕКЦІЯ_Вища математика': 'https://zoom.us/j/111111',
        'Хімія': 'https://meet.google.com/chem-room',
        'w1_ПН_ЛАБОРАТОРНА_Фізика': 'https://zoom.us/j/physics-lab-w1',
      };

      final mathWeek1 = KpiScheduleService.resolveZoomLink(
        zoomLinks,
        week: 1,
        day: 'Пн',
        type: 'Лекція',
        name: 'Вища математика',
      );
      expect(mathWeek1, 'https://zoom.us/j/111111');

      final mathWeek2 = KpiScheduleService.resolveZoomLink(
        zoomLinks,
        week: 2,
        day: 'Пн',
        type: 'Лекція',
        name: 'Вища математика',
      );
      expect(mathWeek2, 'https://zoom.us/j/111111');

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

      final lesson1 = KpiScheduleService.resolveZoomLink(
        zoomLinks,
        week: 2,
        day: 'Чт',
        time: '10:25:00',
        type: 'Лекція',
        name: 'Основи національного спротиву',
      );
      expect(lesson1, 'https://zoom.us/j/single-lecture-1025');

      final lesson2SameDayDifferentTime = KpiScheduleService.resolveZoomLink(
        zoomLinks,
        week: 2,
        day: 'Чт',
        time: '12:20:00',
        type: 'Лекція',
        name: 'Основи національного спротиву',
      );
      expect(lesson2SameDayDifferentTime, isNull);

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
        'Основи національного спротиву': 'https://zoom.us/j/general-subject-link',
        'exact_w2_ЧТ_10:25:00_Основи національного спротиву': '__NONE__',
      };

      final suppressed = KpiScheduleService.resolveZoomLink(
        zoomLinks,
        week: 2,
        day: 'Чт',
        time: '10:25:00',
        type: 'Лекція',
        name: 'Основи національного спротиву',
      );
      expect(suppressed, isNull);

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
