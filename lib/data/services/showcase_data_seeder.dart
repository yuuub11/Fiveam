import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/localization/app_strings.dart';
import '../../core/utils/logical_date_helper.dart';
import '../../domain/models/planner_entities.dart';
import 'tasks_storage_service.dart';
import 'habits_storage_service.dart';
import 'subject_tasks_service.dart';
import 'settings_service.dart';
import '../../core/utils/error_log.dart';

class ShowcaseDataSeeder {
  /// Set after the first seed: a user who deleted everything (or cleared
  /// the group and goals) does not get the demo data back.
  static const _doneKey = 'showcase_seeded_v1';

  static Future<void> seedIfEmpty() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_doneKey) ?? false) return;
      await prefs.setBool(_doneKey, true);
      final today = LogicalDateHelper.currentLogicalDate();
      final todayStr = LogicalDateHelper.formatKey(today);

      // 1. Seed Settings (Group MA-62 so schedule & KPI tasks have context)
      final settingsService = SettingsService();
      var settings = await settingsService.getSettings();
      if (settings.groupCode.isEmpty) {
        settings = settings.copyWith(
          groupCode: 'МА-62',
          // The real KPI id of МА-62 (as in KpiScheduleService.builtInGroups).
          groupId: '6342',
          weeklyGoal:
              'Здати 3 лабораторні та закрити модуль з вищої математики',
          monthlyGoal: 'Успішно скласти сесію на відмінно без перескладань',
        );
        await settingsService.saveSettings(settings);
      }

      // 2. Seed Schedule Slots (План на день -> Розклад дня)
      final tasksStorage = TasksStorageService();
      if (tasksStorage.allSlots.isEmpty) {
        final slots = [
          ScheduleSlotItem(
            id: 'slot_showcase_1',
            logicalDate: todayStr,
            startTime: '08:30',
            endTime: '10:05',
            title: 'Вища математика (Лекція)',
            category: tr('Навчання', 'Study'),
            iconCodePoint: Icons.school.codePoint,
            colorHex: '#3B82F6',
            isDone: true,
            alarmEnabled: true,
            alarmId: 101,
          ),
          ScheduleSlotItem(
            id: 'slot_showcase_2',
            logicalDate: todayStr,
            startTime: '10:25',
            endTime: '12:00',
            title: 'Вища математика (Практика)',
            category: tr('Навчання', 'Study'),
            iconCodePoint: Icons.school.codePoint,
            colorHex: '#8B5CF6',
            isDone: false,
            alarmEnabled: true,
            alarmId: 102,
          ),
          ScheduleSlotItem(
            id: 'slot_showcase_3',
            logicalDate: todayStr,
            startTime: '14:00',
            endTime: '15:30',
            title: 'Deep Work: Підготовка до модуля',
            category: tr('Фокус', 'Focus'),
            iconCodePoint: Icons.bolt.codePoint,
            colorHex: '#10B981',
            isDone: false,
            alarmEnabled: false,
            alarmId: 0,
          ),
          ScheduleSlotItem(
            id: 'slot_showcase_4',
            logicalDate: todayStr,
            startTime: '18:00',
            endTime: '19:30',
            title: 'Тренування в залі / Кардіо',
            category: tr('Здоровʼя', 'Health'),
            iconCodePoint: Icons.fitness_center.codePoint,
            colorHex: '#F59E0B',
            isDone: false,
            alarmEnabled: true,
            alarmId: 104,
          ),
        ];

        for (final s in slots) {
          await tasksStorage.addScheduleSlot(s);
        }
      }

      // 3. Seed Daily Tasks (План на день -> Завдання дня)
      if (tasksStorage.allTasks.isEmpty) {
        final tasks = [
          TaskItem(
            id: 'task_showcase_1',
            title: 'Оформити звіт до Лабораторної №2 з АСД',
            description:
                'Покрити графіками складності O(N log N) та кодом на GitHub',
            deadline: today.add(const Duration(hours: 4)),
            durationMinutes: 45,
            isCompleted: false,
            logicalDate: todayStr,
            priority: PriorityLevel.high,
            category: tr('Навчання', 'Study'),
            alarmRequired: true,
            alarmId: 201,
            updatedAt: DateTime.now(),
          ),
          TaskItem(
            id: 'task_showcase_2',
            title: 'Повторити конспект: Ряди Тейлора та Фур\'є',
            description:
                'Переглянути формули та виписати типові приклади розкладу',
            deadline: today.add(const Duration(hours: 6)),
            durationMinutes: 30,
            isCompleted: true,
            completedAtDate: todayStr,
            logicalDate: todayStr,
            priority: PriorityLevel.medium,
            category: tr('Навчання', 'Study'),
            alarmRequired: false,
            updatedAt: DateTime.now(),
          ),
          TaskItem(
            id: 'task_showcase_3',
            title: 'Оновити резюме та портфоліо проектів на LinkedIn',
            description:
                'Додати Flutter Fiveam трекер та опис архітектури Clean Code',
            durationMinutes: 60,
            isCompleted: false,
            logicalDate: todayStr,
            priority: PriorityLevel.low,
            category: tr('Карʼєра', 'Career'),
            alarmRequired: false,
            updatedAt: DateTime.now(),
          ),
          TaskItem(
            id: 'task_showcase_4',
            title: 'Купити вітаміни та протеїновий шейк',
            durationMinutes: 20,
            isCompleted: true,
            completedAtDate: todayStr,
            logicalDate: todayStr,
            priority: PriorityLevel.low,
            category: tr('Особисте', 'Personal'),
            alarmRequired: false,
            updatedAt: DateTime.now(),
          ),
        ];

        for (final t in tasks) {
          await tasksStorage.addTask(t);
        }
      }

      // 4. Seed KPI Academic Tasks (КПІ -> Завдання дисциплін)
      final subjectTasksService = SubjectTasksService();
      final currentKpiTasks = await subjectTasksService.getAllTasks();
      if (currentKpiTasks.isEmpty) {
        final kpiTasks = [
          SubjectTask(
            id: 'kpi_task_1',
            subjectName: 'Вища математика',
            title: 'Практична робота: Матриці та інтеграли',
            description: 'Розв\'язати задачі №1-15 та підготувати звіт',
            dueDate: today.add(const Duration(days: 3)),
            status: SubjectTaskStatus.inProgress,
            createdAt: DateTime.now().subtract(const Duration(days: 2)),
          ),
          SubjectTask(
            id: 'kpi_task_2',
            subjectName: 'Вища математика',
            title:
                'Розрахунково-графічна робота (РГР) — Диференціальні рівняння',
            description:
                'Розв\'язати 15 варіантів та підготувати рукописний звіт',
            dueDate: today.add(const Duration(days: 6)),
            status: SubjectTaskStatus.notStarted,
            createdAt: DateTime.now().subtract(const Duration(days: 1)),
          ),
          SubjectTask(
            id: 'kpi_task_3',
            subjectName: 'Комп\'ютерна схемотехніка',
            title: 'Моделювання 4-бітного АЛП у Logisim',
            description: 'Захист схеми викладачу на наступній практиці',
            dueDate: today.subtract(const Duration(days: 1)),
            status: SubjectTaskStatus.completed,
            createdAt: DateTime.now().subtract(const Duration(days: 5)),
          ),
        ];

        for (final kt in kpiTasks) {
          await subjectTasksService.addTask(kt);
        }
      }

      // 5. Seed Habits (Трекер звичок)
      final habitsStorage = HabitsStorageService();
      final activeHabits = habitsStorage.activeHabits;
      if (activeHabits.isEmpty) {
        final pack = HabitsStorageService.getPresetPack('kpi_student');
        if (pack.isNotEmpty) {
          await habitsStorage.saveAllHabits(pack);
          // Mark first habit done today for rich UI representation
          if (pack.isNotEmpty) {
            await habitsStorage.toggleHabitCompletion(pack[0].id);
          }
        }
      }
    } catch (e) {
      ErrorLog.note('SHOWCASE SEED', e);
    }
  }
}
