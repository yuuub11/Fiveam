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
      r"(?:понеділ|вівтор|серед|четвер|п[ʼ’\x27]?ятниц|субот(?!ник)|неділ)[а-яіїєґ]*";
  static const _enDay =
      r'(?:monday|tuesday|wednesday|thursday|friday|saturday|sunday)s?';

  /// "кожен вівторок і четвер", "щосереди", "по суботах", "every Monday".
  static const _dayList =
      r'(?:кож(?:ен|н[а-яіїєґʼ’]*)\s+|по\s+(?=[а-яіїєґʼ’\x27]+х(?![а-яіїєґ]))|(?<![а-яіїєґ])що)'
      '$_ukDay'
      r'(?:(?:\s*,\s*|\s+)(?:(?:і|й|та|и)\s+)?(?:кож[а-яіїєґ]*\s+|(?:у|в)\s+|що)?'
      '$_ukDay)*'
      r'|\b(?:every\s+|on\s+(?=[a-z]+s\b))'
      '$_enDay'
      r'\b(?:(?:\s*,\s*|\s+and\s+)'
      '$_enDay'
      r'\b)*';
  static final _dayListRe =
      RegExp('(?:$_dayList|$_bareDays)', caseSensitive: false, unicode: true);
  static const _gap = r'[а-яіїєґʼ’\x27]*(?:\s*,\s*|\s+)';
  static const _nextDays =
      'понеділ$_gapвівтор|вівтор$_gapсеред|серед$_gapчетвер|четвер$_gapп.?ятн|п.?ятн$_gapсубот|субот$_gapнеділ';

  /// "тренування понеділок середа п'ятниця": a schedule, so a habit.
  static const _bareDays = // three days in a row are single events
      r'(?:(?<!(?:^|[^а-яіїєґ])(?:у|в|на|до|з|від)\s+)(?<![а-яіїєґ])|'
      '(?<![а-яіїєґ])(?:у|в)\\s+(?!$_nextDays))'
      '$_ukDay'
      r'(?:\s*,\s*|\s+)'
      '$_ukDay'
      r'(?:\s*,\s*|\s+)(?:(?:і|й|та)\s+)?'
      '$_ukDay';
  static final _oneDay =
      RegExp('$_ukDay|$_enDay', caseSensitive: false, unicode: true);

  static final RegExp _repeat = RegExp(
    r'(звичк|\bhabits?\b|'
    r'кож(ен|н[а-яіїєґʼ’]*)\s+(день|дня|ранку|ранок|вечора|вечір|тижня|будн[а-яіїєґʼ’]*(?:\s+(?:день|дня|дні))?)|'
    '$_dayList|$_bareDays|'
    r'кож[а-яіїєґ]*\s+вихідн[а-яіїєґʼ’]*|\bevery\s+weekend\b|'
    r'кож[а-яіїєґ]*\s+(?:два|2)\s+дні|через\s+день|every\s+(?:other|second)\s+day|'
    r'(?:двічі|тричі|раз|\d+\s+рази?)\s+(?:на|в)\s+день|(?:once|twice)\s+a\s+day|'
    r'щодня|щоденно|щоранку|щовечора|щотижня|'
    r'(?:по|в|у)\s+будн[а-яіїєґʼ’]*|по\s+вихідн[а-яіїєґʼ’]*|'
    r'(\d+|один|одну|два|дві|три|чотири|п[\x27’ʼ]?ять|шість|сім)\s*(рази?|разів)\s+на\s+тиждень|'
    r'(двічі|тричі|раз)\s+на\s+тиждень|'
    r'\bevery\s+(day|morning|evening|night|week|weekday)\b|\bdaily\b|\bon\s+weekdays\b|'
    r'(\d+|two|three|four|five|six)\s*times?\s+a\s+week|\b(once|twice)\s+a\s+week)',
    caseSensitive: false,
    unicode: true,
  );

  /// "крім неділі".
  static final _except = RegExp(
      r'(?:крім|окрім|except)\s+(?:'
      '$_ukDay|$_enDay'
      r'|вихідн[а-яіїєґ]*)(?:\s*(?:,|і|й|та|and)\s*(?:'
      '$_ukDay|$_enDay))*',
      caseSensitive: false,
      unicode: true);

  static final RegExp _today =
      RegExp(r'(сьогодні|\btoday\b|\btonight\b)', caseSensitive: false, unicode: true);

  /// True when the text asks for a habit: the word "звичка" or a repetition.
  static bool hasRepeatIntent(String text) =>
      _repeatHint.hasMatch(text) &&
      _repeat.hasMatch(FastUkrainianVoiceParser.canonical(text));

  /// A part of every phrase in [_repeat]: a cheap first check.
  static final _repeatHint = RegExp(
      r'звичк|habit|кож|кажд|що(?:дн|ден|ран|веч|тиж|пон|вів|сер|чет|п|суб|нед)|по\s|тиж|недел|'
      r'день|будн|ежедн|every|daily|weekday|week|days\b|a\s+day|понед|понеділ|вівтор|втор|серед|сред|четвер|'
      r'ятниц|субот|суббот|неділ|воскр',
      caseSensitive: false);

  /// The schedule said in [text], or null when none is said.
  static ({List<int> days, int timesPerWeek})? saidSchedule(String text) {
    final t = FastUkrainianVoiceParser.canonical(text).toLowerCase();
    return _saysSchedule(t) ? habitSchedule(t) : null;
  }

  /// The repetition words [text] starts with ("щодня"), or null.
  static String? leadingRepeat(String text) {
    final m = _repeat.firstMatch(text);
    if (m == null || m[0]!.toLowerCase().startsWith('звичк')) return null;
    final before = text.substring(0, m.start).trim();
    return before.isEmpty || _openers.hasMatch(before) ? m[0] : null;
  }

  /// Every repetition said in [text].
  static Iterable<RegExpMatch> repeats(String text) =>
      _repeatHint.hasMatch(text)
          ? _repeat.allMatches(text).where((m) => !m[0]!.toLowerCase().startsWith('звичк'))
          : const [];

  static final _openers = RegExp(
    r'^(?:(?:хочу|мені|я|треба|потрібно|надо|мне|і|а|ну|додай|звичку)\s*)+$',
    caseSensitive: false,
    unicode: true,
  );

  /// [text] without repetition words; "звичка" stays (the title code drops it).
  static String withoutRepeat(String text) =>
      text.replaceAll(_except, ' ').replaceAllMapped(
        _repeat,
        (m) => m[0]!.toLowerCase().startsWith('звичк') ? m[0]! : ' ',
      );

  /// Weekdays (1 = Mon .. 7 = Sun) and times per week said in [text].
  /// Default: every day.
  static ({List<int> days, int timesPerWeek}) habitSchedule(String text) {
    final t = FastUkrainianVoiceParser.canonical(text).toLowerCase();
    final except = _except.firstMatch(t);
    if (except != null) {
      final off = except[0]!.contains('вихідн')
          ? {6, 7}
          : {
              for (final d in _oneDay.allMatches(except[0]!))
                ?FastUkrainianVoiceParser.weekdayIn(d[0]!.replaceFirst(_plural, '')),
            };
      final days = [for (var d = 1; d <= 7; d++) if (!off.contains(d)) d];
      if (days.isNotEmpty) return (days: days, timesPerWeek: days.length);
    }
    final list = _dayListRe.firstMatch(t);
    if (list != null) {
      final days = {
        for (final d in _oneDay.allMatches(list[0]!))
          ?FastUkrainianVoiceParser.weekdayIn(d[0]!.replaceFirst(_plural, '')),
      }.toList()
        ..sort();
      if (days.isNotEmpty) return (days: days, timesPerWeek: days.length);
    }
    // "щотижня", "раз на тиждень": once a week (it became a daily habit).
    if (_onceWeekly.hasMatch(t) && !_timesPerWeek.hasMatch(t)) {
      // "щотижня в неділю": that day.
      final day = _oneDay.firstMatch(t);
      final n = day == null
          ? null
          : FastUkrainianVoiceParser.weekdayIn(
              day[0]!.replaceFirst(_plural, ''));
      if (n != null) return (days: [n], timesPerWeek: 1);
      return (days: const [1, 2, 3, 4, 5, 6, 7], timesPerWeek: 1);
    }
    if (_everyOtherDay.hasMatch(t)) {
      return (days: const [1, 2, 3, 4, 5, 6, 7], timesPerWeek: 4);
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

  /// "Mondays" -> "Monday".
  static final _plural = RegExp(r'(?<=day)s$');

  static final _everyOtherDay = RegExp(
      r'(кож[а-яіїєґ]*\s+(?:два|2)\s+дні|через\s+день|every\s+(?:other|second)\s+day)',
      unicode: true);

  // Built once (they were made on every call).
  static final _weekdays = RegExp(
      r'((?:по|в|у)\s+будн|on\s+weekdays|every\s+weekday|кож(ен|н[а-яіїєґʼ’]*)\s+будн)',
      unicode: true);
  static final _weekends =
      RegExp(r'(по\s+вихідн|кож[а-яіїєґ]*\s+вихідн|on\s+weekends|every\s+weekend)', unicode: true);
  static final _timesPerWeek = RegExp(
      r"(?:(\d+|один|одну|два|дві|три|чотири|п[\x27’ʼ]?ять|шість|сім|one|two|three|four|five|six|seven)\s*(раз|рази|разів|times?)|(двічі|тричі|once|twice))\s+(на|a)\s+(тиждень|week)",
      unicode: true);

  /// Once a week, with no number.
  static final _onceWeekly = RegExp(
      r'(щотижня|щотижнево|кожного\s+тижня|кожен\s+тиждень|раз\s+на\s+тиждень|every\s+week(?!day|end)|once\s+a\s+week|\bweekly\b)',
      unicode: true);

  /// True when [text] says how often (days or times a week).
  static bool _saysSchedule(String t) =>
      _dayListRe.hasMatch(t) ||
      _except.hasMatch(t) ||
      _onceWeekly.hasMatch(t) ||
      _everyOtherDay.hasMatch(t) ||
      _weekdays.hasMatch(t) ||
      _weekends.hasMatch(t) ||
      _timesPerWeek.hasMatch(t);

  static final _severalActions = RegExp(
      // "и", "потом": Russian speech (it lost the second item).
      r"(,|;|потім|потом|then|(?<![а-яіїєґыэъa-z'ʼ])(і|й|а|та|и|and)(?![а-яіїєґыэъa-z'ʼ])|[.!?]\s)",
      unicode: true);

  /// [item] at [t]; a timed item is also due at that time.
  static GeminiParsedItem _moveTo(GeminiParsedItem item, DateTime t) =>
      item.copyWith(
        scheduledTime: t,
        deadline: item.deadline == null || item.type == 'habit' ? null : t,
        logicalDate:
            LogicalDateHelper.formatKey(LogicalDateHelper.getLogicalDate(t)),
      );

  /// "встати о 6, ... о 8 виїхати": 08:00, because the day starts at 6.
  static void morningChain(List<GeminiParsedItem> items, String transcript) {
    if (_evening.hasMatch(transcript)) return;
    DateTime? woke;
    for (var i = 0; i < items.length; i++) {
      final t = items[i].scheduledTime;
      if (t == null || items[i].type == 'habit') continue;
      if (t.hour < 11 && _morning.hasMatch(items[i].title)) {
        woke = t;
        continue;
      }
      if (woke == null) continue;
      final am = DateTime(t.year, t.month, t.day, t.hour - 12, t.minute);
      if (t.hour >= 17 &&
          t.hour <= 20 &&
          am.day == woke.day &&
          am.isAfter(woke) &&
          !RegExp('(?<!\\d)${t.hour}(?!\\d)').hasMatch(transcript)) {
        items[i] = _moveTo(items[i], am);
      }
    }
  }

  static final _class = RegExp(
      r'(?<![а-яіїєґ])(?:пара|пари|пару|лекці|практик|семінар|урок|школ)',
      caseSensitive: false,
      unicode: true);
  static final _morning = RegExp(
      r'(?<![а-яіїєґ])(?:прокин|проснут|встат|встава|підйом|будильник|сніда|ранков|вийти\s+на\s+пробіжку)|'
      r'\b(?:wake|breakfast|get\s+up)',
      caseSensitive: false,
      unicode: true);
  static final _saysEight =
      RegExp(r'(?<!\d)8(?!\d)|восьм', caseSensitive: false, unicode: true);
  static final _evening = RegExp(r'веч|evening|\bpm\b',
      caseSensitive: false, unicode: true);

  static DateTime _plusDay(DateTime t) =>
      DateTime(t.year, t.month, t.day + 1, t.hour, t.minute);

  static final _blanks = RegExp(r'\s+');

  /// "без будильника", "without a reminder".
  static final noAlarmWords = RegExp(
    r'(?<!\p{L})(?:без\s+(?:будильник|нагадуван|напоминан)\p{L}*|'
    r'(?:no|without)\s+(?:an?\s+)?(?:alarm|reminder)s?)(?!\p{L})',
    caseSensitive: false,
    unicode: true,
  );

  /// Enforces rules 1, 5, 6 and 7 on one parsed item.
  static GeminiParsedItem normalize(
    GeminiParsedItem item, {
    required String transcript,
    DateTime? now,
  }) {
    // One item: the words are about it. In a list the parser marks its own.
    if (!item.noAlarm &&
        noAlarmWords.hasMatch(transcript) &&
        !hasSeveralActions(transcript)) {
      item = item.copyWith(noAlarm: true);
    }
    final bare =
        item.title.replaceAll(noAlarmWords, ' ').replaceAll(_blanks, ' ').trim();
    if (bare.isNotEmpty && bare != item.title) {
      item = item.copyWith(title: bare);
    }
    final at = now ?? LogicalDateHelper.clock();
    final today = LogicalDateHelper.getLogicalDate(at);
    final todayKey = LogicalDateHelper.formatKey(today);

    // "прокинутися о 7", "ранкова йога о 7:30": the morning.
    final said = item.scheduledTime;
    if (said != null &&
        said.hour >= 16 &&
        said.hour <= 20 &&
        _morning.hasMatch(item.title) &&
        !_evening.hasMatch(transcript) &&
        !FastUkrainianVoiceParser.inHoursRe
            .hasMatch(FastUkrainianVoiceParser.canonical(transcript)) &&
        !RegExp('(?<!\\d)${said.hour}(?!\\d)').hasMatch(transcript)) {
      var morningTime = DateTime(
        said.year,
        said.month,
        said.day,
        said.hour - 12,
        said.minute,
      );
      if (morningTime.isBefore(at)) morningTime = _plusDay(morningTime);
      item = _moveTo(item, morningTime);
    }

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
      // "о 8:30 пара" is a morning class, not 20:30.
      if (t.hour == 20 &&
          _class.hasMatch(item.title) &&
          _saysEight.hasMatch(transcript) &&
          !_evening.hasMatch(transcript)) {
        t = DateTime(t.year, t.month, t.day, 8, t.minute);
      }
      // Pre-dayStart times belong to the calendar day after logicalDate.
      if (LogicalDateHelper.isBeforeDayStart(t.hour, t.minute) &&
          LogicalDateHelper.formatKey(t) == item.logicalDate) {
        t = _plusDay(t);
      }
      if (LogicalDateHelper.formatKey(LogicalDateHelper.getLogicalDate(t)) ==
              todayKey &&
          t.isBefore(at) &&
          !_today.hasMatch(transcript)) {
        // Today's weekday said ("в понеділок" on Monday): next week.
        t = FastUkrainianVoiceParser.weekdayIn(transcript) == today.weekday
            ? DateTime(t.year, t.month, t.day + 7, t.hour, t.minute)
            : _plusDay(t);
      }
      return _moveTo(item, t);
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
      _severalActions.hasMatch(text.toLowerCase()) ||
      repeats(text).length > 1;

  /// Rules text for the model prompts (Ukrainian; dates filled in).
  /// Items as the review sheet shows them: no category (the user picks it;
  /// user's rule 2026-12-21), timed items are plan items with a reminder
  /// (unless the user said "no alarm").
  static List<GeminiParsedItem> forReview(List<GeminiParsedItem> items) => [
        for (final i in items)
          i.type == 'scheduled_event' || i.type == 'calendar_event'
              ? i.copyWith(
                  type: 'scheduled_event',
                  alarmRequired: !i.noAlarm,
                  category: '')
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
    final dsH = LogicalDateHelper.dayStartHour.toString().padLeft(2, '0');
    final dsM = LogicalDateHelper.dayStartMinute.toString().padLeft(2, '0');
    return '''
Зараз $hh:$mm. Доба починається о $dsH:$dsM. Дні: $week.
ПРАВИЛА:
1. Пункти. Дія зі своїм часом/дієсловом — окремий пункт. Перелік речей при одній дії — один ("купити хліб і яйця" = 1). Немає дії -> "items": []. Нічого від себе. Виправлення ("о 10, ні, о 11") -> останнє.
2. type — перше, що підходить:
а) "до пʼятниці", "до 25-го", "до кінця тижня/місяця" -> deadline; type "kpi_task" (пункт в), інакше "task";
б) повторення ("щодня", "кожен пн", "по буднях", "3 рази на тиждень", 3+ дні тижня) або "звичка" -> "habit";
в) лаба, ДЗ, МКР, курсова -> "kpi_task", subject_name = предмет або null;
г) названа година -> "scheduled_event"; "зранку"/"ввечері" без години — не час;
д) інакше -> "task".
3. Час — 24 год. 1–8 без "ранку"/"am" = 13–20 ("о 8"=20:00, "о 7 ранку"=07:00). "з 8 до 17"=08:00. Кожен пункт бере лише свій час.
4. Дата. Без дати -> сьогодні. Дата на початку діє на всі пункти, біля пункту — тільки на нього. День тижня -> найближчий (сьогоднішній після часу -> +7 дн). Минулий час без дати -> завтра.
5. scheduled_time = "YYYY-MM-DDTHH:mm:00" або null (00:00..$dsH:$dsM -> день після logical_date). deadline = "YYYY-MM-DDT23:59:00" або null; з deadline scheduled_time = null. duration_minutes — лише сказана.
6. habit: repeat_days (1=Пн..7=Нд), times_per_week; "з завтра" -> logical_date завтра, інакше сьогодні.
7. title: дія з великої літери, до 5 слів, без часу, дати, "додай", "треба", "нагадай". Перелік речей пиши повністю. Інші деталі -> description, інакше null.
8. Не впевнений у полі -> null. Не вгадуй дату, час чи предмет.
ПРИКЛАДИ:
"завтра о 15 зал і о 18 книга" -> 2 scheduled_event на завтра: 15:00, 18:00.
"купити хліб, молоко і яйця" -> 1 task.
"здати ДЗ з математики до пʼятниці" -> kpi_task, deadline у пʼятницю.
"завтра о 9 пара, ввечері кіно" -> scheduled_event 09:00 і task на завтра.
"як справи?" -> [].
''';
  }
}
