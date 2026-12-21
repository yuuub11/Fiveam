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
  static const _ukDay =
      r"(?:понеділ|вівтор|серед|четвер|п[ʼ’\x27]?ятниц|субот|неділ)[а-яіїєґ]*";
  static const _enDay =
      r'(?:monday|tuesday|wednesday|thursday|friday|saturday|sunday)s?';

  /// "кожен вівторок і четвер", "щосереди", "по суботах", "every Monday".
  static const _dayList =
      r'(?:кож(?:ен|н[а-яіїєґʼ’]*)\s+|по\s+(?=[а-яіїєґʼ’\x27]+х(?![а-яіїєґ]))|(?<![а-яіїєґ])що)'
      '$_ukDay'
      r'(?:(?:\s*,\s*|\s+(?:і|й|та)\s+)(?:кож[а-яіїєґ]*\s+|(?:у|в)\s+)?'
      '$_ukDay)*'
      r'|\bevery\s+'
      '$_enDay'
      r'\b(?:(?:\s*,\s*|\s+and\s+)'
      '$_enDay'
      r'\b)*';
  static final _dayListRe =
      RegExp('(?:$_dayList)', caseSensitive: false, unicode: true);
  static final _oneDay =
      RegExp('$_ukDay|$_enDay', caseSensitive: false, unicode: true);

  static final RegExp _repeat = RegExp(
    r'(звичк|\bhabits?\b|'
    r'кож(ен|н[а-яіїєґʼ’]*)\s+(день|дня|ранку|ранок|вечора|вечір|тижня|будн[а-яіїєґʼ’]*)|'
    '$_dayList|'
    r'щодня|щоденно|щоранку|щовечора|щотижня|'
    r'по\s+будн[а-яіїєґʼ’]*|по\s+вихідн[а-яіїєґʼ’]*|'
    r'(\d+|один|одну|два|дві|три|чотири|п[\x27’ʼ]?ять|шість|сім)\s*(рази?|разів)\s+на\s+тиждень|'
    r'(двічі|тричі|раз)\s+на\s+тиждень|'
    r'\bevery\s+(day|morning|evening|week|weekday)\b|\bdaily\b|\bon\s+weekdays\b|'
    r'(\d+|two|three|four|five|six)\s*times?\s+a\s+week|\b(once|twice)\s+a\s+week)',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _today =
      RegExp(r'(сьогодні|\btoday\b|\btonight\b)', caseSensitive: false, unicode: true);

  /// True when the text asks for a habit: the word "звичка" or a repetition.
  static bool hasRepeatIntent(String text) =>
      _repeat.hasMatch(FastUkrainianVoiceParser.canonical(text));

  /// The schedule said in [text], or null when none is said.
  static ({List<int> days, int timesPerWeek})? saidSchedule(String text) {
    final t = FastUkrainianVoiceParser.canonical(text).toLowerCase();
    return _saysSchedule(t) ? habitSchedule(t) : null;
  }

  /// [text] without repetition words; "звичка" stays (the title code drops it).
  static String withoutRepeat(String text) => text.replaceAllMapped(
        _repeat,
        (m) => m[0]!.toLowerCase().startsWith('звичк') ? m[0]! : ' ',
      );

  /// Weekdays (1 = Mon .. 7 = Sun) and times per week said in [text].
  /// Default: every day.
  static ({List<int> days, int timesPerWeek}) habitSchedule(String text) {
    final t = FastUkrainianVoiceParser.canonical(text).toLowerCase();
    final list = _dayListRe.firstMatch(t);
    if (list != null) {
      final days = {
        for (final d in _oneDay.allMatches(list[0]!))
          ?FastUkrainianVoiceParser.weekdayIn(d[0]!),
      }.toList()
        ..sort();
      if (days.isNotEmpty) return (days: days, timesPerWeek: days.length);
    }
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
      final word = n.group(3);
      final k = (word != null
              ? (word == 'тричі' ? 3 : word == 'once' ? 1 : 2)
              : FastUkrainianVoiceParser.smallNumber(n.group(1)) ?? 7)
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
      r"(?:(\d+|один|одну|два|дві|три|чотири|п[\x27’ʼ]?ять|шість|сім|one|two|three|four|five|six|seven)\s*(раз|рази|разів|times?)|(двічі|тричі|once|twice))\s+(на|a)\s+(тиждень|week)",
      unicode: true);

  /// Once a week, with no number.
  static final _onceWeekly = RegExp(
      r'(щотижня|щотижнево|кожного\s+тижня|кожен\s+тиждень|раз\s+на\s+тиждень|every\s+week(?!day)|once\s+a\s+week|\bweekly\b)',
      unicode: true);

  /// True when [text] says how often (days or times a week).
  static bool _saysSchedule(String t) =>
      _dayListRe.hasMatch(t) ||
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
      // "и", "потом": Russian speech (it lost the second item).
      r"(,|;|потім|потом|then|(?<![а-яіїєґыэъa-z'ʼ])(і|та|и|and)(?![а-яіїєґыэъa-z'ʼ]))",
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
        // Today's weekday said ("в понеділок" on Monday): next week.
        t = FastUkrainianVoiceParser.weekdayIn(transcript) == today.weekday
            ? DateTime(t.year, t.month, t.day + 7, t.hour, t.minute)
            : _plusDay(t);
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
  /// Items as the review sheet shows them: no category (the user picks it;
  /// user's rule 2026-12-21), timed items are plan items with a reminder.
  static List<GeminiParsedItem> forReview(List<GeminiParsedItem> items) => [
        for (final i in items)
          i.type == 'scheduled_event' || i.type == 'calendar_event'
              ? i.copyWith(
                  type: 'scheduled_event', alarmRequired: true, category: '')
              : i.copyWith(category: ''),
      ];

  /// The short strict rules of the AI prompt. The answer shape is fixed by
  /// the JSON schema ([VoiceSchema]); code checks the rest ([normalize]).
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
    final hh = at.hour.toString().padLeft(2, '0');
    final mm = at.minute.toString().padLeft(2, '0');
    return '''
Зараз $hh:$mm. Доба починається о 05:00. Дні: $week.
ПРАВИЛА (виконуй точно):
1. Пункти. Дія зі своїм часом або своїм дієсловом — окремий пункт. Перелік речей при одній дії — один пункт ("купити хліб, молоко і яйця" = 1). Немає дії (привітання, питання, шум) -> "items": []. Нічого не додавай від себе.
2. type — перше, що підходить:
а) "до пʼятниці", "до 25-го", "до кінця тижня/місяця" -> deadline; type "kpi_task" для навчання з пункту в), інакше "task";
б) повторення ("щодня", "кожен понеділок", "по буднях", "3 рази на тиждень", "every day") або слово "звичка" -> "habit";
в) лаба, ДЗ, МКР, курсова -> "kpi_task", subject_name = предмет або null;
г) названа година -> "scheduled_event"; "зранку", "ввечері" без години — не час;
д) інакше -> "task".
3. Час — 24 години. Година 1–8 без "ранку"/"am" = 13–20 ("о 8" = 20:00, "о 7 ранку" = 07:00). Кожен пункт бере лише свій час, сусідній не копіюй.
4. Дата. Не сказано -> сьогодні. Дата на початку фрази діє на всі пункти, біля пункту — тільки на нього. День тижня -> найближчий; сьогоднішній — сьогодні, якщо час ще не минув, інакше через 7 днів. Час без дати, що вже минув, -> завтра.
5. scheduled_time = logical_date + час ("YYYY-MM-DDTHH:mm:00") або null. deadline = "YYYY-MM-DDT23:59:00" або null; з deadline scheduled_time = null. duration_minutes — лише сказана тривалість.
6. habit: repeat_days (1=Пн..7=Нд), times_per_week; "з завтра" -> logical_date завтра, інакше сьогодні.
7. title: дія з великої літери, до 5 слів, без часу, дати, "додай", "треба", "нагадай". Перелік речей пиши повністю. Інші деталі -> description, інакше null.
8. Не впевнений у полі -> null. Не вгадуй дату, час чи предмет.
ПРИКЛАДИ:
"завтра о 15 зал і о 18 книга" -> 2 scheduled_event на завтра: 15:00, 18:00.
"купити хліб, молоко і яйця" -> 1 task.
"щодня пити воду" -> habit "Пити воду".
"здати ДЗ з математики до пʼятниці" -> kpi_task, deadline у пʼятницю.
"о 8 зустріч" -> scheduled_event 20:00.
"завтра о 9 пара, ввечері кіно" -> scheduled_event 09:00 і task на завтра.
"як справи?" -> [].
''';
  }
}
