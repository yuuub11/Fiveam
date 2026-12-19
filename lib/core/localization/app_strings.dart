import '../../data/services/ui_prefs_service.dart';
import '../../data/services/settings_service.dart';
import 'date_names.dart';

/// Fast top-level bilingual selector reading cached language ('uk' or 'en').
/// Zero async overhead; safe inside any Widget.build() or model helper.
String tr(String uk, String en) {
  return SettingsService().cachedSettings.language == 'en' ? en : uk;
}

/// Ukrainian word for "days" after [n]: 1, 21 день; 2-4, 22-24 дні;
/// 0, 5-20, 25-30 днів (11-14 are always днів).
String ukDaysWord(int n) => ukPlural(n, 'день', 'дні', 'днів');

/// The Ukrainian word form after [n]: [one] for 1, 21, 31…; [few] for
/// 2-4, 22-24…; [many] for 0, 5-20, 25-30… (11-14 always take [many]).
String ukPlural(int n, String one, String few, String many) {
  final a = n.abs(), last = a % 10, last2 = a % 100;
  if (last == 1 && last2 != 11) return one;
  if (last >= 2 && last <= 4 && (last2 < 12 || last2 > 14)) return few;
  return many;
}

/// The English word form after [n]: [one] for 1, else [other].
String enPlural(int n, String one, String other) => n.abs() == 1 ? one : other;

/// "[n] днів" / "[n] days" with the right word form.
String daysCount(int n) =>
    tr('$n ${ukDaysWord(n)}', '$n ${n.abs() == 1 ? 'day' : 'days'}');

/// Centralized bilingual string catalog and formatters across all screens.
class AppStrings {
  AppStrings._();

  static bool get isEn => SettingsService().cachedSettings.language == 'en';

  // ── Common / Shared Actions ──────────────────────────────────────────────
  static String get settings => tr('Налаштування', 'Settings');
  static String get cancel => tr('Скасувати', 'Cancel');
  static String get save => tr('Зберегти', 'Save');
  static String get delete => tr('Видалити', 'Delete');
  static String get done => tr('Готово', 'Done');
  static String get add => tr('Додати', 'Add');

  static List<String> get weekdaysShort =>
      isEn ? DateNames.enWeekdays : DateNames.ukWeekdays;

  static List<String> get kpiDaysUpper => isEn
      ? const ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT']
      : const ['ПН', 'ВТ', 'СР', 'ЧТ', 'ПТ', 'СБ'];

  static String formatDuration(int hours, int mins) {
    if (hours > 0 && mins > 0) {
      return tr('$hours год $mins хв', '${hours}h ${mins}m');
    }
    if (hours > 0) return tr('$hours год', '${hours}h');
    return tr('$mins хв', '${mins}m');
  }

  static String shortMonth(int month) =>
      month >= 1 && month <= 12 ? DateNames.monthShort(month) : '';

  // ── main.dart (Navigation & Voice Apply Summary) ─────────────────────────
  static String get navPlan => tr('План', 'Plan');
  /// The user can rename this tab (Settings → Personalization → Tabs).
  static String get navKpi => UiPrefsService().kpiTabName.isNotEmpty
      ? UiPrefsService().kpiTabName
      : tr('КПІ', 'KPI');
  static String get navHabits => tr('Звички', 'Habits');
  static String get navDeepWork => 'Deep Work';
  static String get navAnalytics => tr('Аналітика', 'Analytics');

  static String get dayScheduleTab => tr('Розклад дня', 'Day Schedule');
  static String get tasksTab => tr('Завдання', 'Tasks');
  static String get weeklyGoalDialogTitle => tr('Ціль тижня', 'Weekly Goal');
  static String get weeklyGoalDialogDesc => tr(
        'Вкажіть головну стратегічну ціль на поточний навчальний тиждень:',
        'Set your main strategic goal for the current study week:',
      );
  static String get monthlyGoalDialogTitle => tr('Ціль місяця', 'Monthly Goal');
  static String get monthlyGoalDialogDesc => tr(
        'Вкажіть стратегічну ціль, яку необхідно закрити протягом цього місяця:',
        'Set the strategic goal you want to accomplish this month:',
      );
  static String get emptyScheduleTitle =>
      tr('Розклад дня порожній', 'Day schedule is empty');
  static String get emptyScheduleSubtitle => tr(
        'Додайте пари, лекції або заплановані справи за часом',
        'Add classes, lectures, or time-blocked events',
      );
  static String get emptyTasksTitle => tr('Завдань ще немає', 'No tasks yet');
  static String get emptyTasksSubtitle => tr(
        'Створіть справи на сьогодні або на тиждень з високим, середнім чи звичайним пріоритетом',
        'Create daily or weekly tasks with high, medium, or normal priority',
      );
  static String get searchTasksHint =>
      tr('Пошук завдань...', 'Search tasks...');

  static String get subjectTasksTab => tr('Завдання', 'Tasks');
  static String get sessionTab => tr('Сесія', 'Session');
  static String get noClassesToday =>
      tr('У цей день пар немає', 'No classes on this day');
  static String get freeDayOrSelfStudy =>
      tr('Вільний день або самостійна робота', 'Free day or self-study');

  // ── HabitsScreen ─────────────────────────────────────────────────────────
  static String get habitsTitle => tr('Звички', 'Habits');

  static String get startSession => tr('Почати сесію', 'Start session');
  static String get emergencyExit => tr('Екстрений вихід', 'Emergency Exit');


  static String get windowGroup =>
      tr('Група та розклад КПІ', 'KPI group & schedule');
  static String get windowZoom => tr('Zoom-посилання', 'Zoom links');
  static String get windowSync => tr('Синхронізація', 'Sync');
  static String get windowAlarms => tr('Сповіщення', 'Notifications');
  static String get windowBarriers =>
      tr('Дозволи Android', 'Android permissions');
  static String get windowTime => tr('Логічна доба', 'Logical day');
  static String get windowTheme => tr('Персоналізація', 'Personalization');
  static String get windowLanguage => tr('Мова', 'Language');
  static String get windowAi => tr('Штучний інтелект', 'AI Assistant');
  static String get windowBackup => tr('Резервна копія', 'Backup');
  static String get windowArchivedHabits =>
      tr('Архів звичок', 'Archived Habits');

  // ── VoiceCommandSheet & ThemePickerPanel ─────────────────────────────────
  static String get quickAddTitle => tr('Швидке додавання', 'Quick Add');
  static String get sendTextToAi =>
      tr('Надіслати текст в ШІ', 'Send text to AI');
  static String get reviewAndEdit => tr(
      'Перевірте та відредагуйте перед збереженням',
      'Review & edit before saving');
  static String get refiningWithAi =>
      tr('Уточнення ШІ...', 'Refining with AI...');
  static String get refineWithAi => tr('Точніше через ШІ', 'Refine with AI');
  static String get addToDailyPlan =>
      tr('Додати в план на день', 'Add to Daily Plan');
  static String get addToTasks => tr('Додати в завдання', 'Add to Tasks');
  static String get saveAll => tr('Зберегти все', 'Save all');

  // ── Additional Screen Getters ────────────────────────────────────────────
  static String get minutesShort => tr('хв', 'min');
  static String get streakLabel => tr('серія', 'streak');

  static String get screenLockedNotice => tr(
        'Екран заблоковано до кінця таймера. Повертайтеся до роботи.',
        'Screen locked until timer ends. Stay focused on your work.',
      );
  static String get fineTune => tr('Точне налаштування', 'Fine-tune');

  static String get activeTab => tr('Активні', 'Active');
  static String get completedTab => tr('Виконані', 'Completed');
}
