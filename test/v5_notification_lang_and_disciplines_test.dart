import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';
import 'package:daily_tracker_app/data/services/subject_tasks_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Notification Language & Ultra-Short Notifications Tests', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('UserSettings and SettingsService persist notificationLanguage correctly', () async {
      final settingsService = SettingsService();
      var current = await settingsService.getSettings();

      // A fresh install follows the interface language ('ui' -> 'uk' here).
      expect(current.notificationLanguage, equals('ui'));
      expect(current.resolvedNotificationLanguage, equals('uk'));

      // Switch to English
      await settingsService.saveSettings(current.copyWith(notificationLanguage: 'en'));
      current = await settingsService.getSettings();
      expect(current.notificationLanguage, equals('en'));

      // Switch back to Ukrainian
      await settingsService.saveSettings(current.copyWith(notificationLanguage: 'uk'));
      current = await settingsService.getSettings();
      expect(current.notificationLanguage, equals('uk'));
    });

    test('notification language follows the saved setting', () async {
      // Checks the real rule (resolvedNotificationLanguage), not test-local
      // copies of the notification texts.
      final settingsService = SettingsService();
      var current = await settingsService.getSettings();

      await settingsService.saveSettings(
          current.copyWith(notificationLanguage: 'uk', language: 'en'));
      current = await settingsService.getSettings();
      expect(current.resolvedNotificationLanguage, 'uk');

      await settingsService.saveSettings(
          current.copyWith(notificationLanguage: 'en', language: 'uk'));
      current = await settingsService.getSettings();
      expect(current.resolvedNotificationLanguage, 'en');

      // 'ui': the app language decides.
      await settingsService.saveSettings(
          current.copyWith(notificationLanguage: 'ui', language: 'en'));
      current = await settingsService.getSettings();
      expect(current.resolvedNotificationLanguage, 'en');
      await settingsService.saveSettings(
          current.copyWith(notificationLanguage: 'ui', language: 'uk'));
      current = await settingsService.getSettings();
      expect(current.resolvedNotificationLanguage, 'uk');
    });
  });

  group('KPI Schedule & Academic Tasks Disciplines Tests', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('KpiScheduleService distinct subjects only contains subjects from actual schedule', () async {
      final kpiService = KpiScheduleService();
      final subjects = await kpiService.getDistinctSubjects();

      // Must not contain unprompted algorithm disciplines
      for (final s in subjects) {
        expect(s.toLowerCase().contains('алгоритми'), isFalse,
            reason: 'Distinct subjects should not contain unprompted algorithms');
      }
    });

    test('SubjectTasksService purges nonexistent algorithms and supports custom subjects', () async {
      final tasksService = SubjectTasksService();

      // Add a task with custom subject from "Інше"
      final customTask = SubjectTask(
        id: 'task_custom_1',
        subjectName: 'Філософія',
        title: 'Есе про стоїцизм',
        dueDate: DateTime.now().add(const Duration(days: 3)),
        status: SubjectTaskStatus.notStarted,
        createdAt: DateTime.now(),
      );

      await tasksService.addTask(customTask);
      final all = await tasksService.getAllTasks();

      expect(all.any((t) => t.subjectName == 'Філософія'), isTrue);
      expect(all.any((t) => t.subjectName.toLowerCase().contains('алгоритми')), isFalse);
    });
  });
}
