import '../../core/utils/logical_date_helper.dart';
import 'fast_ukrainian_voice_parser.dart';
import 'parsed_voice_item.dart';

/// Voice input rules agreed with the user (2026-11-23).
/// Type: a clock time -> scheduled_event; no time -> task; repetition or
/// "звичка" -> habit; KPI subject with lab / homework -> kpi_task.
/// Dates:
/// 1. None -> today (logical day).
/// 2. One at the start ("все це на завтра") applies to all items.
/// 3. One next to an item applies to it only and wins.
/// 4. A weekday -> the nearest one, today included.
/// 5. "до 25-го", "за тиждень" -> a deadline in "General".
/// 6. A time already past today -> tomorrow.
/// 7. Repetition -> a habit; with a time -> a reminder.
/// The model applies 2-5; [normalize] enforces what code can check.
class VoiceRules {
  VoiceRules._();

  // Word endings use [а-я…]* because `\w` in Dart patterns is ASCII-only.
  static final RegExp _repeat = RegExp(
    r'(звичк|\bhabits?\b|'
    r'кож(ен|н[а-яіїєґʼ’]*)\s+(день|дня|ранку|ранок|вечора|вечір|тижня|будн[а-яіїєґʼ’]*)|'
    r'щодня|щоденно|щоранку|щовечора|щотижня|'
    r'по\s+будн[а-яіїєґʼ’]*|по\s+вихідн[а-яіїєґʼ’]*|'
    r'\d+\s*(раз|рази|разів)\s+на\s+тиждень|'
    r'\bevery\s+(day|morning|evening|week)\b|\bdaily\b|\bon\s+weekdays\b|'
    r'\d+\s*times?\s+a\s+week)',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _today =
      RegExp(r'(сьогодні|\btoday\b|\btonight\b)', caseSensitive: false, unicode: true);

  /// True when the text asks for a habit: the word "звичка" or a repetition.
  static bool hasRepeatIntent(String text) => _repeat.hasMatch(text);

  /// Weekdays (1 = Mon .. 7 = Sun) and times per week said in [text].
  /// Default: every day.
  static ({List<int> days, int timesPerWeek}) habitSchedule(String text) {
    final t = text.toLowerCase();
    // "щотижня", "раз на тиждень": once a week (it became a daily habit).
    if (_onceWeekly.hasMatch(t) && !_timesPerWeek.hasMatch(t)) {
      return (days: const [1, 2, 3, 4, 5, 6, 7], timesPerWeek: 1);
    }
    if (_weekdays.hasMatch(t)) {
      return (days: const [1, 2, 3, 4, 5], timesPerWeek: 5);
    }
    if (_weekends.hasMatch(t)) {
      return (days: const [6, 7], timesPerWeek: 2);
    }
    final n = _timesPerWeek.firstMatch(t);
    if (n != null) {
      final k = (FastUkrainianVoiceParser.smallNumber(n.group(1)) ?? 7)
          .clamp(1, 7);
      return (days: const [1, 2, 3, 4, 5, 6, 7], timesPerWeek: k);
    }
    return (days: const [1, 2, 3, 4, 5, 6, 7], timesPerWeek: 7);
  }

  // Built once (they were made on every call).
  static final _weekdays = RegExp(
      r'(по\s+будн|on\s+weekdays|every\s+weekday|кож(ен|н[а-яіїєґʼ’]*)\s+будн)',
      unicode: true);
  static final _weekends =
      RegExp(r'(по\s+вихідн|on\s+weekends)', unicode: true);
  static final _timesPerWeek = RegExp(
      r"(\d+|один|одну|два|дві|три|чотири|п[\x27’ʼ]?ять|шість|сім|one|two|three|four|five|six|seven)\s*(раз|рази|разів|times?)\s+(на|a)\s+(тиждень|week)",
      unicode: true);

  /// Once a week, with no number.
  static final _onceWeekly = RegExp(
      r'(щотижня|щотижнево|кожного\s+тижня|кожен\s+тиждень|раз\s+на\s+тиждень|every\s+week|once\s+a\s+week|\bweekly\b)',
      unicode: true);

  /// True when [text] says how often (days or times a week).
  static bool _saysSchedule(String t) =>
      _onceWeekly.hasMatch(t) ||
      _weekdays.hasMatch(t) ||
      _weekends.hasMatch(t) ||
      _timesPerWeek.hasMatch(t);

  /// The last day a plain task may have: 7 days from today (the offline
  /// parser's rule; the AI path did not apply it).
  static bool beyondWindow(GeminiParsedItem item, {DateTime? now}) {
    if (item.type != 'task' || item.deadline != null) return false;
    final today = LogicalDateHelper.getLogicalDate(now ?? LogicalDateHelper.clock());
    final last = LogicalDateHelper.formatKey(LogicalDateHelper.addDays(today, 7));
    return item.logicalDate.compareTo(last) > 0;
  }
  static final _severalActions = RegExp(
      r"(,|;|потім|then|(?<![а-яіїєґa-z'ʼ])(і|та|and)(?![а-яіїєґa-z'ʼ]))",
      unicode: true);

  static DateTime _plusDay(DateTime t) =>
      DateTime(t.year, t.month, t.day + 1, t.hour, t.minute);

  /// Enforces rules 1, 5, 6 and 7 on one parsed item.
  static GeminiParsedItem normalize(
    GeminiParsedItem item, {
    required String transcript,
    DateTime? now,
  }) {
    final at = now ?? LogicalDateHelper.clock();
    final today = LogicalDateHelper.getLogicalDate(at);
    final todayKey = LogicalDateHelper.formatKey(today);

    // Rule 7: repetition -> habit (the guard may have demoted it).
    if (item.type != 'habit' &&
        item.type != 'kpi_task' &&
        item.deadline == null &&
        hasRepeatIntent('${item.title} $transcript') &&
        _itemRepeats(item, transcript)) {
      item = item.copyWith(type: 'habit');
    }
    if (item.type == 'habit') {
      // How often, from the item's own words (or the whole text when it is
      // the only action): "щотижня" -> once a week, "по буднях" -> Mon-Fri.
      final whole = hasSeveralActions(transcript) ? '' : transcript;
      final text = '${item.title} $whole'.toLowerCase();
      if (!_saysSchedule(text)) return item;
      final s = habitSchedule(text);
      final once = _onceWeekly.hasMatch(text) && !_timesPerWeek.hasMatch(text);
      return item.copyWith(
        repeatDays: (item.repeatDays == null || item.repeatDays!.isEmpty)
            ? s.days
            : item.repeatDays,
        // The AI often says 7 for "щотижня".
        timesPerWeek: item.timesPerWeek == null || (once && item.timesPerWeek == 7)
            ? s.timesPerWeek
            : item.timesPerWeek,
      );
    }

    // Rule 6 + the day of a timed item comes from its time.
    final time = item.scheduledTime;
    if (time != null && item.type != 'kpi_task') {
      var t = time;
      if (LogicalDateHelper.formatKey(LogicalDateHelper.getLogicalDate(t)) ==
              todayKey &&
          t.isBefore(at) &&
          !_today.hasMatch(transcript)) {
        t = _plusDay(t);
      }
      return item.copyWith(
        scheduledTime: t,
        logicalDate:
            LogicalDateHelper.formatKey(LogicalDateHelper.getLogicalDate(t)),
      );
    }

    if (item.type == 'task') {
      final d = item.deadline;
      if (d != null) {
        // Rule 5: a deadline task lives in "General" from today; a bare
        // date means the end of that day.
        final due = (d.hour == 0 && d.minute == 0)
            ? DateTime(d.year, d.month, d.day, 23, 59)
            : d;
        return item.copyWith(deadline: due, logicalDate: todayKey);
      }
      // Rule 1: no date or a date in the past -> today.
      final day = LogicalDateHelper.parseStrict(item.logicalDate);
      if (day == null || day.isBefore(today)) {
        return item.copyWith(logicalDate: todayKey);
      }
    }
    return item;
  }

  /// With one item the repetition is about it; with several, only when the
  /// item title itself carries the repetition words.
  static bool _itemRepeats(GeminiParsedItem item, String transcript) {
    if (hasRepeatIntent(item.title)) return true;
    // The transcript holds a repetition and the item is its only action.
    return !hasSeveralActions(transcript);
  }

  /// True when the text joins actions: a comma, "і/та/and", "потім".
  /// Word edges by letters: `\b` in Dart sees only ASCII letters.
  static bool hasSeveralActions(String text) =>
      _severalActions.hasMatch(text.toLowerCase());

  /// Rules text for the model prompts (Ukrainian; dates filled in).
  static String promptRules({DateTime? now}) {
    final at = now ?? LogicalDateHelper.clock();
    final today = LogicalDateHelper.getLogicalDate(at);
    const wd = ['', 'понеділок', 'вівторок', 'середа', 'четвер', 'пʼятниця', 'субота', 'неділя'];
    final week = [
      for (var i = 0; i < 8; i++)
        () {
          final d = LogicalDateHelper.addDays(today, i);
          return '${LogicalDateHelper.formatKey(d)} (${wd[d.weekday]}${i == 0 ? ', сьогодні' : i == 1 ? ', завтра' : ''})';
        }()
    ].join('; ');
    return '''
ПРАВИЛА ТИПУ ТА ДАТИ (обовʼязкові):
A. Є конкретний час ("о 15:00", "з 10 до 11") -> "scheduled_event" з "scheduled_time".
B. Часу немає -> "task".
C. Повторення ("кожен день", "щодня", "щоранку", "по буднях", "3 рази на тиждень", "every day") або слово "звичка" -> "habit".
   Для "habit" заповни "repeat_days" (1=Пн..7=Нд) і "times_per_week"; час повторення (якщо сказано) -> "scheduled_time" як нагадування.
D. Назва дисципліни КПІ + "лаба", "ДЗ", "здати" -> "kpi_task" з "subject_name".
E. Дату не названо -> сьогодні.
F. Загальна дата на початку ("все це на завтра", "на понеділок") діє на ВСІ пункти.
G. Дата біля окремого пункту діє ТІЛЬКИ на нього і має перевагу над загальною.
H. "завтра" = наступна логічна дата; "післязавтра" = +2 дні; день тижня = найближчий такий день (сьогодні, якщо сьогодні цей день).
I. "до 25-го", "до кінця тижня", "за тиждень", "до пʼятниці" -> це ДЕДЛАЙН: "type": "task" (або "kpi_task"), "deadline": "YYYY-MM-DDT23:59:00", "scheduled_time": null. Якщо число вже минуло цього місяця -> наступний місяць.
J. Час без дати, який сьогодні вже минув -> завтра.
K. "logical_date" кожного пункту = його дата (YYYY-MM-DD) за правилами E-H, НЕ завжди сьогодні.
M. ПОВНОТА: кожна окрема дія = окремий пункт. Перед відповіддю порахуй усі дії в тексті й поверни РІВНО стільки пунктів — не пропускай жодної, особливо в кінці довгого тексту. Сумнів у числі ("2 або 3 рази") -> обери те, на чому користувач зупинився.
N. ЗВИЧКА З ДАТОЮ СТАРТУ ("з завтрашнього дня", "з того дня", "починаємо сьогодні"): "logical_date" звички = дата старту.
O. ДИСЦИПЛІНА КПІ ("subject_name"): тільки предмет, названий для ЦЬОГО пункту ("лаба з програмування" -> "Програмування"). Не бери предмет з іншого речення. Не назвали предмет -> null.
L. ОПИС ("description"): деталі пункту, які не є назвою, датою чи часом — "з описом ...", "нотатка ...", сторінки ("на сторінці 45", "с. 12-14"), номери задач/вправ ("номери 3, 5, 7"), параграфи, теми, що взяти з собою. Назва лишається короткою ("Контрольна з математики"), а деталі йдуть у "description" ("Сторінки 45-47, номери 3, 5, 7"). Немає деталей -> "description": null.
Дні найближчого тижня: $week.
''';
  }
}
