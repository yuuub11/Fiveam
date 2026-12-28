import '../../core/utils/logical_date_helper.dart';
import '../../domain/models/planner_entities.dart';
import 'parsed_voice_item.dart';
import 'quick_add_list.dart';
import 'settings_service.dart';
import 'thing_numbers.dart';
import 'voice_rules.dart';
import '../../core/utils/time_format.dart';
import '../../core/utils/text_fold.dart';

/// Local parser of Ukrainian and English text. Titles come in the UI language.
/// Types:
/// - `scheduled_event`: a time is said; `task`: no time;
/// - `kpi_task`: KPI homework, labs, a subject name; `kpi_lesson`: a class;
/// - `habit`: only with the word "звичка" / "habit".
class FastUkrainianVoiceParser {
  // Character class & Unicode word boundaries for Ukrainian + Latin
  static const String _w = r'[а-яёіїєґa-z0-9]';
  static const String _wbStart = r'(?<![а-яёіїєґa-z0-9])';
  static const String _wbEnd = r'(?![а-яёіїєґa-z0-9])';

  /// "через 3 дні", "через 10 днів", "in 3 days".
  static final RegExp _inDaysRegex = RegExp(
    _wbStart +
        r'(?:через|in)\s+(' +
        _numberWord +
        r'|two|three|four|five|six|seven)\s+(?:дн[іівяей]+|days?)' +
        _wbEnd,
    caseSensitive: false,
    unicode: true,
  );

  /// "через тиждень", "in a week".
  static final RegExp _inWeekRegex = RegExp(
    _wbStart + r'(?:через\s+(?:тиждень)|in\s+a\s+week)' + _wbEnd,
    caseSensitive: false,
    unicode: true,
  );

  /// Official KPI pair start times (pair 1..5) and standard 95-minute duration.
  static const Map<int, (int hour, int minute)> kpiPairStartTimes = {
    1: (8, 30),
    2: (10, 25),
    3: (12, 20),
    4: (14, 15),
    5: (16, 10),
  };

  static const int kpiPairDurationMinutes = 95;

  static const Map<String, String> _standardStartToEnd = {
    '08:30': '10:05:00',
    '10:25': '12:00:00',
    '12:20': '13:55:00',
    '14:15': '15:50:00',
    '16:10': '17:45:00',
    '18:05': '19:40:00',
  };

  static String _resolveTargetLanguage(String? rawLang) {
    final settings = SettingsService().cachedSettings;
    final code =
        (rawLang ?? settings.resolvedVoiceOutputLanguage).trim().toLowerCase();
    if (code == 'ui') {
      return settings.language.toLowerCase() == 'en' ? 'en' : 'uk';
    }
    if (code == 'en' || code == 'uk') {
      return code;
    }
    return 'uk';
  }

  static List<GeminiParsedItem> parse(
    String rawText, {
    String? targetLanguage,
    String? targetLang,
  }) {
    final uiLang = _resolveTargetLanguage(targetLang ?? targetLanguage);
    final list = QuickAddList.read(rawText);
    if (list != null) return list.parse(uiLang);
    final numbers = ThingNumbers.hide(rawText.trim());
    final items = _parseText(numbers.text, uiLang);
    if (numbers.isEmpty) return items;
    return [
      for (final it in items)
        if (numbers.show(it.title, split: true) case final t)
          it.copyWith(title: t.title, description: t.aside),
    ];
  }

  static GeminiParsedItem? parseOne(String text, String uiLang) {
    final numbers = ThingNumbers.hide(text.trim(), withName: true);
    final item = _parseSingle(canonical(numbers.text), targetUiLang: uiLang);
    return item?.copyWith(title: numbers.show(item.title).title);
  }

  static String? dateIn(String text) => _dateWords.stringMatch(text);

  static List<GeminiParsedItem> _parseText(String text, String uiLang) {
    final raw = canonical(text);
    if (raw.isEmpty) return [];

    final parts = [
      for (final p in splitCompoundText(_markPairs(raw)))
        for (final t in _splitLeadingTimes(p))
          for (final q in splitByTimes(t))
            for (final r in _splitRunOn(q)) ..._expandPairs(r),
    ];
    // "запиши на завтра: ...": the order is no item and hides the date.
    while (parts.length > 1 && _onlyOrder.hasMatch(parts.first)) {
      parts.removeAt(0);
    }
    final List<GeminiParsedItem> items = [];
    // A date at the start applies to every item without its own date.
    var lead = parts.isEmpty ? null : leadingDate(parts.first);

    // "щодня пити воду і робити зарядку": both are habits.
    final repeat =
        parts.length < 2 ? null : VoiceRules.leadingRepeat(parts.first);

    String? lastPart;
    for (var i = 0; i < parts.length; i++) {
      var part = parts[i].replaceAll(_joint, '').trim();
      final next = _thenWord.hasMatch(part);
      part = part.replaceFirst(_joinWords, '');
      if (part.isEmpty || tellsPast(part) || _onlyOrder.hasMatch(part)) {
        continue;
      }
      // "батько приїде завтра, зустріти його": the same day.
      // "завтра" of the item before goes on after "потім" too.
      if (i > 0 &&
          lead == null &&
          (next || _pronoun.hasMatch(part)) &&
          !_hasOwnDate(part)) {
        final day = _dateWords.stringMatch(lastPart ?? '');
        if (day != null) part = '$day $part';
      }
      if (i > 0 && lead != null) {
        if (!_hasOwnDate(part)) {
          // "щодня" has its own days.
          if (!VoiceRules.hasRepeatIntent(part)) part = '$lead $part';
        } else {
          // "завтра X, а в суботу Y, Z": Z is on Saturday.
          lead = leadingDate(part) ?? lead;
        }
      }
      if (i > 0 &&
          repeat != null &&
          !VoiceRules.hasRepeatIntent(part) &&
          !_hasOwnDate(part) &&
          !_deadlineRe.hasMatch(part) &&
          !_shopping.hasMatch(part)) {
        part = '$repeat $part';
      }
      final item = _parseSingle(part, targetUiLang: uiLang);
      if (item != null) {
        items.add(item);
        lastPart = part;
      } else if (lastPart != null && items.isNotEmpty) {
        // A part with no title ("купити молоко, завтра о 10") is the date or
        // time of the item before it: parse them together.
        final joined = '$lastPart $part';
        final merged = _parseSingle(joined, targetUiLang: uiLang);
        if (merged != null) {
          items[items.length - 1] = merged;
          lastPart = joined;
        }
      }
    }

    if (items.isEmpty) {
      final single = _parseSingle(raw, targetUiLang: uiLang);
      if (single != null) items.add(single);
    }

    // Filter filler items and deduplicate draft items when a later specific timed version exists
    final List<GeminiParsedItem> result = [];
    final List<String> resultTitles = [];
    final List<Set<String>> resultStems = [];
    for (final it in items) {
      final t = it.title.trim().toLowerCase();
      if (t.length <= 2 ||
          t == 'щоб було' ||
          t == 'потім' ||
          t == 'далі' ||
          t == 'додай' ||
          t == 'вихідний' ||
          t == 'свято' ||
          t == 'запиши' ||
          t == 'then' ||
          t == 'next' ||
          t == 'also' ||
          t == 'add') {
        continue;
      }
      Set<String>? tStems;
      var existingIdx = -1;
      for (var i = 0; i < result.length; i++) {
        final prev = result[i];
        final pt = resultTitles[i];
        if ((prev.scheduledTime == null) != (it.scheduledTime == null)) {
          tStems ??= _contentStems(t);
          // "відвезти малого" and "забрати малого о 17" are two things.
          final common = resultStems[i].intersection(tStems).length;
          if (common > 0 &&
              (common == tStems.length || common == resultStems[i].length)) {
            existingIdx = i;
            break;
          }
        }
        if (pt == t &&
            prev.logicalDate == it.logicalDate &&
            prev.scheduledTime == it.scheduledTime) {
          existingIdx = i;
          break;
        }
      }
      if (existingIdx != -1) {
        if (it.scheduledTime != null &&
            result[existingIdx].scheduledTime == null) {
          result[existingIdx] = it;
          resultTitles[existingIdx] = t;
          resultStems[existingIdx] = tStems ?? _contentStems(t);
        }
      } else {
        result.add(it);
        resultTitles.add(t);
        resultStems.add(tStems ?? _contentStems(t));
      }
    }

    return result;
  }

  /// After a spoken hour: the end, a comma, a part of the day or a joint.
  static const _ruEnd =
      r'\s*(?:[,.;]|$)|\s+(?:и|а|потом|утра|дня|вечера|ранку|вечора)\s|\s+(?:утра|дня|вечера|ранку|вечора)$';

  /// For 5 and more: also before a word that is not counted.
  static const _ruMany =
      '$_ruEnd' r'|\s+(?!\p{L}+(?:ов|ев|ей|ин|аз|раз|ук|мест|дней|лет|минут|штук|человек)(?!\p{L}))\p{L}';

  /// Russian time and repeat words -> Ukrainian, so one set of rules reads both.
  static final List<(RegExp, String)> _ruWords = [
    for (final (from, to) in const [
      (r'послезавтра', 'післязавтра'),
      (r'сегодня', 'сьогодні'),
      (r'каждое\s+утро', 'щоранку'),
      (r'каждый\s+вечер', 'щовечора'),
      (r'(?<=через\s)два\s+часа', '2 години'),
      (r'(?<=через\s)три\s+часа', '3 години'),
      (r'(?<=через\s)четыре\s+часа', '4 години'),
      (r'(?:к|в)\s+семи?ь?(?=\s+(?:утра|вечера))', 'о 7'),
      (r'(?:к|в)\s+вос[ье]м[иь]?(?=\s+(?:утра|вечера))', 'о 8'),
      (r'(?:к|в)\s+девят[иь](?=\s+(?:утра|вечера))', 'о 9'),
      (r'(?:к|в)\s+десят[иь](?=\s+(?:утра|вечера))', 'о 10'),
      (r'(?:к|в)\s+шест[иь](?=\s+(?:утра|вечера))', 'о 6'),
      (r'к(?=\s+\d{1,2}(?::\d{2})?(?:\s|$))', 'о'),
      (r'кажд(?:ую\s+неделю|ой\s+недели)|еженедельно', 'щотижня'),
      (r'кажд(?:ый|ую|ое|ого|ой|ые)', 'кожен'),
      (r'ежедневно', 'щодня'),
      (r'дважды\s+в\s+неделю', 'двічі на тиждень'),
      (r'трижды\s+в\s+неделю', 'тричі на тиждень'),
      (r'раз\s+в\s+неделю', 'раз на тиждень'),
      (r'раза\s+в\s+неделю', 'рази на тиждень'),
      (r'по\s+будням', 'по буднях'),
      (r'по\s+выходным', 'по вихідних'),
      (r'понедельник', 'понеділок'),
      (r'вторник', 'вівторок'),
      (r'среду', 'середу'),
      (r'среда', 'середа'),
      (r'пятница', 'пʼятниця'),
      (r'суббота', 'субота'),
      (r'понедельникам', 'понеділках'),
      (r'вторникам', 'вівторках'),
      (r'средам', 'середах'),
      (r'четвергам', 'четвергах'),
      (r'пятницам', 'пʼятницях'),
      (r'субботам', 'суботах'),
      (r'воскресеньям', 'неділях'),
      (r'(?:at\s+noon|опівдні|в\s+полудень|в\s+полдень)', 'о 12:00'),
      (r'(?:at\s+midnight|опівночі|в\s+полночь)', 'о 00:00'),
      (r'пятницу', 'пʼятницю'),
      (r'субботу', 'суботу'),
      (r'воскресенье', 'неділю'),
      (r'напомни(?:ть)?', 'нагадай'),
      (r'(?<=\d\s|го\s)января', 'січня'),
      (r'(?<=\d\s|го\s)февраля', 'лютого'),
      (r'(?<=\d\s|го\s)марта', 'березня'),
      (r'(?<=\d\s|го\s)апреля', 'квітня'),
      (r'(?<=\d\s|го\s)мая', 'травня'),
      (r'(?<=\d\s|го\s)июня', 'червня'),
      (r'(?<=\d\s|го\s)июля', 'липня'),
      (r'(?<=\d\s|го\s)августа', 'серпня'),
      (r'(?<=\d\s|го\s)сентября', 'вересня'),
      (r'(?<=\d\s|го\s)октября', 'жовтня'),
      (r'(?<=\d\s|го\s)ноября', 'листопада'),
      (r'(?<=\d\s|го\s)декабря', 'грудня'),
      (r'через\s+неделю', 'через тиждень'),
      (r'через\s+месяц', 'через місяць'),
      (r'следующ(?:ий|ую|ее|ей|его)', 'наступний'),
      (r'выходн(?:ые|ых)', 'вихідних'),
      (r'потом', 'потім'),
      (r'в\s+час\s+дня', 'о 13:00'),
      (r'в\s+час\s+пик', 'у годину пік'),
      // "через 3 дня": days, not 15:00.
      (r'(?<=через\s+(?:\d+|два|три|четыре)\s+)дня', 'дні'),
      (r'в\s+час\s+ночи', 'о 01:00'),
      (r'ночи', 'ночі'),
      (r'пятнадцать(?=\s+минут)', '15'),
      (r'двадцать(?=\s+минут)', '20'),
      (r'тридцать(?=\s+минут)', '30'),
      (r'сорок(?=\s+минут)', '40'),
      (r'пятьдесят(?=\s+минут)', '50'),
      (r'пол\s*часа', 'півгодини'),
      (r'(?:в\s+два|к\s+двум)(?=' '$_ruEnd)', 'о 2'),
      (r'(?:в\s+три|к\s+тр[её]м)(?=' '$_ruEnd)', 'о 3'),
      (r'(?:в\s+четыре|к\s+четыр[её]м)(?=' '$_ruEnd)', 'о 4'),
      (r'(?:в\s+пять|к\s+пяти)(?=' '$_ruMany)', 'о 5'),
      (r'(?:в\s+шесть|к\s+шести)(?=' '$_ruMany)', 'о 6'),
      (r'(?:в\s+семь|к\s+семи)(?=' '$_ruMany)', 'о 7'),
      (r'(?:в\s+восемь|к\s+восьми)(?=' '$_ruMany)', 'о 8'),
      (r'(?:в\s+девять|к\s+девяти)(?=' '$_ruMany)', 'о 9'),
      (r'(?:в\s+десять|к\s+десяти)(?=' '$_ruMany)', 'о 10'),
      (r'(?:в\s+одиннадцать|к\s+одиннадцати)(?=' '$_ruMany)', 'о 11'),
      (r'(?:в\s+двенадцать|к\s+двенадцати)(?=' '$_ruMany)', 'о 12'),
      (r'минут[аыу]?', 'хвилин'),
      (r'(?<=через\s+\d{1,2}\s)час(?:а|ов)?', 'годин'),
      (r'(?:в\s+)?пол[\s-]*первого', 'о пів на першу'),
      (r'(?:в\s+)?пол[\s-]*второго', 'о пів на другу'),
      (r'(?:в\s+)?пол[\s-]*третьего', 'о пів на третю'),
      (r'(?:в\s+)?пол[\s-]*четв[её]ртого', 'о пів на четверту'),
      (r'(?:в\s+)?пол[\s-]*пятого', 'о пів на пʼяту'),
      (r'(?:в\s+)?пол[\s-]*шестого', 'о пів на шосту'),
      (r'(?:в\s+)?пол[\s-]*седьмого', 'о пів на сьому'),
      (r'(?:в\s+)?пол[\s-]*восьмого', 'о пів на восьму'),
      (r'(?:в\s+)?пол[\s-]*девятого', 'о пів на девʼяту'),
      (r'(?:в\s+)?пол[\s-]*десятого', 'о пів на десяту'),
      (r'(?:в\s+)?пол[\s-]*одиннадцатого', 'о пів на одинадцяту'),
      (r'(?:в\s+)?пол[\s-]*двенадцатого', 'о пів на дванадцяту'),
      (r'утра', 'ранку'),
      (r'вечера', 'вечора'),
      (r'утром', 'вранці'),
      (r'вечером', 'ввечері'),
    ])
      (
        RegExp('(?<!\\p{L})$from(?!\\p{L})', caseSensitive: false, unicode: true),
        to,
      ),
  ];

  static const _hourStems = [
    'дев.ят', 'десят', 'одинадцят', 'дванадцят', 'тринадцят', 'чотирнадцят',
    'п.ятнадцят', 'шістнадцят', 'сімнадцят', 'вісімнадцят', 'дев.ятнадцят',
    'двадцят', //
  ];
  static const _minuteWords = {
    'п.ятнадцять': 15, 'двадцять': 20, 'тридцять': 30, 'сорок': 40,
    'п.ятдесят': 50, //
  };

  /// "о чотирнадцятій тридцять": group 1 the hour, group 2 the minutes.
  static final RegExp _spokenClock = RegExp(
    r'(?<!\p{L})об?\s+(' +
        _hourStems.map((s) => '$sій').join('|') +
        r')(?:\s+(' +
        _minuteWords.keys.join('|') +
        r'|\d{2}))?(?!\p{L})',
    caseSensitive: false,
    unicode: true,
  );

  static const _smallHours = [
    'першій', 'другій', 'третій', 'четвертій', 'п.ятій', 'шостій', 'сьомій',
    'восьмій', //
  ];

  /// "о сьомій тридцять": hours 1-8, only with minutes.
  static final RegExp _spokenSmall = RegExp(
    '(?<!\\p{L})об?\\s+(${_smallHours.join('|')})\\s+'
    '(${_minuteWords.keys.join('|')}|\\d{2})(?!\\p{L})',
    caseSensitive: false,
    unicode: true,
  );

  static bool _full(String p, String w) =>
      RegExp('^$p\$', caseSensitive: false, unicode: true).hasMatch(w);

  static String _clock(int hour, String? minuteWord) {
    final min = minuteWord == null
        ? 0
        : int.tryParse(minuteWord) ??
            _minuteWords.entries.firstWhere((e) => _full(e.key, minuteWord)).value;
    return 'о $hour:${min.toString().padLeft(2, '0')}';
  }

  /// [text] with Russian time words and spoken hours in one form.
  static String canonical(String text) {
    // One phrase is read by several rules: the last few results are kept.
    final known = _canonicalCache[text];
    if (known != null) return known;
    if (_canonicalCache.length >= 16) {
      _canonicalCache.remove(_canonicalCache.keys.first);
    }
    return _canonicalCache[text] = _canonical(text);
  }

  static final Map<String, String> _canonicalCache = {};

  /// Letters of the words in [_ruWords]: without them the table is skipped.
  static final RegExp _ruHint = RegExp(
    r'завтра|сегод|кажд|часа|утр|вечер|ежедн|недел|будн|выход|втор|сред|четверг|пятниц|'
    r'суббот|воскр|следующ|выходн|потом|января|февраля|марта|апреля|мая|июня|июля|августа|бря|пол|noon|midnight|опів|напомн|минут|месяц|ночи(?![а-яіїєґ])|через\s+\S+\s+дня(?![а-яіїєґ])|(?:^|\s)к\s|'
    r'(?:^|\s)в\s+(?:час|два|три|четыре|пять|шесть|семь|восемь|девять|десять|одиннадцать|двенадцать)(?![а-яёіїєґ])',
    caseSensitive: false,
  );

  /// "до двадцатого", "двадцать пятого декабря".
  static const _ruOnes = [
    'первого', 'второго', 'третьего', 'четвертого', 'пятого', 'шестого',
    'седьмого', 'восьмого', 'девятого', 'десятого', 'одиннадцатого',
    'двенадцатого', 'тринадцатого', 'четырнадцатого', 'пятнадцатого',
    'шестнадцатого', 'семнадцатого', 'восемнадцатого', 'девятнадцатого',
    'двадцатого', 'тридцатого', //
  ];
  static final RegExp _ruDay = _ci('(?<!пол\\s*)(?:(двадцать|тридцать)\\s+)?'
      '(${_ruOnes.join('|')})(?=\\s+(?:числа|января|февраля|марта|апреля|мая|'
      'июня|июля|августа|сентября|октября|ноября|декабря)|\\s*[,.]|\\s*\$)');

  /// "в девять сорок" -> "о 9:40".
  static const _ruHours = [
    'два', 'три', 'четыре', 'пять', 'шесть', 'семь', 'восемь', 'девять',
    'десять', 'одиннадцать', 'двенадцать', 'тринадцать', 'четырнадцать',
    'пятнадцать', 'шестнадцать', 'семнадцать', 'восемнадцать',
    'девятнадцать', 'двадцать', 'двадцать\\s+один', 'двадцать\\s+два',
    'двадцать\\s+три', //
  ];

  static const _ruOrdinal =
      'перв|втор|трет|четв[её]рт|пято|шесто|седьм|восьмо|девято';

  /// "в пятнадцать", "в двадцать один": 13-23 without minutes. "в двадцать
  /// первой аудитории" is a room.
  static final RegExp _ruLateHour = _ci(
      'в\\s+(двадцать\\s+(?:один|два|три)|${_ruHours.sublist(11, 19).join('|')})'
      '(?=\\s+час|\\s*[,.]|\\s*\$|\\s+(?!минут|секунд|лет|раз|$_ruOrdinal)[а-яё]{3,})(?:\\s+час(?:а|ов)?(?!\\p{L}))?');

  static int _ruHourOf(String word) =>
      _ruHours.indexWhere((h) => _full(h, word)) + 2;
  static final RegExp _ruPart = RegExp('утра|вечера|дня|часов', caseSensitive: false);
  static final RegExp _ruHour = _ci('(?:в|к|на)\\s+(${_ruHours.join('|')})(?=\\s+(?:утра|вечера|дня|часов))');
  static const _ruTens = {
    'десять': 10, 'пятнадцать': 15, 'двадцать': 20, 'тридцать': 30,
    'сорок': 40, 'пятьдесят': 50, //
  };
  static final RegExp _ruClock = _ci('в\\s+(${_ruHours.join('|')})\\s+'
      '(${_ruTens.keys.join('|')})(\\s+пять)?(?!\\s+минут)');

  /// "ну там наприклад", "щось таке": said while thinking.
  static final RegExp _fillers = RegExp(
      r'(?<!\p{L})(?:наприклад|типу|щось\s+таке|як\s+його|в\s+принципі|так\s+би\s+мовити|например|типа|там(?=\s+\S))(?!\p{L})\s*,?\s*',
      caseSensitive: false,
      unicode: true);

  /// "е-е", "ммм".
  static final RegExp _hum = RegExp(
      r'(?<!\p{L})(?:[еэ](?:-[еэ])+|[еэ]{2,}|[еэ]+м+|м{2,}|а{3,}|[гх]м+)(?!\p{L})[,.\s]*',
      caseSensitive: false,
      unicode: true);

  static const _enDays = {
    'mon': 'Monday', 'tue': 'Tuesday', 'wed': 'Wednesday', 'thu': 'Thursday',
    'fri': 'Friday', 'sat': 'Saturday', 'sun': 'Sunday', //
  };
  // "sat" and "sun" are words too: only next to a word about time.
  static final RegExp _enShortDay = RegExp(
      r'\b(?:(mon|tues?|wed|thu(?:rs?)?|fri)|'
      r'(?<=\b(?:on|by|until|till|next|this|every)\s+)(sat|sun))\b\.?',
      caseSensitive: false);
  static const _enShortMonths =
      'jan|feb|mar|apr|jun|jul|aug|sept?|oct|nov|dec';
  static final RegExp _enShortMonth = RegExp(
      '\\b($_enShortMonths)\\b\\.?(?=\\s+\\d{1,2}(?:st|nd|rd|th)?\\b)|'
      '(?<=\\b\\d{1,2}(?:st|nd|rd|th)?\\s+(?:of\\s+)?)($_enShortMonths)\\b\\.?',
      caseSensitive: false);

  /// "by Fri", "Jan 15" -> "by Friday", "january 15".
  static String _enShort(String s) => s
      .replaceAllMapped(_enShortDay,
          (m) => _enDays[(m[1] ?? m[2])!.toLowerCase().substring(0, 3)]!)
      .replaceAllMapped(_enShortMonth, (m) {
        final short = (m[1] ?? m[2])!.toLowerCase().substring(0, 3);
        return _enMonths.split('|').firstWhere((x) => x.startsWith(short));
      });

  /// "в три часа ночи" -> "о 3 ночі", "в 3 часа" -> "о 3:00".
  static final RegExp _ruHourWord = _ci(
      '(?:в|к)\\s+(?:(${_ruHours.join('|')}|\\d{1,2})\\s+час(?:а|ов)\\s+'
      '(ночи|утра|дня|вечера)|(\\d{1,2})\\s+час(?:а|ов))');
  static const _ruPartsUk = {
    'ночи': 'ночі', 'утра': 'ранку', 'дня': 'дня', 'вечера': 'вечора', //
  };

  /// "без пятнадцати три" -> "о 2:45".
  static const _ruBefore = {
    'пяти': 5, 'десяти': 10, 'пятнадцати': 15, 'четверти': 15,
    'двадцати': 20, 'двадцати\\s+пяти': 25, //
  };
  static final RegExp _ruBeforeHour = _ci(
      'без\\s+(двадцати\\s+пяти|${_ruBefore.keys.take(5).join('|')})\\s+'
      '(${_ruHours.sublist(0, 11).join('|')})');

  /// A bare day before a time: "пятница в 10" reads as "в пятницу в 10".
  static final RegExp _dayBeforeTime = RegExp(
    '(^|[,.;]\\s*)(понеділок|вівторок|середа|четвер|п.ятниця|субота|неділя)'
    r'(?=\s+(?:о|об|в|у)\s+\d)',
    caseSensitive: false,
    unicode: true,
  );
  static final RegExp _dayHint =
      RegExp('ділок|вівтор|серед|четвер|ятниц|субот|неділ', caseSensitive: false);
  static const _dayAsWhen = {
    'сер': 'середу', 'суб': 'суботу', 'нед': 'неділю', //
  };

  /// "from 2pm to 4pm", "2-4pm", "from 14:00 to 16:00".
  static final RegExp _enRange = RegExp(
    r'(?<![\p{L}\d:.])(?:(from|between)\s+)?(\d{1,2})(?::(\d{2}))?\s*(am|pm)?'
    r'\s*(to|till|until|and|-|–|—)\s*(\d{1,2})(?::(\d{2}))?\s*(am|pm)?(?![\p{L}\d:])',
    caseSensitive: false,
    unicode: true,
  );

  static String _enRangeAs24(Match m) {
    final opener = m[1]?.toLowerCase();
    if ((m[5]!.toLowerCase() == 'and') != (opener == 'between')) return m[0]!;
    final mer1 = m[4]?.toLowerCase(), mer2 = m[8]?.toLowerCase();
    final clock = opener != null && m[3] != null && m[7] != null;
    if (mer1 == null && mer2 == null && !clock) return m[0]!;
    var a = int.parse(m[2]!), b = int.parse(m[6]!);
    // "11-1pm" starts in the morning.
    final first =
        mer1 ?? (mer2 == 'pm' && a != 12 && (a > b || b == 12) ? 'am' : mer2);
    a = _applyMeridiem(a, first);
    b = _applyMeridiem(b, mer2 ?? mer1);
    if (a > 23 || b > 23) return m[0]!;
    return 'з ${pad2(a)}:${m[3] ?? '00'} до ${pad2(b)}:${m[7] ?? '00'}';
  }

  /// "tonight at 9", "at 9 tonight" -> 21:00.
  static final RegExp _tonight = _ci(
      r'(?:tonight\s+at\s+(\d{1,2})(?::(\d{2}))?|at\s+(\d{1,2})(?::(\d{2}))?\s+tonight)(?!\s*(?:am|pm|a\.m|p\.m|[:\d]))');

  static String _tonightAs24(Match m) {
    final h = int.parse(m[1] ?? m[3]!);
    final min = m[2] ?? m[4] ?? '00';
    return h >= 5 && h <= 11 ? 'today at ${h + 12}:$min' : m[0]!;
  }

  /// Phrases put into the forms that the rules below already read.
  static String _plainTimes(String s) {
    final low = s.toLowerCase();
    if (low.contains('час')) {
      s = s.replaceAllMapped(_ruHourWord, (m) {
        if (m[3] != null) return 'о ${m[3]}:00';
        final h = int.tryParse(m[1]!) ?? _ruHourOf(m[1]!);
        return 'о $h ${_ruPartsUk[m[2]!.toLowerCase()]}';
      });
    }
    if (low.contains('без ')) {
      s = s.replaceAllMapped(_ruBeforeHour, (m) {
        final min = _ruBefore.entries.firstWhere((e) => _full(e.key, m[1]!));
        final h = _ruHourOf(m[2]!) - 1;
        return 'о $h:${60 - min.value}';
      });
    }
    if (low.contains('половине')) {
      s = s.replaceAll(_ruHalf, 'пол');
    }
    if (low.contains('годину')) {
      s = s
          .replaceAll(_oneAtNight, 'о 01:00')
          .replaceAll(_oneByDay, 'о 13:00');
    }
    // Each pattern runs only when its key word is there.
    if (_rangeHint.hasMatch(low)) {
      s = s.replaceAllMapped(_enRange, _enRangeAs24);
    }
    if (low.contains('tonight')) {
      s = s
          .replaceAllMapped(_tonight, _tonightAs24)
          .replaceAll(_tonightAtTime, 'today');
    }
    if (low.contains('day after')) {
      s = s.replaceAll(_dayAfterTomorrow, 'післязавтра');
    }
    if (low.contains('hour and')) {
      s = s.replaceAll(_hourAndHalfEn, 'через 90 хвилин');
    }
    if (low.contains('on ')) {
      s = s.replaceAllMapped(_onThe, (m) => '${m[1]} числа');
    }
    return s;
  }

  static final RegExp _rangeHint = RegExp(r'\d\s*[ap]m|(?:from|between)\s+\d');
  static final RegExp _ruHalf = _ci(r'в\s+половине(?=\s+\p{L}+[ое]го)');
  static final RegExp _oneAtNight = _ci(r'(?:в|у|о)\s+(?:першу\s+)?годину\s+ночі');
  static final RegExp _oneByDay = _ci(r'(?:в|у|о)\s+(?:першу\s+)?годину\s+дня');
  static final RegExp _tonightAtTime = _ci(r'tonight(?=\s+at\s+\d)');
  static final RegExp _dayAfterTomorrow = _ci(r'(?:the\s+)?day\s+after\s+tomorrow');
  static final RegExp _hourAndHalfEn = _ci(r'in\s+an\s+hour\s+and\s+a\s+half');

  /// "on the 25th", but not "on the 2nd floor".
  static final RegExp _onThe = _ci(
      r'on\s+(?:the\s+)?(\d{1,2})(?:st|nd|rd|th)(?=\s+at\s+\d|\s*[,.]|\s*$)');

  static String _canonical(String text) {
    var t = _enShort(composeLetters(text))
        .replaceAll(_hum, ' ')
        .replaceAll(_fillers, ' ')
        .trim();
    t = _numericDates(t);
    t = _plainTimes(t);
    if (_ruPart.hasMatch(t)) {
      t = t.replaceAllMapped(_ruHour, (m) => 'о ${_ruHourOf(m[1]!)}');
    }
    if (t.toLowerCase().contains('в ')) {
      t = t.replaceAllMapped(_ruClock, (m) {
        final min = _ruTens[m[2]!.toLowerCase()]! + (m[3] == null ? 0 : 5);
        return 'о ${_ruHourOf(m[1]!)}:$min';
      }).replaceAllMapped(_ruLateHour, (m) => 'о ${_ruHourOf(m[1]!)}:00');
    }
    if (t.contains('ого')) {
      t = t.replaceAllMapped(_ruDay, (m) {
      final one = _ruOnes.indexOf(m[2]!.toLowerCase()) + 1;
      final tens = m[1] == null ? 0 : (m[1]!.toLowerCase().startsWith('дв') ? 20 : 30);
      return '${one == 21 ? 30 : one + tens}-го';
      });
    }
    if (_ruHint.hasMatch(t)) {
      for (final (re, to) in _ruWords) {
        t = t.replaceAll(re, to);
      }
    }
    if (_dayHint.hasMatch(t)) {
      t = t.replaceAllMapped(_dayBeforeTime, (m) {
        final day = m[2]!.toLowerCase();
        final when = day.startsWith('п') && day.endsWith('я')
            ? 'пʼятницю'
            : _dayAsWhen[day.substring(0, 3)] ?? day;
        return '${m[1]}у $when';
      });
    }
    t = _wordDates(t);
    final low = t.toLowerCase();
    for (final (key, re, to) in _spokenForms) {
      if (low.contains(key)) t = t.replaceAllMapped(re, to);
    }
    if (!_hourHint.hasMatch(t)) return _oneTime(t);
    t = t.replaceAllMapped(_spokenSmall,
        (m) => _clock(_smallHours.indexWhere((s) => _full(s, m[1]!)) + 1, m[2]));
    t = t.replaceAllMapped(_spokenClock,
        (m) => _clock(_hourStems.indexWhere((s) => _full('$sій', m[1]!)) + 9, m[2]));
    // "зранку о шостій" -> "о 6 ранку"; "з дев'ятої до шостої" -> "з 9 до 6".
    t = t.replaceAllMapped(_morningSmall,
        (m) => 'о ${_smallHours.indexWhere((s) => _full(s, m[1]!)) + 1} ранку');
    t = t.replaceAllMapped(_ordinalRange, (m) {
      final a = _ordinalHour(m[1]!), b = _ordinalHour(m[2]!);
      return a == null || b == null ? m[0]! : 'з $a до $b';
    });
    // "о третій дня" -> "о 3 дня".
    t = t.replaceAllMapped(_spokenSmallPart,
        (m) => 'о ${_smallHours.indexWhere((s) => _full(s, m[1]!)) + 1}');
    // "через півтори години" -> "через 90 хвилин".
    t = t.replaceAll(_hourAndHalf, 'через 90 хвилин');
    t = t.replaceAllMapped(_hoursAndMinutes,
        (m) => 'через ${(int.tryParse(m[1] ?? '') ?? 1) * 60 + int.parse(m[2]!)} хвилин');
    // "за три дні здати" -> "через три дні".
    t = t.replaceAllMapped(_withinDays, (m) => 'через ${m[1]}');
    // "в понеділок наступного тижня" -> "next понеділок".
    t = t.replaceAllMapped(_dayOfNextWeek, (m) => 'next ${m[1] ?? m[2]}');
    return _oneTime(_eveningHours(t));
  }

  /// "о 10, ой ні, о 11" -> "о 11"; "о 9 або о 10" -> "о 9".
  static String _oneTime(String s) => !_oneTimeHint.hasMatch(s)
      ? s
      : s
          .replaceAll(_notThis, '')
          .replaceAllMapped(_fixedLater, (m) => '${m[3]}${m[2]}')
          .replaceAll(_fixedTime, '')
          .replaceAll(_fixedDay, '')
          .replaceAllMapped(_eitherTime, (m) => m[1]!);
  static final RegExp _oneTimeHint = RegExp(
    r'(?<!\p{L})(?:ні|ой|не|тобто|стоп|чекай|чекайте|зачекай|стривай|хоча|нет|no|точніше|вірніше|вернее|точнее|вибач|sorry|actually|або|чи|или|or)(?!\p{L})',
    caseSensitive: false,
    unicode: true,
  );
  /// "о 10 перукар, ні, о 11" -> "о 11 перукар".
  static final RegExp _fixedLater = RegExp(
      '(?<!\\p{L})($_saidTime)((?:\\s+(?!(?:і|та|а|й|потім|о|об|в|у|ні|ой|нет|стоп|чекай|тобто|точніше|вірніше|вибач|хоча|краще)(?!\\p{L}))\\p{L}+){1,3})'
      '$_correction($_saidTime)',
      caseSensitive: false, unicode: true);

  /// "не в понеділок, а у вівторок".
  static final RegExp _notThis = RegExp(
      '(?<!\\p{L})не\\s+(?:$_saidDay|$_saidTime)\\s*,?\\s*а\\s+(?=$_saidDay|$_saidTime)',
      caseSensitive: false, unicode: true);
  static final RegExp _fixedTime = RegExp(
      '(?<!\\p{L})$_saidTime$_correction(?=$_saidTime)',
      caseSensitive: false, unicode: true);
  static final RegExp _fixedDay = RegExp(
      '(?<!\\p{L})$_saidDay$_correction(?=$_saidDay(?!\\p{L}))',
      caseSensitive: false, unicode: true);
  static final RegExp _eitherTime = _ci(
      '($_saidTime)\\s+(?:або|чи|или|or)\\s+(?:(?:о|об|в|у|at)\\s+)?'
      "(?:пів\\s+на\\s+[\\p{L}'’ʼ]+|\\d{1,2}(?:[:.]\\d{2})?)(?![\\d])");

  static final RegExp _spokenSmallPart = RegExp(
    '(?<!\\p{L})об?\\s+(${_smallHours.join('|')})(?!\\p{L})(?!\\s+(?:частин|пар|лекці|сесі|книз|глав))',
    caseSensitive: false,
    unicode: true,
  );
  static final RegExp _withinDays = RegExp(
    r'(?<!\p{L})за\s+(' + _numberWord + r'\s+(?:дні|днів|день))(?!\p{L})(?!\s+(?:до|перед)(?!\p{L}))',
    caseSensitive: false,
    unicode: true,
  );
  /// Any word the time rules below need.
  static final RegExp _hourHint = RegExp(
    r'ій|ої|через|за\s|наступного|вечор|ввечер|увечер',
    caseSensitive: false,
  );
  static const _ones = [
    'перш', 'друг', 'трет', 'четверт', 'п.ят', 'шост', 'сьом', 'восьм',
    'дев.ят', 'десят', 'одинадцят', 'дванадцят', 'тринадцят', 'чотирнадцят',
    'п.ятнадцят', 'шістнадцят', 'сімнадцят', 'вісімнадцят', 'дев.ятнадцят',
    'двадцят', //
  ];

  /// "двадцять п'ятого", "другого": a day of the month (25, 2).
  static final RegExp _dayWords = _ci('(?:(двадцять|тридцять)\\s+)?'
      '(?:(${_ones.join('|')})(?:ого|ього)|(тридцятого))'
      '(?=\\s+(?:$_months)|\\s+числа|\\s*[,.]|\\s*\$)');
  static const _enMonths =
      'january|february|march|april|may|june|july|august|september|october|november|december';
  static final RegExp _enMonthDate = _ci(
      '(?:on\\s+)?(?:($_enMonths)\\s+(\\d{1,2})(?:st|nd|rd|th)?|(\\d{1,2})(?:st|nd|rd|th)?\\s+(?:of\\s+)?($_enMonths))');

  /// "15.01", "15.01.2027" -> "15 січня". Not a clock ("о 15.01"), a range
  /// ("10.10-12.00"), a version or an amount ("2.10 км").
  static final RegExp _numericDate = RegExp(
    r'(?<![\p{L}\d.,:/№$€-])(?:(?<clock>о|об|в|у|at|з|із|зі|с|від|from|біля|around|верс\p{L}*|version|ver)\s+)?'
    r'(?:on\s+(?=\d))?(?<d>\d{1,2})\.(?<m>\d{2})(?:\.(?<y>20\d{2}|\d{2})(?:\s*(?:року|р\.))?)?'
    r'(?![\d:]|[.,]\d|\s*(?:-|–|—|до|to|по)\s*\d|\s*[%$€₴]|'
    r'\s*(?:ранку|дня|вечора|ночі|утра|вечера|a\.?m|p\.?m|год\p{L}*|хв\p{L}*|'
    r'грн|гривень|usd|eur|км|кг|см|мм|мл|л|м|г|km|kg|бал\p{L}*)(?!\p{L}))',
    caseSensitive: false,
    unicode: true,
  );

  /// "10.00 до 10.12", "з 9 до 10.12": the end of a range, not a date.
  static final RegExp _rangeStart =
      RegExp(r'\d\s*(?:-|–|—|до|to|по)\s*$', caseSensitive: false);

  /// "задача 5.12", "Python 3.12": the number of a thing, not a date.
  static final RegExp _numberedThing = RegExp(
    r'(?<!\p{L})(?:задач[аіуию]|вправ[аиіу]|приклад\p{L}*|номер\p{L}*|пункт\p{L}*|'
    r'розділ\p{L}*|раздел\p{L}*|параграф\p{L}*|глав[аиіу]|тем[аиіу]|рисун\p{L}*|рис\.?|табл\p{L}*\.?|'
    r'формул\p{L}*|теорем\p{L}*|упражнени\p{L}*|пример\p{L}*|'
    r'task|exercise|problem|chapter|section|figure|table|'
    r'python|flutter|dart|java|kotlin|node|android|ios|windows|ubuntu|linux|gradle|unity|blender)'
    r'\s*$',
    caseSensitive: false,
    unicode: true,
  );

  static String _numericDates(String s) => !s.contains('.')
      ? s
      : s.replaceAllMapped(_numericDate, (match) {
          final m = match as RegExpMatch;
          final year = m.namedGroup('y');
          final clock = m.namedGroup('clock');
          if (clock != null && year == null) {
            // "о 15.01" is a clock time; "версія 2.10" stays.
            return clock.toLowerCase().startsWith('вер') ||
                    clock.toLowerCase().startsWith('ver')
                ? m[0]!
                : m[0]!.replaceFirst('.', ':');
          }
          final before = s.substring(0, m.start);
          if (_rangeStart.hasMatch(before) ||
              (year == null && _numberedThing.hasMatch(before))) {
            return m[0]!;
          }
          final day = int.parse(m.namedGroup('d')!);
          final month = int.parse(m.namedGroup('m')!);
          // 2028 is a leap year: 29.02 is a date.
          if (month < 1 || month > 12 || day < 1 ||
              DateTime(2028, month, day).month != month) {
            return m[0]!;
          }
          final name = _months.split('|')[month - 1];
          return year == null
              ? '$day $name'
              : '$day $name ${year.length == 2 ? '20$year' : year}';
        });

  /// Dates in words and English months -> "25 грудня".
  static final RegExp _dateHint = RegExp(
    r'ого|ього|ary|march|april|may|june|july|august|ber',
    caseSensitive: false,
  );
  static String _wordDates(String s) => !_dateHint.hasMatch(s)
      ? s
      : s.replaceAllMapped(_dayWords, (m) {
        if (m[3] != null) return '30-го';
        final one = _ones.indexWhere((x) => _full(x, m[2]!)) + 1;
        final tens = m[1] == null
            ? 0
            : m[1]!.toLowerCase().startsWith('дв')
                ? 20
                : 30;
        return tens > 0 && one > 9 ? m[0]! : '${tens + one}-го';
      }).replaceAllMapped(_enMonthDate, (m) {
        final month =
            _enMonths.split('|').indexOf((m[1] ?? m[4])!.toLowerCase());
        return '${m[2] ?? m[3]} ${_months.split('|')[month]}';
      });

  static const _enHours = [
    'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine',
    'ten', 'eleven', 'twelve', //
  ];

  /// A clock time or a day, for "о 10, ой ні, о 11".
  static const _saidTime =
      r'(?:(?:о|об|в|у|at)\s+\d{1,2}(?:[:.]\d{2})?|об?\s+[\p{L}]+(?:[’ʼ\x27]\p{L}+)?ій)(?:\s+(?:ранку|дня|вечора|ночі|am|pm))?';
  static const _saidDay =
      '(?:(?:у|в|на|on)\\s+)?(?:$_wd|сьогодні|завтра|післязавтра|today|tomorrow)';
  static const _correction =
      r'\s*[,.\-–—]*\s*(?:(?:ой|а\s+ні|стоп|чекай(?:те)?|зачекай|стривай|вірніш|краще|лучше|хоча|тобто|ні|нет|no|вибач|точніше|вірніше|вернее|точнее|sorry|actually)[\s,]+)+';

  static const _minutes =
      r"\d{1,2}|чверть|чверті|п.ять|п.яти|десять|десяти|п.ятнадцять|п.ятнадцяти|двадцять|двадцяти";
  static int? _minutesOf(String w) {
    final n = int.tryParse(w);
    if (n != null) return n > 0 && n < 60 ? n : null;
    final s = w.toLowerCase();
    if (s.startsWith('чв')) return 15;
    if (s.startsWith('дв')) return 20;
    if (s.startsWith('дес')) return 10;
    return s.contains('надц') ? 15 : 5;
  }

  /// Joins two verbs of one action; removed after the split.
  static const _joint = '\u2064';

  static const _units = [
    'один', 'два', 'три', 'чотири', "п'ять", 'шість', 'сім', 'вісім', "дев'ять",
  ];

  static RegExp _ci(String p) =>
      RegExp('(?<!\\p{L})(?:$p)(?!\\p{L})', caseSensitive: false, unicode: true);

  /// Other ways to say the same, in one form.
  static final List<(String, RegExp, String Function(Match))> _spokenForms = [
    (
      'список', _ci(r'^\s*(?:ось\s+)?список\s+(?:справ\s+)?на\s+(завтра|сьогодні|післязавтра)\s*:?(?=\s+\p{L}+ти(?!\p{L}))'),
      (m) => '${m[1]}',
    ),
    // "план на завтра: ..." is a heading.
    (
      'план', _ci(r'^\s*(?:мій\s+)?план\p{L}*\s+на\s+(завтра|сьогодні|післязавтра)(?=\s*[:,\-–—])\s*[:,\-–—]'),
      (m) => '${m[1]}',
    ),
    // "о дванадцятій нуль п'ять" -> "о ... 05".
    (
      'нуль', _ci("(?<=ій\\s)нуль\\s+(${_units.map((u) => u.replaceAll("'", '.')).join('|')})"),
      (m) => '0${_units.indexWhere((u) => _full(u.replaceAll("'", '.'), m[1]!)) + 1}',
    ),
    // "о 14-й сорок п'ять" -> "о ... 45".
    (
      'ій ', _ci("(?<=ій\\s)(двадцять|тридцять|сорок|п.ятдесят)\\s+(${_units.map((u) => u.replaceAll("'", '.')).join('|')})"),
      (m) {
        final tens = _minuteWords.entries.firstWhere((e) => _full(e.key, m[1]!)).value;
        final one = _units.indexWhere((u) => _full(u.replaceAll("'", '.'), m[2]!)) + 1;
        return '${tens + one}';
      },
    ),
    // "о двадцять другій тридцять" -> "о 22:30".
    (
      'двадцять ', _ci('об?\\s+двадцять\\s+(перш|друг|трет)ій'
          '(?:\\s+(${_minuteWords.keys.join('|')}|\\d{2}))?'),
      (m) => _clock(21 + const ['перш', 'друг', 'трет'].indexOf(m[1]!.toLowerCase()), m[2]),
    ),
    // "в п'ять компаній" is a count, not 17:00.
    (
      ' ', _ci("(в|у)\\s+(два|три|чотири|п.ять)(?=\\s+\\p{L}+(?:ій|ів|ок|их|ії)(?!\\p{L}))"),
      (m) => '${m[1]} ${_units.indexWhere((u) => _full(u.replaceAll("'", '.'), m[2]!)) + 1}',
    ),
    // "сорок п'ять хвилин" -> "45 хвилин".
    (
      'хвилин', _ci("(п.ятнадцять|двадцять|тридцять|сорок|п.ятдесят)(?:\\s+(${_units.map((u) => u.replaceAll("'", '.')).join('|')}))?(?=\\s+хвилин)"),
      (m) {
        final tens = _minuteWords.entries.firstWhere((e) => _full(e.key, m[1]!)).value;
        final one = m[2] == null ? 0 : _units.indexWhere((u) => _full(u.replaceAll("'", '.'), m[2]!)) + 1;
        return '${tens + one}';
      },
    ),
    // "щовівторка і щочетверга" -> "щовівторка і четверга".
    ('що', _ci('(що$_wd(?:\\s*,\\s*|\\s+)(?:(?:і|й|та)\\s+)?)що(?=$_wd)(\\p{L}+)'), (m) => '${m[1]}${m[2]}'),
    // "завтра так завтра": said twice.
    ('', _ci(r'(завтра|сьогодні|післязавтра)\s+(?:(?:так|ну|значить|е|от)\s+)?\1'), (m) => m[1]!),
    // "о 15 30" -> "о 15:30".
    (
      ' ', _ci(r'(о|об|в|у|на)\s+([01]?\d|2[0-3])\s+([0-5]\d)(?![:.\d])(?!\s*(?:січн|лютог|березн|квітн|травн|червн|липн|серпн|вересн|жовтн|листопад|грудн|хв|грн|грив|раз|шт|кг|км|люд|год|числ|відс|%|\p{L}+(?:ів|ок|ей|ць|их)(?!\p{L})))'),
      (m) => '${m[1]} ${m[2]}:${m[3]}',
    ),
    // "mon and wed" -> "every monday and wednesday": two days are a routine.
    (
      ' and ', _ci('(?:(?:on|every)\\s+)?(?<!\\p{L})($_enDay)\\s+and\\s+($_enDay)(?!\\p{L})'),
      (m) => 'every ${_fullEnDay(m[1]!)} and ${_fullEnDay(m[2]!)}',
    ),
    // "in a month", "in 2 weeks".
    (
      'in ', _ci(r'(?<!\p{L})in\s+(a|one|two|three|\d{1,2})\s+(week|month)s?(?!\p{L})'),
      (m) {
        final n = const {'a': 1, 'one': 1, 'two': 2, 'three': 3}[m[1]!.toLowerCase()] ??
            int.parse(m[1]!);
        final week = m[2]!.toLowerCase() == 'week';
        return 'через ${n == 1 ? '' : '$n '}'
            '${n == 1 ? (week ? 'тиждень' : 'місяць') : (week ? 'тижнів' : 'місяців')}';
      },
    ),
    // "deadline February 20" -> "by 20 ...".
    ('deadline', _ci('deadline\\s+(?:is\\s+|on\\s+)?(?=\\d{1,2}\\s+(?:$_months)|(?:mon|tues|wednes|thurs|fri|satur|sun)day)'), (m) => 'deadline by '),
    // "за п'ять шоста", "без п'ятнадцяти сьома" -> "о 5:55", "о 6:45".
    (
      ' ', _ci("(?:за|без)\\s+($_minutes)(?:\\s+хвилин)?\\s+(?:([\\p{L}'’ʼ]+[ая])|(\\d{1,2})(?=\\s*(?:\$|,|\\p{L}+т[иь](?!\\p{L}))))"),
      (m) {
        final h = m[2] == null ? int.parse(m[3]!) : _ordinalHour(m[2]!);
        final min = _minutesOf(m[1]!);
        return h == null || h > 24 || min == null
            ? m[0]!
            : 'о ${h == 1 ? 12 : h - 1}:${60 - min}';
      },
    ),
    // "десять по четвертій" -> "о 4:10"; "п'ять хвилин на шосту" -> "о 5:05".
    (
      ' по ', _ci("(?:о\\s+)?($_minutes)(?:\\s+хвилин)?\\s+по\\s+([\\p{L}'’ʼ]+ій)"),
      (m) {
        final h = _ordinalHour(m[2]!), min = _minutesOf(m[1]!);
        return h == null || min == null
            ? m[0]!
            : 'о $h:${min.toString().padLeft(2, '0')}';
      },
    ),
    (
      ' на ', _ci("(?:о\\s+)?($_minutes)(?:(?<=чверть)|\\s+хвилин)\\s+на\\s+([\\p{L}'’ʼ]+[ую])"),
      (m) {
        final h = _ordinalHour(m[2]!), min = _minutesOf(m[1]!);
        return h == null || min == null
            ? m[0]!
            : 'о ${h == 1 ? 12 : h - 1}:${min.toString().padLeft(2, '0')}';
      },
    ),
    // "біля одинадцятої", "близько 11" -> "о 11".
    (
      'л', _ci(r"(?:біля|близько|коло|ближче\s+до)\s+(?:(\d{1,2}(?::\d{2})?)(?!\s*\p{L}*(?:грн|грив|км|метр|шт|кг))|([\p{L}'’ʼ]+ої))"),
      (m) {
        final h = m[1] ?? _ordinalHour(m[2]!)?.toString();
        return h == null ? m[0]! : 'о $h';
      },
    ),
    // "на шосту тридцять" -> "о 6:30".
    (
      'на ', _ci("(?:на|о|об)\\s+([\\p{L}'’ʼ]+[ую])\\s+(${_minuteWords.keys.join('|')}|\\d{2})(?!\\s+(?:хвилин|грив|раз|шт))"),
      (m) {
        final h = _ordinalHour(m[1]!);
        return h == null ? m[0]! : _clock(h, m[2]);
      },
    ),
    // "підйом о 6 і одразу на вокзал": what comes next.
    ('разу', _ci(r'(?:,\s*)?(?:і|й|та|а)\s+(?:одразу|відразу)(?:\s+(?:ж|після\s+цього))?'), (m) => 'потім'),
    // "сніданок і на роботу": the way is an own item when no verb is before it.
    (
      ' ', _ci(r'(?:і|й|та|и)(?=\s+(?:(?:на|в|у|до)\s+(?:робот|навчан|вокзал|універ|школ|пари|тренуван|дач|рин|зал|магазин|аптек|банк|офіс|работ)|додому|домой)\p{L}*)'),
      (m) => _verb.hasMatch(m.input.substring(0, m.start)) ? m[0]! : 'потім',
    ),
    // "подзвонити хазяйці і сказати, що ...": one action.
    (
      ' ', _ci(r'((?:по|за)?(?:дзвонити|телефонувати)|написати|набрати)([^,;]*?\s)(і|й|та)(?=\s+(?:сказати|запитати|спитати|попросити|уточнити|нагадати|дізнатис[ья]|домовитис[ья]))'),
      (m) => '${m[1]}${m[2]}${m[3]}$_joint',
    ),
    // "а ще кожен вівторок басейн": the next item.
    (
      ' ще ', _ci(r'(?:а|і|й|та)\s+ще(?=\s+(?:кож|щод|щор|щов|щос|щоп|щот|щоч|щон|по\s|раз\s|двічі|тричі|через\s|звичк)\p{L}*)'),
      (m) => 'потім',
    ),
    ('починаючи', _ci(r'починаючи\s+(?:з|від)(?=\s+\d)'), (m) => 'о'),
    ('за ', _ci('за\\s+(пів\\s*години|годину|(?:$_numberWord|\\d+)\\s+(?:годин\\p{L}*|хвилин\\p{L}*))(?!\\s+(?:до|перед))'),
      (m) => 'через ${m[1]}'),
    ('', _ci('($_numberWord)\\s+(?:дні|днів|days)\\s+(?:на|a)\\s+(?:тиждень|week)'),
      (m) => '${m[1]} разів на тиждень'),
    ('другій половині', _ci(r'(?:в|у)\s+другій\s+половині\s+дня'), (m) => 'вдень'),
    ('першій половині', _ci(r'(?:в|у)\s+першій\s+половині\s+дня'), (m) => 'вранці'),
    ('с ', _ci(r'с(?=\s+\d{1,2}(?::\d{2})?\s+(?:до|по)\s+\d)'), (m) => 'з'),
    // "дедлайн по проєкту 30 грудня" -> "до 30 грудня".
    ('дедлайн', _ci('дедлайн([^,.]*?)\\s(?:на\\s+)?(\\d{1,2}(?:-?го)?\\s+(?:$_months))'),
      (m) => 'дедлайн${m[1]} до ${m[2]}'),
    (
      'at ', _ci('at\\s+(${_enHours.join('|')})(?=\\s+(?:am|pm|on|and|today|tomorrow|tonight|in\\s+the)(?!\\p{L})|\\s*[,.]|\\s*\$)'),
      (m) => 'at ${_enHours.indexOf(m[1]!.toLowerCase()) + 1}',
    ),
    (
      ' past ', _ci('(half|quarter)\\s+past\\s+(${_enHours.join('|')})'),
      (m) => '${m[1]} past ${_enHours.indexOf(m[2]!.toLowerCase()) + 1}',
    ),
    (
      'quarter to ', _ci('quarter\\s+to\\s+(${_enHours.join('|')})'),
      (m) => 'quarter to ${_enHours.indexOf(m[1]!.toLowerCase()) + 1}',
    ),
    ('half', _ci(r'half\s+past\s+(\d{1,2})'), (m) => '${m[1]}:30'),
    ('quarter', _ci(r'(?:a\s+)?quarter\s+past\s+(\d{1,2})'), (m) => '${m[1]}:15'),
    (
      'quarter', _ci(r'(?:a\s+)?quarter\s+to\s+(\d{1,2})'),
      (m) => '${(int.parse(m[1]!) + 10) % 12 + 1}:45',
    ),
    // "починається о 14:15, закінчується о 15:50" -> a range.
    (
      ' о ', _ci(r'(?:почина\p{L}*|початок)\s+о\s+(\d{1,2}(?::\d{2})?)\s*,?\s*(?:(?:і|й|та|а)\s+)?(?:закінчу\p{L}*|кінець)\s+о\s+(\d{1,2}(?::\d{2})?)'),
      (m) => 'з ${m[1]} до ${m[2]}',
    ),
    ('будильник', _ci(r'(?:постав|заведи|увімкни|включи)\p{L}*\s+будильник\s+на'), (m) => 'будильник о'),
    ('вихідн', _ci(r'(?:на|у|в)\s+(?:цих\s+|ці\s+|найближчі\s+|найближчих\s+)?вихідн(?:их|і)'), (m) => 'в суботу'),
    ('weekend', _ci(r'(?:this|on\s+the|at\s+the|over\s+the)\s+weekend'), (m) => 'on saturday'),
    ('then ', _ci(r',?\s*(?:and\s+)?(?<=\s)then(?=\s+\p{L})'), (m) => ' потім'),
    // "зробити три речі: ..." is a heading.
    (
      ' ', _ci('(?:(?:зробити|є|маю|купа|сделать)\\s+)?(?:$_numberWord|кілька|декілька|купу)\\s+(?:справ\\p{L}*|реч\\p{L}*|завдан\\p{L}*|дел\\p{L}*)\\s*:?(?=\\s+\\p{L}+ти(?!\\p{L}))'),
      (m) => ' ',
    ),
    // "через дві з половиною години" -> "через 150 хвилин".
    (
      'половиною', _ci('(?:через|за)\\s+($_numberWord)\\s+(?:години\\s+)?(?:з|і|та)\\s+половиною(?:\\s+годин\\p{L}*)?'),
      (m) => 'через ${(smallNumber(m[1]) ?? 1) * 60 + 30} хвилин',
    ),
  ];

  static final RegExp _morningSmall = RegExp(
    '(?<!\\p{L})(?:вранці|зранку)\\s+об?\\s+(${_smallHours.join('|')})(?!\\p{L})',
    caseSensitive: false,
    unicode: true,
  );
  static final RegExp _ordinalRange = RegExp(
    r"(?<!\p{L})(?:з|із|від)\s+([\p{L}'’ʼ]+ої)\s+(?:години\s+)?до\s+([\p{L}'’ʼ]+ої)(?:\s+години)?(?!\p{L})",
    caseSensitive: false,
    unicode: true,
  );
  static final RegExp _hourAndHalf = RegExp(
    r'(?:через|за)\s+(?:півтори\s+години|полтора\s+час\p{L}*|годину\s+(?:з|і|та)\s+половиною)',
    caseSensitive: false,
    unicode: true,
  );
  static final RegExp _hoursAndMinutes = RegExp(
    r'через\s+(?:(\d{1,2})\s+)?годин\p{L}*\s+(?:(?:і|та|й)\s+)?(\d{1,2})\s+(?:хвилин\p{L}*|хв)(?!\p{L})',
    caseSensitive: false,
    unicode: true,
  );
  static const _wd = r"(?:понеділ\p{L}*|вівтор\p{L}*|серед[иуа]|четвер(?!т)\p{L}*|п[ʼ’'`]?ятниц\p{L}*|субот(?!ник)\p{L}*|неділ[юяі])";
  static final RegExp _dayOfNextWeek = RegExp(
    r'(?<!\p{L})(?:(?:у|в|на)\s+)?('
    '$_wd'
    r')\s+наступного\s+тижня(?!\p{L})|'
    r'(?<!\p{L})наступного\s+тижня\s+(?:(?:у|в|на)\s+)?('
    '$_wd'
    r')(?!\p{L})',
    caseSensitive: false,
    unicode: true,
  );

  /// "ввечері о 9", "щовечора о 10": 21:00 and 22:00.
  static final RegExp _eveningHour = RegExp(
    r'(?<!\p{L})((?:щовечора|ввечері|увечері|(?:кожен|кожного)\s+веч[оі]ра?)'
    // Not over the next date: "щовечора йога і завтра о 11 масаж".
    r'(?:(?!\s(?:завтра|сьогодні|післязавтра|щоранку|щодня|зранку|вранці|потім|кож\p{L}+|(?:в|у)\s+\p{L}{4,})(?!\p{L}))[^,;.\d])*?\s(?:о|об|в|у)\s+)'
    r'(\d{1,2})((?::\d{2})?)(?!\d)(?!\s*(?:ранку|дня|ночі|вечора))',
    caseSensitive: false,
    unicode: true,
  );
  static final RegExp _hourThenEvening = RegExp(
    r'(?<!\p{L})((?:о|об|в|у)\s+)(\d{1,2})((?::\d{2})?)(\s+(?:ввечері|увечері|щовечора|вечора))(?!\p{L})',
    caseSensitive: false,
    unicode: true,
  );

  static String _eveningHours(String s) {
    String pm(Match m) {
      final h = int.parse(m[2]!);
      final tail = m.groupCount > 3 ? m[4]! : '';
      if (h < 4 || h > 11) return m[0]!;
      final min = m[3]!.isEmpty ? ':00' : m[3]!;
      return '${m[1]}${h + 12}$min$tail';
    }

    return s
        .replaceAllMapped(_eveningHour, pm)
        .replaceAllMapped(_hourThenEvening, pm);
  }

  static const _months = 'січня|лютого|березня|квітня|травня|червня|липня|серпня|вересня|жовтня|листопада|грудня';

  /// "25 грудня", "25-го грудня".
  static final RegExp _monthDate = RegExp(
    '(?<!\\d)(\\d{1,2})(?:-?го)?\\s+($_months)(?!\\p{L})(?:\\s+(20\\d{2})(?!\\d)(?:\\s*(?:року|р\\.))?)?',
    caseSensitive: false,
    unicode: true,
  );

  /// "наступного понеділка", "next Friday": that day of the next week.
  static final RegExp _inLong = _ci(
      '(?:через|за)\\s+(?:($_numberWord)\\s+)?(тиждень(?!\\s+(?:у|в|о|об)\\s)|тижні|тижнів|місяць|місяці|місяців)(?!\\s+до)');
  static final RegExp _monthDay = _ci(r'(\d{1,2})(?:-?го)?\s+числа');

  static final RegExp _nextWeekday = RegExp(
    r'(?<!\p{L})(?:(?:у|в)\s+)?(?:наступн\p{L}*|next)\s+(понеділ\p{L}*|вівтор\p{L}*|'
    r"серед[иуа]|четвер(?!т)\p{L}*|п[ʼ’'`]?ятниц\p{L}*|субот(?!ник)\p{L}*|неділ\p{L}*|"
    r'monday|tuesday|wednesday|thursday|friday|saturday|sunday)(?!\p{L})',
    caseSensitive: false,
    unicode: true,
  );

  /// Day [n] of the month [name] in [year]; without a year, next year when it
  /// has passed; null when the
  /// month has no such day.
  static DateTime? _dayOfMonth(String n, String name, DateTime today,
      [String? year]) {
    final month = _months.split('|').indexOf(name.toLowerCase()) + 1;
    final day = int.parse(n);
    var d = DateTime(year == null ? today.year : int.parse(year), month, day);
    if (year == null && d.isBefore(today)) d = DateTime(today.year + 1, month, day);
    return d.month == month && d.day == day ? d : null;
  }

  static const _enDay =
      '(?:mon|tue|tues|wed|thu|thur|thurs|fri|sat|sun)|(?:mon|tues|wednes|thurs|fri|satur|sun)day';

  static String _fullEnDay(String d) => const {
        'mo': 'monday',
        'tu': 'tuesday',
        'we': 'wednesday',
        'th': 'thursday',
        'fr': 'friday',
        'sa': 'saturday',
        'su': 'sunday',
      }[d.substring(0, 2).toLowerCase()]!;

  /// [n] months later; the 31st becomes the last day of a shorter month.
  static DateTime _addMonths(DateTime day, int n) {
    final last = DateTime(day.year, day.month + n + 1, 0).day;
    return DateTime(day.year, day.month + n, day.day < last ? day.day : last);
  }

  /// The exact date said in [text] ("25 грудня", "next Friday"), or null.
  static DateTime? _exactDate(String text, DateTime today) {
    final m = _monthDate.firstMatch(text);
    if (m != null) return _dayOfMonth(m[1]!, m[2]!, today, m[3]);
    // "через два тижні", "через місяць".
    final far = _inLong.firstMatch(text);
    if (far != null) {
      final n = far[1] == null ? 1 : smallNumber(far[1]) ?? 1;
      return far[2]!.startsWith('т')
          ? LogicalDateHelper.addDays(today, n * 7)
          : _addMonths(today, n);
    }
    // "10-го числа": this month, or the next one when it has passed.
    final n = int.tryParse(_monthDay.firstMatch(text)?[1] ?? '');
    if (n != null && n >= 1 && n <= 31) {
      final d = DateTime(today.year, today.month + (n < today.day ? 1 : 0), n);
      if (d.day == n) return d;
    }
    final w = _nextWeekday.firstMatch(text);
    if (w == null) return null;
    return LogicalDateHelper.addDays(
        today, 7 - today.weekday + _weekdayOf(w[1]!));
  }

  /// A clock time: "о 15", "в 15.00", "16:30", "5 pm", "at 6".
  static final RegExp timeAnchor = RegExp(
    r'(?<![\p{L}\d])(?:(?:о|об|в|у|at)\s+\d{1,2}(?:[:.]\d{2})?(?![\d\-])|'
    r'\d{1,2}[:.]\d{2}|\d{1,2}\s*(?:am|pm|a\.m|p\.m))',
    caseSensitive: false,
    unicode: true,
  );

  /// A separator between actions: a comma, "і/и/та/а/and", "потім/then".
  static final RegExp _actionSep = RegExp(
    r'\s*[,;]\s*(?:(?:і|и|та|а|and)\s+)?(?:(?:потім|потом|then)\s+)?|'
    r'\s+(?:(?:а|і|и|and)\s+)?(?:потім|потом|then)\s+|'
    r'\s+(?:і|и|та|а|and)\s+',
    caseSensitive: false,
    unicode: true,
  );

  /// A verb: an infinitive ("купити", "сходить") or a common English one.
  static final RegExp _verb = RegExp(
    r'(?<!\p{L})(?:(?=\p{L}+т[иь](?:с[ья])?(?!\p{L}))(?!(?:'
    '$_notVerbs'
    r')(?!\p{L}))(?<!(?<!\p{L})(?:від|для|до|без|біля|про|з|із|зі|у|в|на|за|по|під|над|перед|щодо|після|замість|крім|через|заради|проти|стосовно)\s)'
    r'(?:\p{L}*[аеиіїуюясзгй]ти|\p{L}*(?:[дтпжм]ер|б)ти|\p{L}*(?:бороти|молоти|полоти|колоти|пороти)|\p{L}{2,}(?:тись|тися|ться)|\p{L}{2,}(?<!с)ть|'
    r'(?:по|до|за|ви|пере|при|на|від|об|під|роз|про|с|з)?(?:їсть|сісти|пекти|лягти|бігти|могти|чистить|вести|нести|везти))|'
    // "куплю", "зроби": the first person and commands.
    r'(?:куп|зроб|подзвон|зателефон|запис|перевір|забер|віднес|приготу|вивч|приб|пом|поч|вин)(?:и|іть|ю|лю|у|ую|ери|ий|еси)|'
    r'піду|піди|поїду|поїдь|схожу|сходи|напишу|напиши|прочитаю|прочитай|відправлю|відправ|здам|оплачу|оплати|'
    r'(?:ис|за|на|до)?печь|(?:по)?мочь|(?:при)?лечь|сжечь|'
    r'buy|call|go|write|pay|send|meet|read|clean|cook|do|make|finish|submit|visit|get|fix|'
    r'take|pick|book|email|watch|study|walk|run|drink|wash|feed|invite|wrap|decorate|hire|pour|peel|boil|roast|grill|iron|knit|sew|mail|scan|donate|refill|replace|unpack|vote|rent|reserve|confirm|collect|translate|remove|wipe|sweep|mop|apply|register|compare|upload|transfer|sort|drop|grab|fill|change|tidy|vacuum|sign|schedule|organize|update|repair|install|cancel|charge|reply|bake|throw|order|return|prepare|check|text|water|pack|leave|wake|renew|return|plan|practice|learn|review|bring|print)(?!\p{L})',
    caseSensitive: false,
    unicode: true,
  );

  /// Nouns that end like a verb.
  static const _notVerbs =
      '\\p{L}*дцяти|квіти|зошити|ліміти|магніти|канати|формати|апарати|адвокати|солдати|контакти|елементи|діти|гості|білети|квитки|котлети|газети|пакети|букети|предмети|конспекти|проєкти|'
      'проекти|салати|томати|халати|автомати|дати(?!\\s+\\p{L})|цитати|карти|торти|концерти|десерти|шорти|'
      'реквізити|депозити|транзити|кабінети|буклети|банкети|дієти|монети|анкети|секрети|портрети|бюджети|'
      'комплекти|чати|лопати|сертифікати|дублікати|результати|депутати|кандидати|інститути|салюти|'
      'туристи|артисти|програмісти|юристи|мости|капусти|'
      'маршрути|фрукти|продукти|кредити|візити|мати|хати|плати|зарплати|п.яти|дев.яти|десяти|'
      'шести|семи|листи|тести|пости|тексти|тости|браслети|планшети|рецепти|спорти|'
      'п.ять|дев.ять|десять|дети|орести|яти|смерть|честь|шерсть|четверть|гість|опять|\\p{L}+(?:ість|ость)|\\p{L}*дцять|пам.ять|путь|мить|мережить|мать|кровать|тетрадь|'
      'здається|подобається|болить|кажется|називається|виявляється|область|площадь|лошадь|день|тінь|осінь|мазь|сіль|кишеть';

  /// Splits [part] into actions: each piece with its own time, verb or day
  /// part is an item ("о 16:30 англійська, о 18 тренування", "купити каву,
  /// ввечері спортзал"). A piece with none of them ("і Петром") stays with the
  /// piece before it, so a list is one item ("купити хліб, молоко і яйця").
  static List<String> splitByTimes(String part) {
    final pieces = <({int start, int end})>[];
    var start = 0;
    for (final m in _actionSep.allMatches(part)) {
      pieces.add((start: start, end: m.start));
      start = m.end;
    }
    if (pieces.isEmpty) return [part];
    pieces.add((start: start, end: part.length));
    bool joined(({int start, int end}) p) =>
        p.start > 0 && !part.substring(0, p.start).trimRight().endsWith(',');
    String text(({int start, int end}) p) =>
        part.substring(p.start, p.end).trim();
    // "до нотаріуса і ввечері до Олі": the day part starts an own item.
    final byDayPart = pieces.skip(1).any((p) =>
        (_dayPartWord.matchAsPrefix(text(p)) != null ||
            timeAnchor.matchAsPrefix(text(p)) != null) &&
        _hasContent(text(p)));
    // "концерт, викликати майстра": a verb after an event is a new item.
    final byVerb = pieces.length > 1 &&
        _namesEvent(text(pieces.first)) &&
        !_verb.hasMatch(text(pieces.first)) &&
        pieces.skip(1).any((p) =>
            _infinitive.matchAsPrefix(text(p)) != null && _hasContent(text(p)));
    if (!byDayPart && !byVerb && pieces.where((p) => _isAction(text(p))).length < 2) {
      return [part];
    }

    final groups = <({int start, int end})>[];
    for (final p in pieces) {
      final t = text(p);
      if (t.isEmpty) continue;
      if (groups.isNotEmpty &&
          (!_isAction(t) || _isListTail(text(groups.last), t, joined(p)))) {
        groups.last = (start: groups.last.start, end: p.end);
      } else {
        groups.add(p);
      }
    }
    return [for (final g in groups) text(g)];
  }

  /// "о 11 купити молоко і сир о 12 нарада": when every time leads its item,
  /// the times are cut first, so "сир" stays with "молоко".
  static List<String> _splitLeadingTimes(String part) {
    final times = timeAnchor.allMatches(part).toList();
    if (times.length < 2) return [part];
    for (var i = 0; i < times.length; i++) {
      final end = i + 1 < times.length ? times[i + 1].start : part.length;
      final said = part.substring(times[i].end, end);
      if (_nounAfter.matchAsPrefix(said) == null || !_hasContent(said)) {
        return [part];
      }
    }
    // "у четвер о 14": the date goes with its time.
    final dates = _dateWords.allMatches(part).toList();
    int start(Match t) {
      for (final d in dates) {
        if (d.end <= t.start && part.substring(d.end, t.start).trim().isEmpty) {
          return d.start;
        }
      }
      return t.start;
    }

    final head = part.substring(0, start(times.first));
    final own = _hasContent(head.replaceAll(_smallTalk, ' '));
    if (own && !_jointEnd.hasMatch(head)) return [part];
    final cuts = [if (own) 0, for (final t in times) start(t), part.length];
    if (!own) cuts[0] = 0;
    return [
      for (var i = 0; i + 1 < cuts.length; i++)
        part.substring(cuts[i], cuts[i + 1]).replaceFirst(_jointEnd, '').trim(),
    ];
  }

  static final RegExp _jointEnd = RegExp(
    r'(?:\s*[,.;]|\s+(?:і|й|та|и|а|потім|далі|and|then))+\s*$',
    caseSensitive: false,
    unicode: true,
  );

  /// An infinitive, not a command.
  static final RegExp _infinitive = RegExp(
    r'(?<!\p{L})(?=\p{L}+ти(?:с[ья])?(?!\p{L}))(?<!(?<!\p{L})(?:від|для|до|без|біля|про|з|із|зі|у|в|на|за|по|під|над|перед|щодо|після|замість|крім|через|заради|проти|стосовно)\s)(?!(?:'
    '$_notVerbs'
    r')(?!\p{L}))'
    r'(?:\p{L}*[аеиіїуюясзгй]ти|\p{L}*(?:[дтпжм]ер|б)ти|\p{L}*[пт]екти|\p{L}*[бпмк]ороти|\p{L}*(?:колоти|полоти|молоти)|\p{L}{3,}ти(?:сь|ся))(?!\p{L})',
    caseSensitive: false,
    unicode: true,
  );

  /// Verbs that take another verb: "сходити в магазин купити хліб",
  /// "попросити Олега надіслати файл" are one action.
  static final RegExp _leadsToVerb = RegExp(
    r'(?<!\p{L})(?:(?:с|за|при|по|пере|ви|під|до)?(?:ходити|йти|їхати|бігти|скочити|бігати)|піти|зустріти(?:сь|ся)|випустити|вивести|відпустити|запросити|покликати|кликати|повести|нагадувати|змусити|навчити|вчити(?:сь|ся)|допомагати|звикнути|перестати|продовжувати|мріяти|взятис[ья]|сісти|лягти|'
    r'(?:до)?помогти|(?:по)?просити|нагадати|сказати|дозволити|(?:на)?вчити\p{L}*|(?:за)?пропонувати|'
    r'домовити\p{L}*|звичк\p{L}*|почати|закінчити|забути|встигнути|спробувати|могти|хотіти|почина\p{L}*|'
    r'треба|потрібно|хочу|можна|маю|планую|буду|щоб|як|що|де|коли|не)(?!\p{L})',
    caseSensitive: false,
    unicode: true,
  );

  /// "сходити в магазин купити хліб" is one action, "сходити в магазин
  /// скасувати підписку" is two.
  static final RegExp _goes = _ci(
      r'(?:(?:с|за|при|по|пере|ви|під|до|з|об)?.?(?:ходити|йти|їхати|їздити|бігти|скочити|бігати|їжджати)|піти|прийти|зайти|вийти|підійти)');
  static final RegExp _cooksItself =
      _ci(r'(?:по|за)?ставити[^,]*\p{L}(?:итис[ья]|атис[ья])');
  /// "прибрати | випрати штори".
  static final RegExp _needsNoObject = _ci(
      r'прибрати(?:с[ья])?|прибирати|поїсти|пообідати|повечеряти|поснідати|поспати|виспатис[ья]|відпочити|помитис[ья]|погуляти|потренуватис[ья]');
  static final RegExp _purpose = _ci(
      r'(?:за|при|до)?купити|придбати|(?:за|ві[дп]і?|пере|роз)?брати|взяти|узяти|(?:від|пере|з)?дати|отримати|замовити|(?:по|об|з)міняти|зняти|'
      r'(?:о|с|за)?платити|покласти|(?:по)?дивити\p{L}*|глянути|привітати|(?:від|про)відати|(?:до)?помогти|зустріти\p{L}*|(?:по|ви)?гуляти|прогулятис[ья]|'
      r'(?:по|ви)?пити|(?:по)?їсти|(?:по)?обідати|(?:по)?вечеряти|(?:по)?грати|(?:по)?плавати|(?:по)?тренувати\p{L}*|(?:від|по)?святкувати|(?:по)?спати|записати\p{L}*|віднести|відвезти|повернути|поговорити|дізнати\p{L}*|показати\p{L}*|(?:від)?почи\p{L}*');

  /// Speech with no commas: "о 10 зустріч о 12 обід", "помити посуд
  /// прибрати кімнату".
  static List<String> _splitRunOn(String part) {
    for (final m in _newThought.allMatches(part)) {
      final head = part.substring(0, m.start);
      if (_isAction(head) &&
          _hasContent(head.replaceAll(_smallTalk, ' ')) &&
          !_asksWhat.hasMatch(head)) {
        return [
          ..._splitRunOn(head.trim()),
          ..._splitRunOn(part.substring(m.end).trim()),
        ];
      }
    }
    final bare = _dayPartNoun.firstMatch(part);
    if (bare != null &&
        !VoiceRules.hasRepeatIntent(part) &&
        // "подивитись ввечері фільм" is one action.
        !_endsWithVerb(part.substring(0, bare.start)) &&
        !timeAnchor.hasMatch(part.substring(bare.start)) &&
        _hasContent(part.substring(0, bare.start))) {
      return [
        ..._splitRunOn(part.substring(0, bare.start)),
        part.substring(bare.start).trim(),
      ];
    }
    final byDate = _cutByDates(part);
    if (byDate.length > 1) return [for (final p in byDate) ..._splitRunOn(p)];
    final atEvent = _afterEventTime.firstMatch(part);
    if (atEvent != null) {
      final head = part.substring(0, atEvent.start);
      if (_hasContent(head) &&
          !timeAnchor.hasMatch(head) &&
          !VoiceRules.hasRepeatIntent(head) &&
          (_eventNoun.hasMatch(head) || _namesEvent(head)) && !_verb.hasMatch(head)) {
        return [
          part.substring(0, atEvent.end).trim(),
          ..._splitRunOn(part.substring(atEvent.end).trim()),
        ];
      }
    }
    // "о 14 весілля друзів | купити костюм": the event is said first.
    final lead = _timeThenEvent.firstMatch(part);
    if (lead != null) {
      final act = _infinitive.firstMatch(part.substring(lead.end));
      if (act != null) {
        final head = part.substring(0, lead.end + act.start);
        if (!_leadsToVerb.hasMatch(head) &&
            timeAnchor.allMatches(part).length == 1) {
          return [
            head.trim(),
            ..._splitRunOn(part.substring(lead.end + act.start).trim()),
          ];
        }
      }
    }
    final cuts = <int>[];
    final times = timeAnchor.allMatches(part).toList();
    if (times.length > 1) {
      bool gap(int a, int b) => _hasContent(part.substring(a, b));
      final between = [
        for (var i = 1; i < times.length; i++) gap(times[i - 1].end, times[i].start),
      ].every((x) => x);
      if (between) {
        final head = _hasContent(
            part.substring(0, times.first.start).replaceAll(_smallTalk, ' '));
        final tail = gap(times.last.end, part.length);
        final named = times.every((m) =>
            _nounAfter.matchAsPrefix(part.substring(m.end)) != null);
        if (head && tail && named) {
          // "відвезти малого | о 10 стоматолог | о 13 обід".
          cuts.addAll(times.map((m) => m.start));
        } else if (!head && tail) {
          cuts.addAll(times.skip(1).map((m) => m.start));
        } else if (head && !tail) {
          for (final m in times.take(times.length - 1)) {
            final part0 = _afterTime.matchAsPrefix(part, m.end);
            cuts.add(part0?.end ?? m.end);
          }
        }
      }
    }
    // "здати лабу | о 15 тренування", "через годину зустріч | о 15 масаж".
    final headText = times.isEmpty
        ? ''
        : part
            .substring(0, times.first.start)
            .replaceAll(inHoursRe, ' ')
            .replaceAll(_inDaysRegex, ' ')
            .trim();
    if (times.length == 1 &&
        _eventStart.matchAsPrefix(part.substring(times.first.end)) != null &&
        (_verbAndObject(part.substring(0, times.first.start)) ||
            (_namesEvent(headText) || _firstDo.hasMatch(headText)) &&
                !_whenHead.hasMatch(headText))) {
      // "... | завтра о 10 ветеринар": the date goes with the time.
      final time = times.first.start;
      final date = _dateWords.allMatches(part).where((m) =>
          m.end <= time &&
          part.substring(m.end, time).trim().isEmpty &&
          _hasContent(part.substring(0, m.start)));
      cuts.add(date.isEmpty ? time : date.first.start);
    }
    // One pattern may match a word of the other: each place counts once.
    final verbs = {
      for (final m in _ruInfinitive.allMatches(part)) m.start: m,
      for (final m in _infinitive.allMatches(part)) m.start: m,
    }.values.toList()
      ..sort((a, b) => a.start - b.start);
    if (cuts.isEmpty && verbs.length > 1) {
      for (var i = 1; i < verbs.length; i++) {
        final before = part.substring(verbs[i - 1].start, verbs[i].start);
        final object = part.substring(verbs[i - 1].end, verbs[i].start);
        // "покласти малу спати": not a new item.
        if (verbs[i][0]!.toLowerCase() == 'спати' ||
            _cooksItself.hasMatch(before + verbs[i][0]!) ||
            (_goes.hasMatch(before)
                ? _purpose.hasMatch(verbs[i][0]!)
                : _leadsToVerb.hasMatch(before)) ||
            _actionSep.hasMatch(object) ||
            object.contains(_joint) ||
            !_hasContent(object) &&
                !_needsNoObject.hasMatch(verbs[i - 1][0]!) &&
                !(timeAnchor.hasMatch(object) &&
                    _hasContent(part.substring(0, verbs[i - 1].start)))) {
          continue;
        }
        cuts.add(verbs[i].start);
      }
    }
    if (cuts.isEmpty) return [part];
    final out = <String>[];
    var from = 0;
    for (final c in [...cuts, part.length]) {
      final t = part.substring(from, c).trim();
      if (t.isNotEmpty) out.add(t);
      from = c;
    }
    return out;
  }

  /// "співбесіда о 10 | треба підготувати резюме", "о 10 рев'ю | після обіду
  /// дописати звіт": a new action with no comma before it.
  static final RegExp _newThought = RegExp(
    // "... | з математики в мене треба зробити".
    r'\s+(?=(?:з|із|по)\s+\p{L}{4,}\s+(?:(?:(?:в|у)\s+мене|мені|ще)\s+)*(?:треба|потрібно|надо|нужно)\s)|'
    r"\s+(?:(?:мені|ще|тож|тому)\s+)*(?:треба|потрібно|надо|нужно)\s+(?:ще\s+|буде\s+)?(?=\p{L}+т[иь](?:с[ья])?(?!\p{L}))|"
    r'\s+(?=не\s+забу(?:ти|дь)(?!\p{L}))|'
    r'\s+(?=(?:після\s+(?:обіду|роботи|пар|школи)|ввечері|увечері|вдень)\s+\p{L}+ти(?:с[ья])?(?!\p{L}))',
    caseSensitive: false,
    unicode: true,
  );

  /// "матч о 19:00 | купити чіпси": an event, its time, then an action.
  static final RegExp _afterEventTime = RegExp(
    r'(?:о|об|в|у|на)\s+\d{1,2}(?::\d{2})?(?:\s+(?:ранку|дня|вечора))?\s+(?=\p{L}+ти(?:с[ья])?(?!\p{L}))',
    caseSensitive: false,
    unicode: true,
  );

  static bool _endsWithVerb(String head) {
    final h = head.trimRight();
    return _verb.allMatches(h).any((m) => m.end == h.length);
  }

  /// "кіно | ввечері бар": not before "в парку", "з Катею".
  static final RegExp _dayPartNoun = RegExp(
    r'\s+(?=(?:ввечері|увечері|вранці|зранку|вечором)\s+(?!(?:в|у|на|з|із|до|по|о|об|для|під|і|та|й|біля|разом|сьогодні|завтра|натщ\p{L}*)(?!\p{L}))\p{L}{3,}(?:\s|$))',
    caseSensitive: false,
    unicode: true,
  );

  /// "в п'ятницю кіно в суботу театр", "сьогодні купити квіти завтра
  /// привітати вчительку": each date starts an item.
  static List<String> _cutByDates(String part) {
    final open = _leadOpeners.matchAsPrefix(part)?.end ?? 0;
    // A date, a deadline, a repetition or "через годину": each is a mark.
    final marks = [
      for (final m in _dateWords.allMatches(part))
        if (m.start <= open || !_onDay.hasMatch(m[0]!)) m,
      ..._deadlineRe.allMatches(part),
      ...inHoursRe.allMatches(part),
      ...VoiceRules.repeats(part),
    ]..sort((a, b) => a.start - b.start);
    final dates = <Match>[];
    Match? atEnd;
    for (final m in marks) {
      if (m.start > open && !_hasContent(part.substring(m.end))) {
        atEnd ??= m;
        continue;
      }
      // "щотижня в неділю": two marks of one item.
      if (dates.isNotEmpty &&
          (m.start < dates.last.end ||
              !_hasContent(part.substring(dates.last.end, m.start)))) {
        continue;
      }
      dates.add(m);
    }
    // "помити посуд | завтра викликати майстра | в суботу здати ключі".
    final late = dates.isNotEmpty &&
        dates.first.start > open &&
        _hasContent(part.substring(0, dates.first.start));
    if (dates.length < 2 || dates.first.start > open && !late) return [part];
    for (var i = 1; i < dates.length; i++) {
      final between = part.substring(dates[i - 1].end, dates[i].start);
      if (!_hasContent(between) ||
          _asksWhat.hasMatch(between) ||
          _actionSep.hasMatch(between)) {
        return [part];
      }
    }
    if (late && atEnd != null) return _cutAfterDates(part, [...dates, atEnd]);
    return [
      if (late) part.substring(0, dates.first.start).trim(),
      for (var i = 0; i < dates.length; i++)
        part
            .substring(i == 0 && !late ? 0 : dates[i].start,
                i + 1 < dates.length ? dates[i + 1].start : part.length)
            .trim(),
    ];
  }

  /// "здати звіт завтра о 10 | купити хліб у суботу": the date closes the item.
  static List<String> _cutAfterDates(String part, List<Match> dates) {
    final out = <String>[];
    var from = 0;
    for (final m in dates.take(dates.length - 1)) {
      final time = _timeRight.matchAsPrefix(part, m.end);
      final end = time?.end ?? m.end;
      out.add(part.substring(from, end).trim());
      from = end;
    }
    return [...out, part.substring(from).trim()];
  }

  static final RegExp _timeRight = RegExp(
    r'\s+(?:о|об|в|у|at)\s+\d{1,2}(?::\d{2})?(?:\s+(?:ранку|дня|вечора|am|pm))?(?![\d\p{L}])',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _onDay = _ci(r'(?:на|з|до)\s+\p{L}+');

  static final RegExp _timeThenEvent = RegExp(
    r'(?:^|\s)(?:о|об|в|у|на)\s+\d{1,2}(?::\d{2})?\s+(?:(?:ранку|дня|вечора)\s+)?'
    r'(?:(?!\p{L}+ти(?!\p{L}))[\p{L}-]+\s+){0,2}'
    r'(?:зустріч|тренування|нарада|обід|вечеря|концерт|весілля|хрестини|матч|вистава|день\s+народження|ювілей|корпоратив|'
    r'співбесіда|екскурсія|прийом|масаж|манікюр|стоматолог|лікар|футбол|кіно|театр|басейн|йога|збори|вебінар|фотосесія|рейс|потяг|поїзд|літак|автобус)(?!\p{L})',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _smallTalk = _ci('ну|потім|далі|також|спочатку|спершу|тоді|коротше|короче|мені|мне|я|ще|еще|так|значить|слухай|нас|мене|мій|маю|от|ось|і|а|же|ж|ой|блін|чорт|взагалі|там|уже|вже|нарешті|точно|давай|добре|окей|ага|мабуть|здається|знаєш|типу|блин|хочу|треба|потрібно|надо|нужно|буде|мушу|маю|терміново|обов.язково|напевно|напевне|взагалі|забув|забула|згадав|згадала|дивись|привіт|речі|до|що|(?:в|у)\\s+(?:мене|нас)');

  /// "фотосесія", "завтра оглядини": a noun in the first form leads.
  static bool _namesEvent(String head) {
    final s = head
        .replaceAll(_dateWords, ' ')
        .replaceAll(_smallTalk, ' ')
        .replaceAll(_dayPartWord, ' ')
        .trim();
    return _firstForm.hasMatch(s) && !_command.hasMatch(s);
  }

  static final RegExp _command = _ci(
      r'(?:нагад|постав|встанов|запи[шс]|дода|створ|внес|запланов|заплану|напомн)\p{L}*|(?!кіно|кино)\p{L}+(?:ли|но|ше|ай|ий|єш|еш|иш|сь|ив|ав|ла)|будь|ласка');

  static final RegExp _firstForm = RegExp(
    r'^(?!(?:в|у|на|з|із|до|по|для|від|про|о|об|за)(?!\p{L}))(?:\p{L}{2,}[^іую\s\d]|гості|танці|курси|змії|серії|лекції|покупці)(?:\s|$)',
    caseSensitive: false,
    unicode: true,
  );

  /// "все лежить": a statement, not a request ("-ть" is also the Russian
  /// infinitive, so Ukrainian letters decide).
  static bool tellsState(String said) =>
      (_ukLetter.hasMatch(said) || _manyDo.hasMatch(said)) &&
      _tellsState(canonical(said));
  static bool _tellsState(String text) =>
      _stateVerb.hasMatch(text.replaceAll(_filler, ' ')) &&
      !_whenSaid.hasMatch(text) &&
      !_numberEnd.hasMatch(text) &&
      !_infinitive.hasMatch(text) &&
      !timeAnchor.hasMatch(text) &&
      !_hasOwnDate(text);
  static final RegExp _filler = _ci('значить|здається|кажуть|мабуть');
  static final RegExp _whenSaid = _ci(r"об?\s+[\p{L}'’ʼ]+ій|на\s+(?:перш|друг|трет|четверт|п.ят|шост|сьом|восьм|дев.ят|десят|одинадцят|дванадцят)\p{L}+|через\s.*|за\s+(?:годин|хвилин)\p{L}*");
  static final RegExp _numberEnd =
      RegExp(r"дцять|десять|(?<!\p{L})п['’ʼ]?ять|\d", caseSensitive: false, unicode: true);
  static final RegExp _stateVerb = RegExp(
    r'(?<=\s)\p{L}{2,}(?:[иїюяау]ть|ає|ує|ює|іє)(?!\p{L})|'
    r'(?<!\p{L})\p{L}{2,}(?:ють|їть|ється|їться|еться|иться|ються|яться|уться|лися|лись|лася|лась|лося|лось)(?!\p{L})',
    caseSensitive: false,
    unicode: true,
  );
  static final RegExp _manyDo = _ci(r'\p{L}{2,}[аяуює]ють');
  static final RegExp _ukLetter = RegExp('[іїєґ]', caseSensitive: false);

  /// Words after which "треба" goes on with the same thought.
  static final RegExp _asksWhat =
      _ci('що|щоб|як|який|яка|яке|які|яку|бо|де|коли|якщо|що\\p{L}*|нагадай|нагадати|запиши');

  /// After a time: a word that is not a preposition.
  static final RegExp _nounAfter = RegExp(
    r'(?:\s+(?:ранку|дня|вечора))?\s+(?!(?:в|у|на|з|із|зі|до|по|для|від|про|о|об|за|біля|і|та|й|а|или|чи|або)(?!\p{L}))\p{L}{2,}',
    caseSensitive: false,
    unicode: true,
  );
  static final RegExp _eventStart = RegExp(
    r'(?:\s+(?:ранку|дня|вечора))?\s+(?:зустріч|тренування|нарада|обід|вечеря|сніданок|концерт|весілля|матч|вистава|співбесіда|екскурсія|'
    r'прийом|масаж|манікюр|стоматолог|лікар|футбол|кіно|театр|басейн|йога|збори|вебінар|стрижка|дзвінок|репетиція|урок|спортзал|зал|ветеринар|педіатр|окуліст|терапевт|хірург|логопед|репетитор|психолог|перукар|косметолог|майстер|нотаріус|юрист|'
    r'презентація|консультація|стендап|планірка|ретро|мітинг|вечірка|корпоратив|день\s+народження|хрестини|побачення|прогулянка|пробіжка|перемовини|техогляд|гості|ринок|базар|церква|служба|хор|шахи|танці|аптека|пошта|банк|суд|баня|сауна|каток|цирк|спектакль|футзал|'
    r'комісія|секція|гурток|екзамен|іспит|лекція|пара|педикюр|окуліст|кава|шашлики|прибирання|прання|вистава|ювілей|зал|секция|гости|рынок|суд|экзамен|репетиция|'
    r'встреча|тренировка|ужин|обед|завтрак|врач|кино|бассейн|собрание|массаж|маникюр|стрижка|созвон|концерт)(?!\p{L})',
    caseSensitive: false,
    unicode: true,
  );
  /// "спершу школу | о 14 репетитор".
  static final RegExp _firstDo =
      _ci(r'(?:спершу|спочатку|потім|сначала)\s+(?!(?:в|у|на|до|з|о|об)(?!\p{L}))\p{L}{3,}');
  static final RegExp _whenHead =
      _ci(r'після|до|через|перед|за|сказа\p{L}+|забу\p{L}+|после|нагада\p{L}+|запи\p{L}+');
  static bool _verbAndObject(String head) {
    final v = _verb.firstMatch(head);
    return v != null && _hasContent(head.substring(v.end));
  }

  /// Everyday Russian infinitives: "купить хлеб забрать посылку".
  static final RegExp _ruInfinitive = _ci(
      r'купить|забрать|позвонить|сделать|помыть|убрать|отвезти|отправить|написать|сдать|взять|заехать|оплатить|приготовить|постирать|'
      r'погладить|вынести|полить|накормить|погулять|прочитать|посмотреть|встретить|заказать|починить|поменять|проверить|отдать|вернуть|подготовить|вызвать|выгулять');

  static final RegExp _afterTime = RegExp(
    r'\s+(?:ранку|дня|вечора|ночі|ввечері|вранці)(?!\p{L})',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _pmWord = _ci('вечора|дня');

  static bool _isAction(String s) =>
      !_subordinate.hasMatch(s) &&
      (timeAnchor.hasMatch(s) ||
          _verb.hasMatch(s) ||
          _startsWithWhen(s) ||
          _enAction.hasMatch(s) ||
          VoiceRules.leadingRepeat(s) != null) &&
      _hasContent(s);

  /// "wrap it", "iron the shirt".
  static final RegExp _enAction = RegExp(
    r'^[a-z]+\s+(?:it|them|the|my|a|an|him|her)(?![a-z])',
    caseSensitive: false,
  );

  /// "купити хліб і яйця о 18", "зустрітися з Аліною та Марком о 17": the
  /// time is about the whole list.
  static bool _isListTail(String before, String t, bool joined) =>
      timeAnchor.hasMatch(t) &&
      (joined ? _verb : _shopping).hasMatch(before) &&
      !timeAnchor.hasMatch(before) &&
      !_verb.hasMatch(t) &&
      !_startsWithWhen(t) &&
      !timeAnchor.hasMatch(t.split(' ').take(2).join(' ')) &&
      !_eventNoun.hasMatch(t);

  static final RegExp _shopping = RegExp(
    r'(?<!\p{L})(?:куп\p{L}+|взяти|замовити|забрати|придбати|buy|order|get|pick)(?!\p{L})',
    caseSensitive: false,
    unicode: true,
  );
  static final RegExp _eventNoun = RegExp(
    r'(?<!\p{L})(?:зустріч|тренуван|нарад|обід|вечер|сніданок|дзвінок|пара|лекці|співбесід|'
    r'робот|іспит|екзамен|рейс|поїзд|потяг|матч|футбол|консультац|прийом|курс|йога|масаж|збори|весіл|хрестин|матч|стрім|репетиц|вистав|презентац|демо|стендап|синк|служб|ярмар|ювіле|випускн|гурток|'
    r'вебінар|кол+|планірк|вечірк|гра|сеанс|вистава|день|сон|душ|пробіжк|прогулянк|басейн|'
    r'лікар|стоматолог|урок|занят|спортзал|зал|кіно|концерт|репетитор|манікюр|стрижк|'
    r'meeting|gym|lunch|dinner|call|class|workout|doctor|dentist)',
    caseSensitive: false,
    unicode: true,
  );

  /// "щоб лікувати кота", "який треба здати": a part of the item before it.
  static final RegExp _subordinate = RegExp(
    r'^(?:щоб\p{L}*|який|яка|яке|які|яку|якого|що|чтобы|который|бо|тому\s+що|якщо|коли|де|'
    r'because|which|that|so\s+that|if|when)(?!\p{L})',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _dayPartWord = RegExp(
    r'(?<!\p{L})(?:ввечері|увечері|вранці|зранку|вдень|удень|вночі|уночі|tonight|'
    r'in\s+the\s+(?:morning|evening|afternoon))(?!\p{L})',
    caseSensitive: false,
    unicode: true,
  );

  /// True when [s] starts with a date or a part of the day.
  static bool _startsWithWhen(String said) {
    final s = said.replaceFirst(_leadOpeners, '');
    return _dayPartWord.matchAsPrefix(s) != null ||
      _afterEvent.matchAsPrefix(s) != null ||
      _deadlineRe.matchAsPrefix(s) != null ||
      _dateWords.matchAsPrefix(s) != null;
  }

  /// "після футболу душ": an own action, not a list tail.
  static final RegExp _afterEvent = RegExp(
    r'після\s+(?!цього|того|чого)\p{L}+\s+(?=\p{L}{3})',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _whenOnly = RegExp(
    r'(?<!\p{L})(?:о|об|в|у|на|і|та|а|чи|або|or|по|з|до|at|on|and|дня|ранку|вечора|ночі|годин\p{L}*|'
    r'кож\p{L}+|every|am|pm)(?!\p{L})|[^\p{L}\d]+',
    caseSensitive: false,
    unicode: true,
  );
  static final RegExp _anyWeekday = RegExp(
    '(?<!\\p{L})(?:$_wd|четвергах|(?:mon|tues|wednes|thurs|fri|satur|sun)days?)(?!\\p{L})',
    caseSensitive: false,
    unicode: true,
  );

  /// False when [s] says only when ("о 15:00", "четвергах о 19:00").
  static bool _hasContent(String s) => VoiceRules.withoutRepeat(s)
      .replaceAll(_dateWords, ' ')
      .replaceAll(_anyWeekday, ' ')
      .replaceAll(timeAnchor, ' ')
      .replaceAll(_dayPartWord, ' ')
      .replaceAll(_whenOnly, '')
      .isNotEmpty;

  static const _dayWord =
      '(?:$_wd|сьогодні|завтра|післязавтра|monday|tuesday|wednesday|thursday|friday|saturday|sunday|today|tomorrow)';

  /// "у вівторок та четвер", "завтра і післязавтра": the same item on each day.
  static final RegExp _dayPair = RegExp(
    '(?<!\\p{L})(?:(?:у|в|на|on)\\s+)?$_dayWord'
    // "сьогодні завтра" with no joint is a slip, not two days.
    '(?:(?:\\s*,\\s*(?:(?:і|й|та|и|and)\\s+)?|\\s+(?:і|й|та|и|and)\\s+|(?<!сьогодні|завтра)\\s+)(?:(?:у|в|на|on)\\s+)?$_dayWord(?!\\p{L}))+',
    caseSensitive: false,
    unicode: true,
  );

  static const _clockWord =
      r'\d{1,2}(?:[:.]\d{2})?(?:\s+(?:ранку|дня|вечора|ночі|am|pm))?';

  /// "о 10 і о 15": the same item at each time.
  static final RegExp _timePair = RegExp(
    r'(?<![\p{L}\d])(?:о|об|в|у|at)\s+' + _clockWord +
    r'(?:(?:\s*(?:,|(?<=\s)(?:і|й|та|и|and)(?=\s))\s*(?:(?:о|об|в|у|at)\s+)?|\s+(?:о|об|at)\s+)' +
    _clockWord +
    r'(?![\d\p{L}]|\s*(?:хв|раз|год|шт|кг)))+',
    caseSensitive: false,
    unicode: true,
  );
  static final RegExp _pairSep = RegExp(
    '\\s*,\\s*(?:(?:і|й|та|и|and)\\s+)?|\\s+(?:і|й|та|и|and)\\s+|'
    '(?<=\\d|ранку|дня|вечора|am|pm)\\s+(?=(?:о|об|at)\\s+\\d)|'
    '(?<=\\p{L}{4})\\s+(?=(?:(?:у|в|на|on)\\s+)?$_dayWord)',
    caseSensitive: false,
    unicode: true,
  );
  static const _pairMark = '\u2063';

  /// Hides the separators inside "у вівторок та четвер" from the splitters.
  static String _markPairs(String text) {
    if (!_pairSep.hasMatch(text) || VoiceRules.hasRepeatIntent(text)) {
      return text;
    }
    String mark(Match m) {
      // "завтра, в середу": only words without an own action between them.
      final after = text.substring(m.end).trimLeft();
      if (after.isEmpty && m.start == 0) return m[0]!;
      return m[0]!.replaceAll(_pairSep, _pairMark);
    }

    return text
        .replaceAllMapped(_dayPair, mark)
        .replaceAllMapped(_timePair, mark);
  }

  static final RegExp _marked = RegExp(
    r'(?:(?:у|в|на|о|об|on|at)\s+)?[^\s\u2063]+(?:\s+(?:ранку|дня|вечора|ночі|am|pm))?'
    r'(?:\u2063(?:(?:у|в|на|о|об|on|at)\s+)?[^\s\u2063]+(?:\s+(?:ранку|дня|вечора|ночі|am|pm))?)+',
    caseSensitive: false,
    unicode: true,
  );
  static final RegExp _prep = RegExp(
    r'^(?:у|в|на|о|об|on|at)\s+',
    caseSensitive: false,
    unicode: true,
  );

  /// One text for each day or time of a marked pair.
  static List<String> _expandPairs(String part) {
    if (!part.contains(_pairMark)) return [part];
    final m = _marked.firstMatch(part);
    if (m == null) return [part];
    final words = m[0]!.split(_pairMark);
    final prep = _prep.stringMatch(words.first) ?? '';
    return [
      for (final w in words)
        ..._expandPairs(part.replaceRange(
            m.start,
            m.end,
            _prep.hasMatch(w) || _bareDay.hasMatch(w) ? w : '$prep$w')),
    ];
  }

  static final RegExp _bareDay = RegExp(
    r'^(?:сьогодні|завтра|післязавтра|today|tomorrow)$',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _dateWords = RegExp(
    r'(?<!\p{L})(?:\d{1,2}(?:-?го)?\s+(?:числа|'
    '(?:$_months)(?:\\s+20\\d{2}(?!\\d))?)|'
    r'(?:(?:у|в)\s+)?(?:наступн\p{L}*|next)\s+\p{L}+|'
    r'сьогодні|сегодня|післязавтра|послезавтра|завтра\p{L}*|'
    r'today|tonight|tomorrow|'
    r'(?:в|у|во|на|on)\s+(?:понеділ\p{L}*|вівтор\p{L}*|серед\p{L}*|четвер(?!т)\p{L}*|'
    r"п[ʼ’'`]?ятниц\p{L}*|субот(?!ник)\p{L}*|неділ\p{L}*|понедельник|вторник|сред\p{L}*|"
    r'пятниц\p{L}*|воскресень\p{L}*|monday|tuesday|wednesday|thursday|friday|'
    r'saturday|sunday))(?!\p{L})',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _leadOpeners = RegExp(
    r'^(?:(?:добав\p{L}*|додай|запиши|нагадай|напомни|будь\s+ласка|please|add|'
    r'мені|мне|я|ми|у\s+мене|у\s+нас|треба|потрібно|надо|нужно|хочу|маю|ну|так|слухай|'
    r'в\s+загальному|взагалі|дивись|значить|мабуть|думаю|можливо|може|стривай|ще|також|і|ж|точно|буде|напевно|терміново|обов.язково|мушу|не\s+забу\p{L}+|завдання|задачу|нагадування|створи|можеш|можна|нагадати|додати|забув|забула|згадав|згадала|до\s+речі|що|ой|ага|окей|добре|постав|заплануй|внеси|'
    r'коротше|короче|отже|а|планую|на(?!\s+(?:понед|вівт|сер|четв|п.?ятн|суб|нед)))[\s,]+)*',
    caseSensitive: false,
    unicode: true,
  );

  /// The date the text starts with ("завтра", "у середу", "tomorrow"), or null.
  static String? leadingDate(String text) {
    final rest = text
        .trim()
        .replaceFirst(_leadOpeners, '')
        .replaceFirst(_leadDayPart, '');
    return _dateWords.matchAsPrefix(rest)?.group(0);
  }

  static final RegExp _leadDayPart = RegExp(
    r'^(?:зранку|вранці|ввечері|увечері|вдень)\s+',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _pronoun = _ci('його|її|їх|him|her|it|them');

  static final RegExp _past = _ci(
      r'вчора|вчера|yesterday|я\s+(?:вже\s+|ще\s+|не\s+|дуже\s+|був\s+|була\s+)*\p{L}*(?:[аиіїуяо]в|[аиіуяо]ла|[аиіуяо]вся|[аиіуяо]лася|[аиіуяо]лась)');

  /// "треба, щоб я зателефонував".
  static final RegExp _wantsMe = _ci(r'щоб\s+я|чтобы\s+я');

  static final RegExp _pastHint =
      RegExp(r'вч[ое]ра|yesterday|я\s', caseSensitive: false);

  /// "я вже бігав", "мама вчора купила торт": the user tells, not asks.
  static bool tellsPast(String text) =>
      _pastHint.hasMatch(text) &&
      !_wantsMe.hasMatch(text) &&
      _past.hasMatch(text) && !_infinitive.hasMatch(text);

  /// "запиши мені в план", "дивись мені": no item in it.
  static final RegExp _onlyOrder = RegExp(
    r'^(?:(?:запиши|постав|додай|внеси|заплануй|створи|дивись|слухай|нагадай|запис\p{L}*|завдання|задач[ау]|нагадування|справа|справи|подія|ага|угу|окей|ок|добре|мені|нам|будь\s+ласка|'
    r'(?:в|у)\s+(?:план\p{L}*|календар|список|розклад)|ну|так|от|ось|а|і|ще|треба|потрібно|значить|коротше|в\s+загальному)(?:[\s,]+|$))+$',
    caseSensitive: false,
    unicode: true,
  );

  /// "потім ще", "а також": not a part of the title.
  static final RegExp _joinWords = RegExp(
    r'^(?:(?:а|і|й|та|ще|потім|далі|також|після\s+цього|після\s+того|наприкінці|спочатку|спершу|'
    r'потом|сначала|then|also|first|and)(?:\s+|$))+',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _thenWord = RegExp(
    r'^(?:(?:а|і|й|та|and)\s+)?(?:потім|далі|після\s+цього|після\s+того|потом|then)(?!\p{L})',
    caseSensitive: false,
    unicode: true,
  );

  /// "сьогодні лінивий день": told about today with no event, action or time.
  static bool tellsToday(String said) {
    if (!_todayWord.hasMatch(said)) return false;
    final t = canonical(said);
    if (_infinitive.hasMatch(t) ||
        _whenSaid.hasMatch(t) ||
        timeAnchor.hasMatch(t) ||
        inHoursRe.hasMatch(t) ||
        _doing.hasMatch(t)) {
      return false;
    }
    // Russian and English have their own verb forms.
    if (!_ukLetterIn(said) && _verb.hasMatch(said)) return false;
    // "сьогодні баня", "сьогодні ввечері настілки": a short name is a plan.
    final name = t
        .replaceAll(_dateWords, ' ')
        .replaceAll(_dayPartWord, ' ')
        .replaceAll(_smallTalk, ' ')
        .trim()
        .split(_spaces);
    if (name.length <= 3 &&
        !name.any(_mood.hasMatch) &&
        !_teller.hasMatch(name.join(' '))) {
      return false;
    }
    return !_eventToday.hasMatch(t);
  }

  /// "мама щоранку варить каву", "в неділю все зачинено": somebody does
  /// something or things are so, and no action is asked.
  static bool onlyStates(String said) {
    final t = canonical(said);
    if (!_finite.hasMatch(said) ||
        _infinitive.hasMatch(t) ||
        _whenSaid.hasMatch(t) ||
        timeAnchor.hasMatch(t) ||
        inHoursRe.hasMatch(t) ||
        _deadlineRe.hasMatch(t) ||
        _doing.hasMatch(t)) {
      return false;
    }
    return !t.contains('потім') &&
        (_ukLetterIn(said) ||
            _manyDo.hasMatch(said) ||
            _ukWord.hasMatch(said) ||
            !_verb.hasMatch(said));
  }

  /// A finite verb or a "-но/-то" state.
  static final RegExp _finite = RegExp(
    r'(?<=\s)(?!мабуть|путь|пам.ять|п.ять|дев.ять|\p{L}*дцять|десять|мить|\p{L}+(?:ість|ость)(?!\p{L}))\p{L}{2,}(?:[иїяюу]ть|[иїеєяю]ться|ає|яє|ує|ює|іє|аю|яю|ено|ано|ито|[ау]ла|ила|[иау]вся|[иау]лася|[иау]лось)(?!\p{L})',
    caseSensitive: false,
    unicode: true,
  );

  /// Ukrainian words with no letter of their own.
  static final RegExp _ukWord = _ci(
      r'що(?:ран|веч|дн|пон|вів|сер|чет|п|суб|нед|ноч|рок|тиж)\p{L}*|раніше|погано|завжди|знову|вже|ще|зараз|потроху');

  static bool _ukLetterIn(String s) =>
      _ukLetter.hasMatch(s.replaceAll(_todayWord, ' '));
  static final RegExp _mood = RegExp(
    r'^(?:(?!(?:лото|кіно|авто|метро|какао|танго|бюро|відео|фото|лего|сало|пиво|село|свято|місто|кардіо|вино|тісто|м.ясо|сіно)$)\p{L}*о|ніяк|навряд|супер|жах|капець|'
    r'\p{L}+(?:ий|ить|їть|ять|ють|уть|ять|ає|ує|ює|ала|ила|ли|чна|чні|сні|лива|ливі|ені|ані|ене|ане|чне|сте|пле|сне))$',
    caseSensitive: false,
    unicode: true,
  );

  /// Words of a story about today.
  static final RegExp _teller = _ci(
      r'is|was|came|went|ніби|наче|я|ми|ти|ви|він|вона|вони|мене|мені|нас|нам|всі|усі|все|усе|хтось|щось|ніхто|нічого|нема|немає|без|не|знову|такий|така|таке|як|вже|був|було|була|були|рік|геть|навіть|тільки|'
      r'^(?:в|у|на|за|під|над|біля|через|після)\s.*');
  static final RegExp _todayWord = _ci('сьогодні|сегодня|today');
  static final RegExp _doing = _ci(
      r'(?:куп|зроб|подзвон|зателефон|забер|запиш|приготу|поїд|пойд|зустрін|зустріч)\p{L}+|(?:піду|піди|їду|їдемо|йдемо|веду|везу|здаю|здаємо|маю|дати|моя\s+черга)');
  static final RegExp _eventToday = RegExp(
    r'(?<!\p{L})(?:\p{L}{3,}(?:ння|ття|ція|сія|ства|ство)|зустріч|нарад|обід|вечер[яі]|сніданок|дзвін|пар[аи]|лекці|співбесід|іспит|екзамен|рейс|поїзд|потяг|'
    r'матч|футбол|йог|масаж|збор|вебінар|мітинг|планірк|вечірк|вистав|душ|пробіжк|прогулянк|басейн|лікар|стоматолог|урок|спортзал|зал|кіно|концерт|'
    r'репетитор|манікюр|стрижк|день\s+народження|звіт|дедлайн|техогляд|доставк|переїзд|здач|гост|свят|театр|ремонт|візит|магазин|банк|пошт|аптек|'
    r'лаб|дз|мкр|контрольн|курсов|ужин|обед|врач|встреч|трениров|кино|meeting|gym|lunch|dinner|call|class|party)',
    caseSensitive: false,
    unicode: true,
  );

  static bool saysInfinitive(String text) => _infinitive.hasMatch(text);

  static bool _hasOwnDate(String text) =>
      _dateWords.hasMatch(text) || inHoursRe.hasMatch(text);

  /// True when [text] holds a verb ("доробити", "write").
  static bool hasVerb(String text) => _verb.hasMatch(text);

  /// Words that say what to do, not what about: two items that share only
  /// these are different things ("купити молоко", "купити хліб").
  static const _commonWords = {
    'сходити', 'піти', 'зробити', 'доробити',
    'потрібно', 'треба', 'мені', 'купити',
    'написати', 'подзвонити', 'прогулятись',
    'завтра', 'сьогодні', 'потім',
    'плані', 'годині', 'восьмій', 'сьомій', 'ранку', 'вечора',
  };

  /// Content words of a title as 5-letter stems ("магазину" -> "магаз").
  static Set<String> _contentStems(String title) => {
        for (final w in title.replaceFirst(_afterEvent, '').split(_re1))
          if (w.length >= 4 && !_commonWords.contains(w))
            w.length > 5 ? w.substring(0, 5) : w,
      };

  /// Splits compound utterances mixing plan items, tasks, habits, and KPI tasks
  /// while preserving single clauses that contain conversational pauses/fillers.
  static List<String> splitCompoundText(String text) {
    String normalized = text.trim();

    // Remove leading conversational / polite openers repeatedly so their trailing commas never cause false splits
    final leadingOpeners = _re2;
    for (var i = 0; i < 4; i++) {
      if (leadingOpeners.hasMatch(normalized)) {
        normalized = normalized.replaceFirst(leadingOpeners, '').trim();
      } else {
        break;
      }
    }

    // Collapse mid-clause parenthetical fillers (", будь ласка,", ", щоб я міг,", ", про те, щоб я", ", те що")
    // so internal commas inside a single thought do not split the clause in half.
    normalized = normalized.replaceAll(
      _re3,
      ' ',
    );
    normalized = normalized.replaceAll(
      _re4,
      ' ',
    );
    normalized = normalized.replaceAll(
      _re5,
      ' про те щоб ',
    );
    normalized = normalized.replaceAll(
      _re7,
      ' те що ',
    );
    normalized = normalized.replaceAll(
      _re8,
      ' щоб ',
    );
    normalized = normalized.replaceAll(
      _re9,
      ' ',
    );

    // 1. Hard structural delimiters: newlines, semicolons, ellipses (...), and sentence endings (. ! ?)
    normalized = normalized.replaceAll(
        _re10,
        '||SPLIT||');

    // 1b. Module/Section headers: "В плані на день", "В задачах", "В завданнях", "В розкладі", "В звичках"
    final sectionHeaderRegex = _re11;
    normalized = normalized.replaceAll(sectionHeaderRegex, '||SPLIT||');

    // 1c. Sequential transitions: "потім", "далі", "а на сьогодні", "а на завтра", "а на цей тиждень", "на цей тиждень"
    final transitionRegex = _re12;
    normalized = normalized.replaceAll(transitionRegex, '||SPLIT||');

    // 2. Explicit conjunctions introducing a typed entity ("і нову звичку", "та завдання", "and a habit")
    final typedConjunctionSplitters = [
      _re13,
    ];

    for (final s in typedConjunctionSplitters) {
      normalized = normalized.replaceAllMapped(s, (m) {
        final entityWord = (m.group(1) ?? '').toLowerCase();
        if (entityWord.startsWith('звичк') ||
            entityWord == 'habit') {
          return '||SPLIT||звичка ';
        }
        return '||SPLIT||завдання ';
      });
    }

    // 3. Conjunctions ("і", "та", "а", "а також", "потім", "and", "then") followed by an action verb,
    //    "мені потрібно/треба", imperative command, KPI marker, or time specifier.
    // clauseStarterPattern: see _clauseStarterPattern at the end of the file.

    final conjunctionClauseRegex = _re14;

    normalized = normalized.replaceAll(conjunctionClauseRegex, '||SPLIT||');

    // 4. Comma-separated clauses where the segment after comma starts with an action verb,
    //    time expression, KPI task marker, or habit marker.
    final commaClauseRegex = _re15;

    normalized = normalized.replaceAll(commaClauseRegex, '||SPLIT||');

    return normalized
        .split('||SPLIT||')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
  }

  /// "до пʼятниці", "до 25-го", "до кінця тижня", "by Friday".
  static final RegExp _deadlineRe = RegExp(
    r'(?<!\p{L})(?:до|by|until|till)\s+(?:'
    r'(?:кінця|конца|the\s+end\s+of)\s+(?:цього\s+|этого\s+|this\s+|the\s+)?(тижня|недели|week|місяця|месяца|month|дня|day|року|года|year|наступного\s+тижня|наступного\s+місяця|'
    '$_months)|'
    r'(?<md>\d{1,2})(?:-?го)?\s+(?<mon>січня|лютого|березня|квітня|травня|червня|липня|серпня|вересня|жовтня|листопада|грудня)(?:\s+(?<yr>20\d{2})(?!\d)(?:\s*(?:року|р\.))?)?|'
    r'(?<dom>\d{1,2})(?:-?(?:го|ого|е)|\s+числа|th|st|nd|rd)(?![\d:.])|'
    r"(?<wd>понеділка|вівторка|середи|четверга|п[ʼ’'`]?ятниці|суботи|неділі|понедельника|"
    r'вторника|среды|пятницы|субботы|воскресенья|monday|tuesday|wednesday|'
    r'thursday|friday|saturday|sunday)'
    r')(?!\p{L})',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _apostrophes = RegExp(r"[ʼ’'`]");

  static int _weekdayOf(String w) {
    final s = w.toLowerCase().replaceAll(_apostrophes, '');
    if (s.startsWith('пон') || s.startsWith('mon')) return 1;
    if (s.startsWith('вів') || s.startsWith('вто') || s.startsWith('tue')) return 2;
    if (s.startsWith('сер') || s.startsWith('сре') || s.startsWith('wed')) return 3;
    if (s.startsWith('чет') || s.startsWith('thu')) return 4;
    if (s.startsWith('пят') || s.startsWith('fri')) return 5;
    if (s.startsWith('суб') || s.startsWith('sat')) return 6;
    return 7;
  }

  /// The deadline said in [text] (end of that day) and its words, or null.
  static ({DateTime due, String phrase})? deadlineIn(
    String text,
    DateTime today,
  ) {
    final m = _deadlineRe.firstMatch(text);
    if (m == null) return null;
    DateTime day;
    if (m.namedGroup('md') != null) {
      final d = _dayOfMonth(m.namedGroup('md')!, m.namedGroup('mon')!, today,
          m.namedGroup('yr'));
      if (d == null) return null;
      day = d;
    } else if (m.group(1) != null) {
      final unit = m.group(1)!.toLowerCase();
      final inMonth = _months.split('|').indexOf(unit) + 1;
      if (inMonth > 0) {
        final year = inMonth < today.month ? today.year + 1 : today.year;
        day = DateTime(year, inMonth + 1, 0);
      } else if (unit.startsWith('рок') || unit.startsWith('год') || unit == 'year') {
        day = DateTime(today.year, 12, 31);
      } else if (unit.startsWith('наступ')) {
        day = unit.endsWith('тижня')
            ? LogicalDateHelper.addDays(today, 14 - today.weekday)
            : DateTime(today.year, today.month + 2, 0);
      } else if (unit.startsWith('д') || unit == 'day') {
        day = today;
      } else if (unit.startsWith('міс') || unit.startsWith('мес') ||
          unit == 'month') {
        day = DateTime(today.year, today.month + 1, 0);
      } else {
        day = LogicalDateHelper.addDays(today, (7 - today.weekday) % 7);
      }
    } else if (m.namedGroup('dom') != null) {
      final n = int.parse(m.namedGroup('dom')!);
      if (n < 1 || n > 31) return null;
      // The next month that has this day: February has no 31st.
      var month = today.month;
      do {
        day = DateTime(today.year, month++, n);
      } while (day.day != n || day.isBefore(today));
    } else {
      var ahead = (_weekdayOf(m.namedGroup('wd')!) - today.weekday) % 7;
      if (ahead == 0) ahead = 7;
      day = LogicalDateHelper.addDays(today, ahead);
    }
    return (
      due: DateTime(day.year, day.month, day.day, 23, 59),
      phrase: m.group(0)!,
    );
  }

  static final RegExp _startWords = RegExp(
    r'(?<!\p{L})(?:з\s+завтра\p{L}*(?:\s+дня)?|с\s+завтра\p{L}*(?:\s+дня)?|'
    r'from\s+tomorrow|remind\s+me\s+to)(?!\p{L})',
    caseSensitive: false,
    unicode: true,
  );

  /// Request and day-part words that are not part of a title.
  /// "в мене спортзал" -> "спортзал".
  static final RegExp _atMine = RegExp(
      r'^\s*(?:(?:завтра|сьогодні|післязавтра)\s+)?(?:в|у)\s+(?:мене|нас)(?!\p{L})',
      caseSensitive: false,
      unicode: true);

  /// "Я буду грати в баскетбол" -> "Грати в баскетбол"; "З математики в мене
  /// зробити" -> "З математики зробити".
  static String _withoutTeller(String title) {
    final t = title
        .replaceFirst(_tellerStart, '')
        .replaceAll(_tellerInside, ' ')
        .replaceFirst(_pairEnd, '')
        .trim();
    return t.isEmpty ? title : t[0].toUpperCase() + t.substring(1);
  }

  static final RegExp _tellerStart = RegExp(
    r'^(?:(?:я|ми|мені|нам|буду|будемо|буде|треба|потрібно|також|(?:у|в)\s+(?:мене|нас))\s+)+(?=\S)',
    caseSensitive: false,
    unicode: true,
  );
  static final RegExp _tellerInside = RegExp(
    r'\s+(?:(?:(?:у|в)\s+мене|мені|буде|треба|потрібно)\s+)+(?=\p{L}+ти(?:с[ья])?(?!\p{L}))',
    caseSensitive: false,
    unicode: true,
  );
  static final RegExp _pairEnd = RegExp(
    r"\s+на\s+(?:перш|друг|трет|четверт|п['’ʼ]?ят)\p{L}*\s+пар\p{L}+\s*$",
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _titleFillers = RegExp(
    r'(?<!\p{L})(?:добав\p{L}*|терміново|обов.язково|мушу|надо|нужно|не\s+забу\p{L}*|'
    r'ввечері|вранці|зранку|вдень|удень|вечора|ранку|вечером|утром)(?!\p{L})',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _spaces = RegExp(r'\s+');

  /// True when [t] is earlier today than now (a time before 05:00 is late
  /// night of this logical day, so it has not passed).
  static bool _timeHasPassed(_ParsedTimeInfo? t) {
    if (t == null) return false;
    // Minutes since the day start: at 04:59 every daytime hour has passed.
    final now = LogicalDateHelper.clock();
    return LogicalDateHelper.compareTimes(
            hhmm(t.hour, t.minute), hhmm(now.hour, now.minute)) <
        0;
  }

  static GeminiParsedItem? _parseSingle(
    String raw, {
    String targetUiLang = 'uk',
  }) {
    if (raw.trim().isEmpty) return null;
    // A deadline is read here; its words leave the date, time and title.
    final deadline = deadlineIn(raw, LogicalDateHelper.currentLogicalDate());
    if (deadline != null) {
      raw = raw.replaceFirst(deadline.phrase, ' ').replaceAll(_spaces, ' ').trim();
      if (raw.isEmpty) return null;
    }
    final lower = raw.toLowerCase();
    // Repetition or "звичка" -> habit (user's rule 2026-12-21).
    final isHabit = deadline == null &&
        (hasExplicitHabitKeyword(lower) || VoiceRules.hasRepeatIntent(lower));
    final baseLogicalDate = LogicalDateHelper.currentLogicalDate();
    final currentLogicalDate = LogicalDateHelper.formatKey(baseLogicalDate);
    final nextLogicalDate =
        LogicalDateHelper.formatKey(LogicalDateHelper.nextLogicalDate());

    // 1. Detect target date & explicit day of week (UA + EN)
    final explicitDayOfWeek = _extractDayOfWeek(lower);
    String targetDate = currentLogicalDate;
    final timeMatch = _extractTime(raw);
    final exact = isHabit ? null : _exactDate(lower, baseLogicalDate);
    if (exact != null) {
      targetDate = LogicalDateHelper.formatKey(exact);
    } else if (lower.contains('післязавтра') ||
        lower.contains('day after tomorrow')) {
      targetDate = LogicalDateHelper.formatKey(
          LogicalDateHelper.addDays(baseLogicalDate, 2));
    } else if (_tomorrowWord.hasMatch(lower) || _re16.hasMatch(lower)) {
      targetDate = nextLogicalDate;
    } else if (_inDaysRegex.firstMatch(lower) case final m?) {
      // "через 3 дні": the phrase is removed from the title, so the date
      // must move here, or the task lands on today.
      final n = smallNumber(m.group(1)) ?? 0;
      if (n > 0) {
        targetDate =
            LogicalDateHelper.formatKey(LogicalDateHelper.addDays(baseLogicalDate, n));
      }
    } else if (_inWeekRegex.hasMatch(lower)) {
      targetDate =
          LogicalDateHelper.formatKey(LogicalDateHelper.addDays(baseLogicalDate, 7));
    } else if (explicitDayOfWeek != null && !isHabit) {
      final targetWeekday = _dayAbbrToWeekday(explicitDayOfWeek);
      if (targetWeekday != null) {
        var daysAhead = (targetWeekday - baseLogicalDate.weekday) % 7;
        // Today's weekday: today, unless its time has passed (user's rule
        // 2026-12-21).
        if (daysAhead == 0 && _timeHasPassed(timeMatch)) daysAhead = 7;
        targetDate = LogicalDateHelper.formatKey(
            LogicalDateHelper.addDays(baseLogicalDate, daysAhead));
      }
    } else if (timeMatch?.day case final day?) {
      targetDate = LogicalDateHelper.formatKey(day);
    }

    // 2. Detect weekly flag (UA + EN) or if target date is after tomorrow
    final isExplicitWeekly = _re17.hasMatch(lower);
    final isBeyondTomorrow = targetDate.compareTo(nextLogicalDate) > 0;

    // 3. Detect priority (strictly default to low unless explicit urgency is stated)
    PriorityLevel priority = PriorityLevel.low;
    if (_re18.hasMatch(lower)) {
      priority = PriorityLevel.high;
    } else if (_re19.hasMatch(lower)) {
      priority = PriorityLevel.medium;
    }

    // 4. Detect alarm requirement (default ON unless explicitly disabled)
    final noAlarm = VoiceRules.noAlarmWords.hasMatch(lower);
    final alarmRequired = !noAlarm;

    // 5. Extract time / range
    DateTime? scheduledDateTime;
    int durationMinutes = 30;
    int? pairNumber;
    String? endTimeStr;

    final parsedLogicalDate = DateTime.tryParse(targetDate) ?? LogicalDateHelper.currentLogicalDate();
    if (timeMatch != null) {
      durationMinutes = timeMatch.durationMinutes;
      pairNumber = timeMatch.pairNumber;
      endTimeStr = timeMatch.endTimeStr;
      // A time before the day start (for example 00:30 or 03:00) belongs
      // to this logical day but to the next calendar date.
      final beforeDayStart =
          LogicalDateHelper.isBeforeDayStart(timeMatch.hour, timeMatch.minute);
      scheduledDateTime = DateTime(
        parsedLogicalDate.year,
        parsedLogicalDate.month,
        parsedLogicalDate.day + (beforeDayStart ? 1 : 0),
        timeMatch.hour,
        timeMatch.minute,
      );
    }

    // A deadline task has no clock time.
    if (deadline != null) scheduledDateTime = null;

    // 7. Extract KPI subject (canonical or custom) and classify KPI Task vs Plan vs Task
    // Note: KPI schedule lessons ('kpi_lesson') are fixed and never created via Voice Assistant.
    final matchedCanonicalSubject = extractKpiSubject(raw);
    final hasClockTime = scheduledDateTime != null && pairNumber == null;
    final isKpiTask = !isHabit &&
        _isKpiTaskIntent(
          lower,
          matchedCanonicalSubject,
          hasClockTime: hasClockTime,
        );

    String itemType;
    String? subjectName;
    String? lessonType;
    String? dayOfWeek;
    int? weekNumber;

    if (isHabit) {
      itemType = 'habit';
    } else if (isKpiTask) {
      itemType = 'kpi_task';
      subjectName = matchedCanonicalSubject ??
          _extractCustomSubject(raw) ??
          (targetUiLang == 'en' ? 'General (KPI)' : 'Загальне (КПІ)');
    } else if (scheduledDateTime != null) {
      // Strict time routing: time mentioned -> 'scheduled_event' (Розклад дня / План на день)
      itemType = 'scheduled_event';
    } else {
      // No time mentioned -> 'task' (Завдання)
      itemType = 'task';
    }

    final bool isWeekly =
        isExplicitWeekly || (isBeyondTomorrow && scheduledDateTime == null);

    // 8. Category & Clean Title localized to active UI language
    final category =
        isKpiTask ? 'Study' : (isHabit ? 'Health' : _detectCategory(lower));
    // The title drops repetition, start and request words.
    // Repetition first: "кожного ранку" must go as a whole.
    var titleSource = (isHabit ? VoiceRules.withoutRepeat(raw) : raw)
        .replaceAll(_startWords, ' ')
        .replaceAll(_titleFillers, ' ')
        .replaceFirst(_atMine, '');
    if (exact != null) {
      titleSource = titleSource
          .replaceAll(_monthDate, ' ')
          .replaceAll(_monthDay, ' ')
          .replaceAll(_inLong, ' ')
          .replaceAll(_nextWeekday, ' ');
    }
    var rawCleanTitle = _cleanTitle(
      titleSource.replaceAll(_spaces, ' ').trim(),
      itemType: itemType,
      subjectName: subjectName,
      uiLang: targetUiLang,
    );
    rawCleanTitle = _withoutTeller(rawCleanTitle);
    if (rawCleanTitle.endsWith('ставити') &&
        !rawCleanTitle.contains(' ') &&
        lower.contains('будильник')) {
      rawCleanTitle = '$rawCleanTitle будильник';
    }
    if (rawCleanTitle.isEmpty && pairNumber != null) {
      rawCleanTitle = targetUiLang == 'en' ? 'Class $pairNumber' : '$pairNumber пара';
    }
    if (rawCleanTitle.isEmpty) {
      if (scheduledDateTime == null || !lower.contains('будильник')) return null;
      rawCleanTitle = targetUiLang == 'en' ? 'Alarm' : 'Будильник';
    }
    final cleanTitle = localizeTitleForUi(rawCleanTitle, targetUiLang);

    // A dated task is due at the end of its day; "на цей тиждень" in 7 days.
    final resolvedDeadline = deadline?.due ?? scheduledDateTime ??
        (isExplicitWeekly
            ? LogicalDateHelper.addDays(parsedLogicalDate, 7)
            : (isKpiTask
                ? DateTime(parsedLogicalDate.year, parsedLogicalDate.month,
                    parsedLogicalDate.day, 23, 59)
                : (targetDate != currentLogicalDate
                    ? DateTime(parsedLogicalDate.year, parsedLogicalDate.month,
                        parsedLogicalDate.day, 23, 59)
                    : null)));

    final schedule = isHabit ? VoiceRules.saidSchedule(lower) : null;
    final defaultTitle = targetUiLang == 'en' ? 'New item' : 'Новий запис';

    return GeminiParsedItem(
      type: itemType,
      title: cleanTitle.isNotEmpty ? cleanTitle : (subjectName ?? defaultTitle),
      description: null,
      // A habit keeps its time: it becomes the reminder.
      scheduledTime: scheduledDateTime,
      repeatDays: schedule?.days,
      timesPerWeek: schedule?.timesPerWeek,
      deadline: itemType == 'habit' ? null : resolvedDeadline,
      durationMinutes: durationMinutes,
      alarmRequired: (itemType == 'scheduled_event' ||
              isKpiTask && scheduledDateTime != null) &&
          alarmRequired,
      noAlarm: noAlarm,
      category: category,
      logicalDate: targetDate,
      priority: priority,
      subjectName: subjectName,
      lessonType: lessonType,
      dayOfWeek: dayOfWeek,
      weekNumber: weekNumber,
      endTimeStr: endTimeStr,
      pairNumber: pairNumber,
      isWeekly: isWeekly,
    );
  }

  /// Habits are ONLY recognized when the user explicitly says "звичка" or "habit".
  static bool hasExplicitHabitKeyword(String text) {
    return _re21.hasMatch(text);
  }

  /// Translates/normalizes common English and Ukrainian task/plan/habit titles
  /// into the requested output language (`'uk'` or `'en'`).
  /// Guaranteed NEVER to produce hybrid multi-language sentences.
  static String localizeTitleForUi(String title, String targetLang) {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return trimmed;
    final lang = targetLang.trim().toLowerCase();
    final lower = trimmed.toLowerCase();

    if (lang != 'en') {
      // Target output language is Ukrainian ('uk', default): translate English phrases to Ukrainian
      const toUkExact = <String, String>{
        'make coffee': 'Зробити каву',
        'make a coffee': 'Зробити каву',
        'drink coffee': 'Випити каву',
        'coffee': 'Кава',
        'buy milk': 'Купити молоко',
        'buy groceries': 'Купити продукти',
        'go to the gym': 'Піти в зал',
        'go to gym': 'Піти в зал',
        'gym': 'Тренування в залі',
        'workout': 'Тренування',
        'training': 'Тренування',
        'meet with a friend': 'Зустрітися з другом',
        'meet a friend': 'Зустрітися з другом',
        'finish physics lab': 'Доробити лабу з фізики',
        'drink water': 'Пити воду',
        'drink 2 liters of water': 'Випивати 2 літри води',
        'read a book': 'Читати книгу',
        'read book': 'Читати книгу',
        'call mom': 'Подзвонити мамі',
        'clean room': 'Прибрати кімнату',
        'clean the room': 'Прибрати кімнату',
        'morning run': 'Ранкова пробіжка',
        'run': 'Пробіжка',
        'meditation': 'Медитація',
        'team meeting': 'Командна зустріч',
        'meeting': 'Зустріч',
        'chemistry homework': 'ДЗ з хімії',
        'physics homework': 'ДЗ з фізики',
        'math homework': 'ДЗ з вищої математики',
        'homework': 'Домашнє завдання',
        'finish the 2nd lab': 'Закінчити другу лабораторну',
        'finish 2nd lab': 'Закінчити другу лабораторну',
      };
      if (toUkExact.containsKey(lower)) {
        return toUkExact[lower]!;
      }

      final hasLatin = _re48.hasMatch(trimmed);
      final hasCyrillic = _re49.hasMatch(trimmed);

      // Only apply English->Ukrainian word replacements if the input is primarily Latin
      if (hasLatin && !hasCyrillic) {
        var ukText = trimmed;
        final prefixMapToUk = _prefixMapToUk;
        for (final entry in prefixMapToUk.entries) {
          if (entry.key.hasMatch(ukText)) {
            ukText = ukText.replaceFirst(entry.key, entry.value);
            break;
          }
        }
        final wordReplacementsToUk = _wordReplacementsToUk;
        for (final entry in wordReplacementsToUk.entries) {
          ukText = ukText.replaceAll(entry.key, entry.value);
        }
        if (!_re48.hasMatch(ukText)) {
          return ukText.isNotEmpty
              ? ukText[0].toUpperCase() + ukText.substring(1)
              : trimmed;
        }
      }
      return trimmed.isNotEmpty
          ? trimmed[0].toUpperCase() + trimmed.substring(1)
          : trimmed;
    } else {
      // Target output language is English ('en'): translate common Ukrainian phrases to English
      const toEnExact = <String, String>{
        'зробити каву': 'Make coffee',
        'випити каву': 'Drink coffee',
        'кава': 'Coffee',
        'купити молоко': 'Buy milk',
        'купити продукти': 'Buy groceries',
        'ходити в зал': 'Go to the gym',
        'піти в зал': 'Go to the gym',
        'сходити в зал': 'Go to the gym',
        'тренування в залі': 'Gym workout',
        'тренування': 'Workout',
        'випивати 2 літри води': 'Drink 2 liters of water',
        'пити 2 літри води': 'Drink 2 liters of water',
        'випити 2 літри води': 'Drink 2 liters of water',
        'зустрітися з другом': 'Meet with a friend',
        'зустрітися з друзями': 'Meet with friends',
        'зустріч з другом': 'Meeting with a friend',
        'доробити лабу з фізики': 'Finish physics lab',
        'зробити лабу з фізики': 'Complete physics lab',
        'здати лабу з фізики': 'Submit physics lab',
        'закінчити другу лабораторну': 'Finish the 2nd lab',
        'завершити другу лабораторну': 'Finish the 2nd lab',
        'зробити другу лабораторну': 'Complete the 2nd lab',
        'здати другу лабораторну': 'Submit the 2nd lab',
        'закінчити першу лабораторну': 'Finish the 1st lab',
        'закінчити третю лабораторну': 'Finish the 3rd lab',
        'подзвонити мамі': 'Call mom',
        'прибрати кімнату': 'Clean the room',
        'пробіжка': 'Morning run',
        'ранкова пробіжка': 'Morning run',
        'медитація': 'Meditation',
        'зустріч': 'Meeting',
        'домашнє завдання': 'Homework',
        'дз з хімії': 'Chemistry homework',
        'дз з фізики': 'Physics homework',
        'дз з математики': 'Math homework',
        'дз з вищої математики': 'Higher Math homework',
      };
      if (toEnExact.containsKey(lower)) {
        return toEnExact[lower]!;
      }

      // Pattern translations for structured Ukrainian phrases -> English
      final waterMatch = _re147.firstMatch(lower);
      if (waterMatch != null) {
        return 'Drink ${waterMatch.group(1)} liters of water';
      }

      final labMatch = _re148.firstMatch(lower);
      if (labMatch != null) {
        final ordMap = {
          'першу': '1st',
          'другу': '2nd',
          'третю': '3rd',
          'четверту': '4th',
          "п'яту": '5th',
          'п’яту': '5th',
        };
        final rawOrd = labMatch.group(1)!.toLowerCase();
        final ord = ordMap[rawOrd] ?? rawOrd;
        return 'Finish the $ord lab';
      }

      var enText = trimmed;
      final prefixMapToEn = _prefixMapToEn;
      for (final entry in prefixMapToEn.entries) {
        if (entry.key.hasMatch(enText)) {
          enText = enText.replaceFirst(entry.key, entry.value);
          break;
        }
      }
      final wordReplacementsToEn = _wordReplacementsToEn;
      for (final entry in wordReplacementsToEn.entries) {
        enText = enText.replaceAll(entry.key, entry.value);
      }
      // Critical anti-corruption check: if Cyrillic words still remain in enText, DO NOT return a hybrid string!
      if (_re173.hasMatch(enText)) {
        return trimmed[0].toUpperCase() + trimmed.substring(1);
      }
      return enText.isNotEmpty
          ? enText[0].toUpperCase() + enText.substring(1)
          : trimmed;
    }
  }

  /// Extracts exact canonical KPI subject name from Ukrainian or English phrasing.
  static String? extractKpiSubject(String text) {
    final lower = text.toLowerCase();

    // 1. Вища математика. Частина 1
    if (_re174.hasMatch(lower)) {
      return 'Вища математика. Частина 1';
    }

    // 2. Загальна фізика
    if (_re175.hasMatch(lower)) {
      return 'Загальна фізика';
    }

    // 3. Хімія
    if (_re176.hasMatch(lower)) {
      return 'Хімія';
    }

    // 4. Технологія конструкційних матеріалів
    if (_re177.hasMatch(lower)) {
      return 'Технологія конструкційних матеріалів';
    }

    // 5. Основи національного спротиву
    if (_re178.hasMatch(lower)) {
      return 'Основи національного спротиву';
    }

    // 6. Англійська мова
    if (_re179.hasMatch(lower)) {
      return 'Англійська мова';
    }

    // 7. Інженерна та комп'ютерна графіка
    if (_re180.hasMatch(lower)) {
      return 'Інженерна та комп\'ютерна графіка';
    }

    // 8. Програмування / Інформатика
    if (_re181.hasMatch(lower)) {
      return 'Програмування';
    }

    return null;
  }

  static String? _extractCustomSubject(String raw) {
    final match = _re182.firstMatch(raw);

    if (match != null) {
      var candidate = match.group(1)!.trim();
      candidate = candidate
          .replaceAll(
            _re183,
            '',
          )
          .trim();
      if (candidate.length >= 2) {
        return candidate[0].toUpperCase() + candidate.substring(1);
      }
    }
    return null;
  }

  static final RegExp _lab = _ci(r'лаб[ауиі]|лабораторн\p{L}*');
  /// "захиститися по фізиці".
  static final RegExp _defend = _ci(r'захистит\p{L}*|захищат\p{L}*');
  static final RegExp _bySubject = _ci(r'(?:з|із|по)\s+\p{L}{4,}');
  static final RegExp _course = _ci(r'репетитор\p{L}*|запис(?:ати|атис[ья]|ать|аться)|[ву]чител\p{L}*|викладач\p{L}*|курси|курсів|курсах');
  static final RegExp _wordsToLearn = RegExp(
    r'(?<!\p{L})(?:слів|слова)(?!\p{L})',
    unicode: true,
  );

  /// Detects KPI academic tasks (`дз`, `домашка`, `лаба`, `лр`, `мкр`, `ргр`, `завдання в кпі`, `homework`, or subject match).
  static bool _isKpiTaskIntent(
    String lower,
    String? matchedSubject, {
    required bool hasClockTime,
  }) {
    if (_wordsToLearn.hasMatch(lower)) return false;
    final hasExplicitKpiOrHomework = _re184.hasMatch(lower);

    if (hasExplicitKpiOrHomework ||
        _lab.hasMatch(lower) ||
        _defend.hasMatch(lower) && _bySubject.hasMatch(lower)) {
      return true;
    }
    if (_course.hasMatch(lower)) return false;

    if (hasClockTime && matchedSubject == null) {
      return false;
    }

    if (matchedSubject != null && !hasClockTime) {
      return true;
    }

    if (matchedSubject != null &&
        _re185.hasMatch(lower)) {
      return true;
    }

    if (!hasClockTime &&
        _re186.hasMatch(lower)) {
      return true;
    }

    return false;
  }

  static String? _extractDayOfWeek(String lower) {
    if (_re187.hasMatch(lower)) {
      return 'Пн';
    }
    if (_re188.hasMatch(lower)) {
      return 'Вт';
    }
    if (_re189.hasMatch(lower)) {
      return 'Ср';
    }
    if (_re190.hasMatch(lower)) {
      return 'Чт';
    }
    if (_re191.hasMatch(lower)) {
      return 'Пт';
    }
    if (_re192.hasMatch(lower)) {
      return 'Сб';
    }
    // Sunday. Ukrainian "неділ-" (with і) only: "неделя" is not a day.
    if (_re193.hasMatch(lower)) {
      return 'Нд';
    }
    return null;
  }

  /// The weekday (1 = Mon) named in [text], or null.
  static int? weekdayIn(String text) {
    final abbr = _extractDayOfWeek(text.toLowerCase());
    return abbr == null ? null : _dayAbbrToWeekday(abbr);
  }

  static int? _dayAbbrToWeekday(String abbr) {
    switch (abbr) {
      case 'Пн':
        return DateTime.monday;
      case 'Вт':
        return DateTime.tuesday;
      case 'Ср':
        return DateTime.wednesday;
      case 'Чт':
        return DateTime.thursday;
      case 'Пт':
        return DateTime.friday;
      case 'Сб':
        return DateTime.saturday;
      case 'Нд':
        return DateTime.sunday;
      default:
        return null;
    }
  }

  static String _detectCategory(String lower) {
    if (_re194.hasMatch(lower)) {
      return 'Health';
    }
    if (_re195.hasMatch(lower)) {
      return 'Study';
    }
    if (_re196.hasMatch(lower)) {
      return 'Tech';
    }
    if (_re197.hasMatch(lower)) {
      return 'Work';
    }
    return 'Personal';
  }

  static final List<RegExp> _fillerPrefixes = [
    _re198,
    _re199,
    _re200,
    _re201,
    _re202,
    _re203,
    _re204,
    _re205,
    _re206,
    _re207,
    _re208,
    _re209,
    _re210,
    _re211,
    _re212,
    _re213,
  ];

  static String _stripConversationalFillers(String input) {
    var title = input.trim();
    for (var i = 0; i < 6; i++) {
      final before = title;
      for (final p in _fillerPrefixes) {
        final next = title.replaceFirst(p, '').trim();
        // A filler that is the whole title ("зустріч о 15:00" -> "зустріч")
        // is the title itself: an empty title drops the item.
        if (next.isNotEmpty) title = next;
      }
      if (title == before) break;
    }
    return title;
  }

  static String _normalizeLeadingSubjunctiveVerb(String input) {
    final verbMap = _verbMap;
    var out = input;
    for (final entry in verbMap.entries) {
      if (entry.key.hasMatch(out)) {
        out = out.replaceFirst(entry.key, entry.value);
        break;
      }
    }
    return out;
  }

  static String _cleanTitle(
    String raw, {
    String? itemType,
    String? subjectName,
    String uiLang = 'uk',
  }) {
    var title = _stripConversationalFillers(raw);

    // 1b. Strip half and quarter hours and times from now before "на
    // восьму" below eats a part of them.
    title = normalizeDayParts(title);
    title = title.replaceAll(halfHourRe, ' ');
    title = title.replaceAll(quarterPastRe, ' ');
    title = title.replaceAll(quarterToRe, ' ');
    title = title.replaceAll(inHoursRe, ' ');

    // 2. Strip KPI pair phrases ("на 1 пара", "на 2 пару", "на другу пару", "1 пара", "1st pair")
    title = title.replaceAll(
      _re236,
      ' ',
    );
    title = title.replaceAll(
      _re237,
      ' ',
    );

    // 3. Strip time ranges ("з 10:00 до 11:30", "from 10 am to 11:30 am")
    // Patterns 238-245 all need an ASCII digit, and replacing text never
    // adds one: a title without digits skips them all.
    if (_hasAsciiDigit(title)) {
      title = title.replaceAll(
        _re238,
        ' ',
      );
      title = title.replaceAll(
        _re239,
        ' ',
      );

      // 4. Strip single times ("о 14:00", "at 8 pm", "at 8:00", "о 8-й", "на 3 години", "на три години")
      title = title.replaceAll(
        _re240,
        ' ',
      );
      title = title.replaceAll(
        _re241,
        ' ',
      );
      title = title.replaceAll(
        _re242,
        ' ',
      );
      title = title.replaceAll(
        _re243,
        ' ',
      );
      title = title.replaceAll(
        _re244,
        ' ',
      );
      title = title.replaceAll(
        _re245,
        ' ',
      );
    }
    // Spoken hours: the same patterns as the parser, so "на два дні" or
    // "у першу чергу" stay in the title. Each pattern contains its key word
    // literally, so a pattern is run only when the lowercased title has it.
    var titleLower = title.toLowerCase();
    for (final (re, _, key) in _spokenWordHours) {
      if (!titleLower.contains(key)) continue;
      final next = title.replaceAll(re, ' ');
      if (next != title) {
        title = next;
        titleLower = title.toLowerCase();
      }
    }

    // 5. Strip relative date, frequency & alarm modifiers
    title = title.replaceAll(
      _re247,
      ' ',
    );
    title = title.replaceAll(
      _re248,
      ' ',
    );
    title = title.replaceAll(
      _re249,
      ' ',
    );

    // 5b. Strip days of the week ("у понеділок", "у вівторок", "on monday", etc.)
    title = title.replaceAll(
      _re250,
      ' ',
    );

    // 5c. Strip day offsets ("через 3 дні", "через 2 дня", "in 3 days")
    title = title.replaceAll(
      _re251,
      ' ',
    );

    title = title.replaceAll(_re252, ' ').trim();
    title =
        title.replaceAll(_re253, '').trim();

    // Run conversational filler strip again in case a time phrase ("на три години") was in the middle of the opener
    title = _stripConversationalFillers(title);
    title = title.replaceAll(_re252, ' ').trim();
    title =
        title.replaceAll(_re253, '').trim();
    title = _normalizeLeadingSubjunctiveVerb(title);

    title = title.replaceAll(
      _re254,
      ' ',
    );
    title = title.replaceAll(
      _re255,
      ' ',
    );
    title = title.replaceAll(_re252, ' ').trim();
    title =
        title.replaceAll(_re253, '').trim();

    if (_re256
        .hasMatch(title)) {
      title = switch (uiLang) {
        'en' => 'Go to the shop',
        _ => 'Сходити до магазину',
      };
    }

    final lowT = title.toLowerCase().trim();
    if (lowT.isEmpty ||
        lowT == 'щоб було' ||
        lowT == 'було' ||
        lowT == 'дивись') {
      return '';
    }

    if (subjectName != null && subjectName.isNotEmpty) {
      final lowerTitle = title.toLowerCase().trim();
      if (lowerTitle.isEmpty ||
          lowerTitle == 'урок' ||
          lowerTitle == 'пара' ||
          lowerTitle == 'заняття' ||
          _re257
              .hasMatch(lowerTitle)) {
        title = switch (uiLang) {
          'en' => 'Class: $subjectName',
          _ => 'Урок: $subjectName',
        };
      }
    }

    if (title.isEmpty) {
      if (subjectName != null && subjectName.isNotEmpty) return subjectName;
      return '';
    }
    return title[0].toUpperCase() + title.substring(1);
  }

  // ── Spoken numbers, day parts, relative and quarter times ─────────────

  /// 1..12 said as a word ("два", "дві", "п'ять", "two").
  static const Map<String, int> _smallNumbers = {
    'один': 1, 'одну': 1, 'одна': 1, 'one': 1, 'a': 1, 'an': 1,
    'два': 2, 'дві': 2, 'two': 2, 'три': 3, 'three': 3,
    'чотири': 4, 'four': 4, "п'ять": 5,
    'five': 5, 'шість': 6, 'six': 6, 'сім': 7,
    'seven': 7, 'вісім': 8, 'eight': 8, "дев'ять": 9,
    'nine': 9, 'десять': 10, 'ten': 10,
  };

  // Compiled once: these run per word or per parse, not per RegExp literal.
  static final RegExp _apostropheRe = RegExp(r'[’ʼ]');
  static final RegExp _pyatStemRe = RegExp(r'^пят');
  static final RegExp _devyatStemRe = RegExp(r'^девят');
  static final RegExp _accusativeEndRe = RegExp(r'(у|ю)$');

  static int? smallNumber(String? w) {
    if (w == null) return null;
    final n = int.tryParse(w);
    if (n != null) return n;
    // Spelling without the apostrophe ("пять", "девять") is a typo of
    // "п'ять", "дев'ять".
    final key = w
        .toLowerCase()
        .replaceAll(_apostropheRe, "'")
        .replaceFirst(_pyatStemRe, "п'ят")
        .replaceFirst(_devyatStemRe, "дев'ят");
    return _smallNumbers[key];
  }

  static const String _numberWord =
      r"(?:\d{1,2}|один|одну|одна|два|дві|три|чотири|п[\x27’ʼ]?ять|шість|сім|вісім|дев[\x27’ʼ]?ять|десять)";

  /// "вранці", "зранку" -> "ранку"; "ввечері" -> "вечора"; "вночі" ->
  /// "ночі"; "вдень" -> "дня": one form for the time patterns ("вранці о 7"
  /// gave 19:00, "о 2 вночі" gave 14:00).
  static final RegExp _dayPartWords = RegExp(
    _wbStart +
        r'(вранці|зранку|ввечері|увечері|вночі|уночі|вдень|удень)' +
        _wbEnd,
    caseSensitive: false,
    unicode: true,
  );

  static String normalizeDayParts(String s) =>
      s.replaceAllMapped(_dayPartWords, (m) {
        final w = m.group(1)!.toLowerCase();
        if (w.contains('ран')) return 'ранку';
        if (w.contains('веч')) return 'вечора';
        if (w.contains('ноч')) return 'ночі';
        return 'дня';
      });

  /// "через 3 години", "через годину", "через пів години", "через 20
  /// хвилин", "in 2 hours": a time from now (it gave 15:00 for "3").
  static final RegExp inHoursRe = RegExp(
    _wbStart +
        r'(?:через|in)\s+(?:(пів\s*години|півгодини|half\s+an\s+hour)|(?:(' +
        _numberWord +
        r'|\d{1,3}|an?|one|two|three|four|five|six)\s+)?(годин[уиі]?|годинку|год|час|hours?|хвилин[уи]?|хв|minutes?|mins?))' +
        _wbEnd,
    caseSensitive: false,
    unicode: true,
  );

  static int? _minutesFromNow(String lower) {
    final m = inHoursRe.firstMatch(lower);
    if (m == null) return null;
    if (m.group(1) != null) return 30;
    final n = m.group(2) == null ? 1 : smallNumber(m.group(2));
    if (n == null || n <= 0) return null;
    final unit = m.group(3)!.toLowerCase();
    final isHour = unit.startsWith('год') ||
        unit.startsWith('час') ||
        unit.startsWith('hour');
    final mins = isHour ? n * 60 : n;
    return mins > 0 && mins <= 24 * 60 ? mins : null;
  }

  /// The hour (1..12) of an ordinal word in any case: "восьму", "восьмої",
  /// "восьма", "першу".
  static int? _ordinalHour(String w) {
    var s = w.toLowerCase().replaceAll(_apostropheRe, "'");
    s = s.replaceFirst(_pyatStemRe, "п'ят").replaceFirst(_devyatStemRe, "дев'ят");
    const stems = {
      'перш': 1, 'друг': 2, 'трет': 3, 'четверт': 4, "п'ят": 5, 'шост': 6,
      'сьом': 7, 'восьм': 8, "дев'ят": 9, 'десят': 10, 'одинадцят': 11,
      'дванадцят': 12,
    };
    for (final e in stems.entries) {
      if (s.startsWith(e.key)) return e.value;
    }
    return null;
  }

  static const String _ordinalWord =
      r"(перш(?:у|ої|а)|друг(?:у|ої|а)|трет(?:ю|ьої|я)|четверт(?:у|ої|а)|п[\x27’ʼ]?ят(?:у|ої|а)|шост(?:у|ої|а)|сьом(?:у|ої|а)|восьм(?:у|ої|а)|дев[\x27’ʼ]?ят(?:у|ої|а)|десят(?:у|ої|а)|одинадцят(?:у|ої|а)|дванадцят(?:у|ої|а))";

  /// "чверть на дев'яту" (8:15).
  static final RegExp quarterPastRe = RegExp(
    _wbStart +
        r'(?:(?:о|об|в|у)\s+)?(?:чверть)\s+(?:на\s+)?(?:' +
        _ordinalWord +
        r'|(\d{1,2}))(?:\s+(ранку|дня|вечора|ночі))?' +
        _wbEnd,
    caseSensitive: false,
    unicode: true,
  );

  /// "без п'ятнадцяти восьма", "без чверті вісім", "без 10 дев'ята" (7:45).
  static final RegExp quarterToRe = RegExp(
    _wbStart +
        r'(?:(?:о|об|в|у)\s+)?без\s+(чверті|п[\x27’ʼ]?ятнадцяти|десяти|п[\x27’ʼ]?яти|двадцяти|(\d{1,2}))\s+(?:хвилин\s+)?(?:' +
        _ordinalWord +
        r'|(\d{1,2})|(' +
        _numberWord +
        r'))(?:\s+(ранку|дня|вечора|ночі))?' +
        _wbEnd,
    caseSensitive: false,
    unicode: true,
  );

  /// Hour 0..23 of a spoken 1..12 hour with an optional part of the day
  /// (no part: 1..8 is the evening, as "о восьмій").
  static int _clockHour(int h12, String? part) {
    var h = h12 % 24;
    if (part != null) return _applyMeridiem(h == 0 ? 12 : h, part);
    if (h >= 1 && h <= 8) h += 12;
    return h;
  }

  static (int, int)? _quarterTime(String lower) {
    final said = lower.contains('ранку') ? 'ранку' : null;
    final past = quarterPastRe.firstMatch(lower);
    if (past != null) {
      final next = past.group(1) != null
          ? _ordinalHour(past.group(1)!)
          : int.tryParse(past.group(2) ?? '');
      if (next != null && next >= 1 && next <= 24) {
        final h = (next - 1) == 0 ? 12 : next - 1;
        return (_clockHour(h, past.group(3) ?? said), 15);
      }
    }
    final to = quarterToRe.firstMatch(lower);
    if (to != null) {
      final w = to.group(1)!.toLowerCase().replaceAll(_apostropheRe, "'");
      final minus = to.group(2) != null
          ? int.tryParse(to.group(2)!)
          : w.startsWith('чверт') ||
                  w.contains('ятнадцят')
              ? 15
              : w.startsWith('десят')
                  ? 10
                  : w.startsWith('двадцят')
                      ? 20
                      : 5;
      final target = to.group(3) != null
          ? _ordinalHour(to.group(3)!)
          : to.group(4) != null
              ? int.tryParse(to.group(4)!)
              : smallNumber(to.group(5));
      if (minus != null && minus > 0 && minus < 60 && target != null &&
          target >= 1 && target <= 24) {
        final h = (target - 1) == 0 ? 12 : target - 1;
        return (_clockHour(h, to.group(6) ?? said), 60 - minus);
      }
    }
    return null;
  }

  /// True when [s] has an ASCII digit. The clock patterns below all need one
  /// (`\d` is [0-9] in Dart), so a text without a digit skips them.
  static bool _hasAsciiDigit(String s) {
    for (var i = 0; i < s.length; i++) {
      final c = s.codeUnitAt(i);
      if (c >= 0x30 && c <= 0x39) return true;
    }
    return false;
  }

  static _ParsedTimeInfo? _extractTime(String text) {
    text = normalizeDayParts(text);
    final lower = text.toLowerCase();
    final hasDigit = _hasAsciiDigit(text);

    // 0. From now: "через 3 години", "через 20 хвилин".
    final fromNow = _minutesFromNow(lower);
    if (fromNow != null) {
      final at = LogicalDateHelper.clock().add(Duration(minutes: fromNow));
      return _ParsedTimeInfo(
          hour: at.hour,
          minute: at.minute,
          durationMinutes: 60,
          day: LogicalDateHelper.getLogicalDate(at));
    }

    // 1. Check KPI Pair number (1..5): "на 1 пара", "на 2 пару", "3 пара", "на другу пару", "1st pair"
    // "з 11 до 12 урок" is a range, not the twelfth lesson.
    final pairNum =
        _re258.hasMatch(text) ? null : _extractKpiPairNumber(lower);
    if (pairNum != null && kpiPairStartTimes.containsKey(pairNum)) {
      final (h, m) = kpiPairStartTimes[pairNum]!;
      final start = hhmm(h, m);
      return _ParsedTimeInfo(
        hour: h,
        minute: m,
        durationMinutes: kpiPairDurationMinutes,
        pairNumber: pairNum,
        endTimeStr: _standardStartToEnd[start],
      );
    }

    // 2. Check time range with preposition: "з 10:00 до 11:30", "from 10 am to 11:30 am"
    final prepRangeRegex = _re258;
    final prepRangeMatch = hasDigit ? prepRangeRegex.firstMatch(text) : null;
    if (prepRangeMatch != null) {
      var h1 = int.tryParse(prepRangeMatch.group(1)!) ?? 12;
      final m1 = int.tryParse(prepRangeMatch.group(2) ?? '0') ?? 0;
      final mer1 = prepRangeMatch.group(3)?.toLowerCase();
      var h2 = int.tryParse(prepRangeMatch.group(4)!) ?? (h1 + 1);
      final m2 = int.tryParse(prepRangeMatch.group(5) ?? '0') ?? 0;
      final mer2 = prepRangeMatch.group(6)?.toLowerCase();

      h1 = _applyMeridiem(h1, mer1 ?? mer2);
      h2 = _applyMeridiem(h2, mer2 ?? mer1);
      // Same rule as a single "о 3": a small hour with no "ранку" is in the
      // afternoon or evening ("з 3 до 5" is 15:00-17:00). "з 08:00" is the
      // 24-hour form and stays in the morning.
      final h1Text = prepRangeMatch.group(1)!;
      final leadingZero = h1Text.length == 2 && h1Text.startsWith('0');
      if (!leadingZero &&
          mer1 == null &&
          mer2 == null &&
          h1 >= 1 &&
          h1 <= 8 &&
          h2 < 13 && // "з 8 до 17" is a working day
          !(h1 >= 6 && h2 >= 10) && // "з 8 до 11" is a morning
          !lower.contains('ранку') &&
          !lower.contains('morning')) {
        h1 += 12;
        if (h2 >= 1 && h2 <= 12) h2 += 12;
      }
      // "з 10 до 1" means 13:00; "з 22 до 2" ends after midnight.
      if (h2 < h1 && h2 <= 12 && h1 < 12) {
        h2 += 12;
      }
      // Both ends must be real clock times ("25:99" is not).
      if (h1 >= 0 && h1 < 24 && m1 >= 0 && m1 < 60 &&
          h2 >= 0 && h2 <= 24 && m2 >= 0 && m2 < 60) {
        var dur = (h2 * 60 + m2) - (h1 * 60 + m1);
        if (dur <= 0) dur += 1440;
        final endStr =
            '${hhmm(h2 % 24, m2)}:00';
        return _ParsedTimeInfo(
          hour: h1,
          minute: m1,
          durationMinutes: dur > 0 ? dur : 60,
          endTimeStr: endStr,
        );
      }
    }

    // 2b. Check dash range without preposition: "10:00-11:30", "16:00 – 17:30"
    final dashRangeRegex = _re259;
    final dashRangeMatch = hasDigit ? dashRangeRegex.firstMatch(text) : null;
    if (dashRangeMatch != null) {
      final h1 = int.tryParse(dashRangeMatch.group(1)!) ?? 12;
      final m1 = int.tryParse(dashRangeMatch.group(2)!) ?? 0;
      var h2 = int.tryParse(dashRangeMatch.group(3)!) ?? (h1 + 1);
      final m2 = int.tryParse(dashRangeMatch.group(4)!) ?? 0;
      if (h2 < h1 && h2 <= 12 && h1 < 12) h2 += 12;
      // Both ends must be real clock times ("25:99-30:80" is not a time).
      final valid = h1 < 24 && m1 < 60 && h2 <= 24 && m2 < 60;
      var dur = (h2 * 60 + m2) - (h1 * 60 + m1);
      if (dur <= 0) dur += 1440; // ends after midnight
      final endStr =
          '${hhmm(h2 % 24, m2)}:00';
      if (valid) {
        return _ParsedTimeInfo(
          hour: h1,
          minute: m1,
          durationMinutes: dur > 0 ? dur : 60,
          endTimeStr: endStr,
        );
      }
    }

    // 3. Check exact "HH:MM" / "HH.MM" e.g. "о 14:00", "в 14:00", "at 14:00", "at 8:00 pm"
    final exactRegex = _re260;
    for (final exactMatch in hasDigit
        ? exactRegex.allMatches(text)
        : const <RegExpMatch>[]) {
      final sep = exactMatch.group(2)!;
      if (sep == '.') {
        final prefix = text.substring(0, exactMatch.start).toLowerCase();
        if (_re261
            .hasMatch(prefix)) {
          continue;
        }
        // "до 15.11", "12.05" look like a date (day.month) when no time word
        // is near: a dot form with "до"/no preposition and month <= 12 is
        // read as a date, not a clock time.
        final d = int.tryParse(exactMatch.group(1)!) ?? 0;
        final mo = int.tryParse(exactMatch.group(3)!) ?? 0;
        final hasTimeWord = _re262
            .hasMatch('$prefix ${exactMatch.group(0)}');
        if (!hasTimeWord && d >= 1 && d <= 31 && mo >= 1 && mo <= 12) {
          continue;
        }
      }
      final hourText = exactMatch.group(1)!;
      var h = int.tryParse(hourText) ?? 12;
      final m = int.tryParse(exactMatch.group(3)!) ?? 0;
      final mer = exactMatch.group(4)?.toLowerCase();
      // "08:00" is written in the 24-hour form: it is 08:00, not 20:00.
      final leadingZero = hourText.length == 2 && hourText.startsWith('0');
      if (mer != null) {
        h = _applyMeridiem(h, mer);
      } else if (!leadingZero &&
          h >= 1 &&
          h <= 8 &&
          !lower.contains('ранку') &&
          !lower.contains('morning')) {
        h += 12;
      }

      if (h >= 0 && h < 24 && m >= 0 && m < 60) {
        final start = hhmm(h, m);
        return _ParsedTimeInfo(
          hour: h,
          minute: m,
          durationMinutes: 45,
          endTimeStr: _standardStartToEnd[start],
        );
      }
    }

    // 3b. Half and quarter hours, before the steps below read the digit in
    // "пів на 8" or "чверть на 9" as the hour (they gave 20:00, 21:00).
    final half = _extractHalfHour(lower);
    if (half != null) {
      return _ParsedTimeInfo(hour: half, minute: 30, durationMinutes: 60);
    }
    if (_quarterTime(lower) case (final h, final m)) {
      return _ParsedTimeInfo(hour: h, minute: m, durationMinutes: 60);
    }

    // 4. Check English hour with am/pm/o'clock: "at 8 pm", "8pm", "at 9 am", "at 8 o'clock"
    final enMeridiemRegex = _re263;
    final enMerMatch = hasDigit ? enMeridiemRegex.firstMatch(text) : null;
    if (enMerMatch != null) {
      var h = int.tryParse(enMerMatch.group(1)!) ?? 12;
      final mer = (enMerMatch.group(3) ?? enMerMatch.group(2))?.toLowerCase();
      if (mer != null &&
          (mer.contains('pm') ||
              mer.contains('p.m') ||
              mer.contains('evening') ||
              mer.contains('afternoon'))) {
        if (h >= 1 && h < 12) h += 12;
      } else if (mer != null &&
          (mer.contains('am') ||
              mer.contains('a.m') ||
              mer.contains('morning'))) {
        if (h == 12) h = 0;
      } else if (h >= 1 && h <= 8) {
        h += 12;
      }
      if (h >= 0 && h < 24) {
        return _ParsedTimeInfo(hour: h, minute: 0, durationMinutes: 60);
      }
    }

    // 4b. Check hour with meridiem or hour unit: "о 9 ранку", "о 8-й вечора", "на 3 години"
    final meridiemHourRegex = _re264;
    final meridiemMatch = hasDigit ? meridiemHourRegex.firstMatch(text) : null;
    if (meridiemMatch != null) {
      var h = int.tryParse(meridiemMatch.group(1)!) ?? 12;
      final mer =
          (meridiemMatch.group(2) ?? meridiemMatch.group(3))?.toLowerCase();
      if (mer != null) {
        h = _applyMeridiem(h, mer);
      } else if (h >= 1 &&
          h <= 8 &&
          !lower.contains('ранку')) {
        h += 12;
      }
      if (h >= 0 && h < 24) {
        return _ParsedTimeInfo(hour: h, minute: 0, durationMinutes: 60);
      }
    }

    // 5. Check preposition + bare/ordinal hour: "о 8-й", "о 14", "об 11", "в 18", "о 8", "at 8"
    final bareHourRegex = _re265;
    final bareHourMatch = hasDigit ? bareHourRegex.firstMatch(text) : null;
    if (bareHourMatch != null) {
      final prep = bareHourMatch.group(1)!.toLowerCase();
      var h = int.tryParse(bareHourMatch.group(2)!) ?? -1;
      if (h >= 0 &&
          h < 24 &&
          (prep == 'о' || prep == 'об' || prep == 'at' || h >= 6)) {
        final hasMorning = lower.contains('ранку') ||
            lower.contains('morning');
        // Whole words: "грудня" is not "дня".
        final hasEvening = _pmWord.hasMatch(lower) ||
            lower.contains('evening') ||
            lower.contains('afternoon');
        if (hasEvening && h < 12) {
          h += 12;
        } else if (!hasMorning && h >= 1 && h <= 8) {
          // Spoken "о 8-й" / "at 8" without "ранку"/"morning" naturally defaults to evening (20:00)
          h += 12;
        }
        return _ParsedTimeInfo(hour: h, minute: 0, durationMinutes: 60);
      }
    }

    // 6. Check spoken word hours: "о восьмій", "о восьмій вечора", "на три години"
    final spokenWordHour = _extractSpokenWordHour(lower);
    if (spokenWordHour != null) {
      return _ParsedTimeInfo(
          hour: spokenWordHour, minute: 0, durationMinutes: 60);
    }

    return null;
  }

  /// Spoken hours ("о восьмій") in the order they are tried. The third item is
  /// a word in every pattern: a text without it is skipped fast.
  static final List<(RegExp, int, String)> _spokenWordHours =
      _buildSpokenWordHours();

  static List<(RegExp, int, String)> _buildSpokenWordHours() {
    final map = <String, int>{
      'першій': 1,
      'першу': 1,
      "дев'яту": 9,
      "дев’яту": 9,
      "п’яту": 5,
      'час': 1,
      'другій': 2,
      'другу': 2,
      'два': 2,
      'третій': 3,
      'третю': 3,
      'три': 3,
      'четвертій': 4,
      'четверту': 4,
      'чотири': 4,
      "п'ять": 5,
      "п’ять": 5,
      "п'ятій": 5,
      "п’ятій": 5,
      'пятій': 5,
      "п'яту": 5,
      'шостій': 6,
      'шосту': 6,
      'шість': 6,
      'сьомій': 7,
      'сьому': 7,
      'сім': 7,
      'восьмій': 8,
      'восьму': 8,
      'вісім': 8,
      "дев'ятій": 9,
      "дев’ятій": 9,
      "дев'ять": 9,
      "дев’ять": 9,
      'десятій': 10,
      'десяту': 10,
      'десять': 10,
      'одинадцятій': 11,
      'одинадцяту': 11,
      'одинадцять': 11,
      'дванадцятій': 12,
      'дванадцяту': 12,
      'дванадцять': 12,
    };

    return [
      for (final entry in map.entries)
        (
          RegExp(
            _wbStart +
                // "на час" is "for an hour", not 13:00: "час" only after о/в/у.
                (entry.key == 'час'
                    ? r'(?:о|об|в|у)\s+'
                    : r'(?:о|об|в|у|на)\s+') +
                RegExp.escape(entry.key) +
                // "на першу зустріч", "на другу роботу": an ordinal in the
                // accusative ("першу") is a clock time only at the end or
                // before a time word, not before a noun.
                (_isAccusative(entry.key) ? _accusativeTimeOnly : '') +
                // "на два дні", "у три рази", "на десять хвилин", "у першу
                // чергу", "в час пік" are not clock times.
                r'(?!\s+(?:дн|тиж|хв|раз|сторін|тем|розділ|пункт|місяц|рок|пар|задач|завдан|черг|пік))' +
                r'(?:\s+(?:годин[аиіїуою]?|год))?(?:\s+(ранку|дня|вечора|ночі))?' +
                _wbEnd,
            caseSensitive: false,
            unicode: true,
          ),
          entry.value,
          entry.key,
        ),
    ];
  }

  static bool _isAccusative(String w) =>
      _accusativeEndRe.hasMatch(w) && !const {'шість', 'сім'}.contains(w);

  /// After an accusative ordinal: the phrase ends, or a time or date word,
  /// a preposition or a conjunction follows.
  static const String _accusativeTimeOnly =
      r"(?=\s*(?:$|[,.!?;:)])|\s+(?:годин[а-яіїє]*|год|ранку|дня|вечора|ночі|завтра|сьогодні|післязавтра|у|в|на|до|по|і|й|та|а|щоб|бо|then|and)(?![а-яіїєґёa-z0-9'’ʼ]))";

  /// Next hour of "пів на восьму" / "пів восьмої" (the clock shows 7:30).
  static const Map<String, int> _halfHourWords = {
    'першу': 1, 'першої': 1, 'другу': 2, 'другої': 2, 'третю': 3,
    'третьої': 3, 'четверту': 4, 'четвертої': 4, "п'яту": 5, "п'ятої": 5,
    'шосту': 6, 'шостої': 6, 'сьому': 7, 'сьомої': 7, 'восьму': 8,
    'восьмої': 8, "дев'яту": 9, "дев'ятої": 9, 'десяту': 10, 'десятої': 10,
    'одинадцяту': 11, 'одинадцятої': 11, 'дванадцяту': 12,
    'дванадцятої': 12,
  };

  /// "(о) пів (на) восьму / восьмої / 8 (ранку|вечора)". Group 1: the word,
  /// group 2: the digit, group 3: the part of the day.
  static final RegExp halfHourRe = RegExp(
    _wbStart +
        r'(?:(?:о|об|в|у)\s+)?пів\s+(?:на\s+)?' +
        r'(?:(перш(?:у|ої)|друг(?:у|ої)|трет(?:ю|ьої)|четверт(?:у|ої)|' +
        r'п[\x27’ʼ]?ят(?:у|ої)|шост(?:у|ої)|сьом(?:у|ої)|восьм(?:у|ої)|' +
        r'дев[\x27’ʼ]?ят(?:у|ої)|десят(?:у|ої)|одинадцят(?:у|ої)|' +
        r'дванадцят(?:у|ої))|(\d{1,2}))' +
        r'(?:\s+(ранку|дня|вечора|ночі))?' +
        _wbEnd,
    caseSensitive: false,
    unicode: true,
  );

  static int? _extractHalfHour(String lower) {
    final m = halfHourRe.firstMatch(lower);
    if (m == null) return null;
    int? next;
    if (m.group(1) != null) {
      final w = m.group(1)!.replaceAll(_apostropheRe, "'");
      next = _halfHourWords[w] ??
          _halfHourWords[w.replaceFirst('пят', "п'ят").replaceFirst('девят', "дев'ят")];
    } else {
      next = int.tryParse(m.group(2) ?? '');
    }
    if (next == null || next < 1 || next > 24) return null;
    var h = (next - 1) % 24;
    if (h == 0) h = 12; // "пів на першу" is 12:30.
    final mer = m.group(3)?.toLowerCase();
    if (mer != null) {
      h = _applyMeridiem(h, mer);
    } else if (h >= 1 && h <= 8 && !lower.contains('ранку')) {
      h += 12; // The same default as "о восьмій" (20:00).
    }
    return h;
  }

  /// "завтра" as a word start: "завтрашній" counts, "завтрак" (breakfast)
  /// does not.
  static final RegExp _tomorrowWord = RegExp(
    _wbStart + r'(?:завтра(?!к)|завтрашн)',
    caseSensitive: false,
    unicode: true,
  );

  static int? _extractSpokenWordHour(String lower) {
    for (final (regex, value, key) in _spokenWordHours) {
      if (!lower.contains(key)) continue;
      final match = regex.firstMatch(lower);
      if (match != null) {
        var h = value;
        final mer = match.group(1)?.toLowerCase();
        if (mer != null) {
          h = _applyMeridiem(h, mer);
        } else if (h >= 1 && h <= 8) {
          h += 12;
        }
        return h;
      }
    }
    return null;
  }

  static int? _extractKpiPairNumber(String lower) {
    // 1. Numeric pair: "на 1 пара", "на 2 пару", "3-я пара", "1 пара", "пара №2", "1st pair"
    final digitPairRegex = _re266;
    final digitMatch = digitPairRegex.firstMatch(lower);
    if (digitMatch != null) {
      final numStr = digitMatch.group(1) ?? digitMatch.group(2);
      return int.tryParse(numStr ?? '');
    }

    // 2. Spoken ordinal pair (Ukrainian & English): "на першу пару", "на другу пару", "first pair"
    final wordPairMap = _wordPairMap;

    for (final entry in wordPairMap.entries) {
      if (entry.key.hasMatch(lower)) {
        return entry.value;
      }
    }
    return null;
  }

  static int _applyMeridiem(int hour, String? meridiem) {
    if (meridiem == null || meridiem.isEmpty) return hour;
    final m = meridiem.toLowerCase();
    if ((m.contains('вечор') ||
            m.contains('дня') ||
            m.contains('pm') ||
            m.contains('p.m')) &&
        hour >= 1 &&
        hour < 12) {
      return hour + 12;
    }
    if (m.contains('ноч')) {
      if (hour == 12) return 0;
      if (hour >= 8 && hour <= 11) return hour + 12;
    }
    if ((m.contains('ранк') ||
            m.contains('am') ||
            m.contains('a.m')) &&
        hour == 12) {
      return 0;
    }
    return hour;
  }
}

/// Starts of a new clause after a conjunction or a comma: an action verb,
/// "мені потрібно", a command, a KPI or habit marker, or a time.
const _clauseStarterPattern = r'(?:'
    r'(?:мені\s+|я\s+)(?:потрібно|треба|необхідно|хочу|маю|(?:на|о|об|в|у|з|до)\s+\d{1,2}|сьогодні|завтра|післязавтра)|'
    r'потрібно|треба|необхідно|'
    r'додай(?:те)?|створи(?:ти)?|запиши(?:те)?|'
    r'нагадай(?:те)?|постав(?:те)?|'
    r'заплануй(?:те)?|'
    r'закінчити|завершити|доробити|'
    r'купити|придбати|зробити|виконати|'
    r'здати|написати|підготувати|'
    r'вивчити|повторити|прочитати|почитати|'
    r'подзвонити|зателефонувати|прибрати|'
    r'помити|сходити|піти|ходити|забрати|відправити|'
    r'зустрітися|побачитися|тренуватися|займатися|'
    r'прогулятися|прогулятись|погуляти|гуляти|полагодити|починити|відремонтувати|змайструвати|'
    r'(?:з|із|зі)\s+[а-яіїєґa-z0-9\x27’ʼ]+\s+(?:прогулятись|прогулятися|погуляти|гуляти|зустрітися|побачитися|піти|сходити|поговорити)|'
    r'оплатити|перевірити|розв[\x27’ʼ]?язати|'
    r'захистити|закрити|випивати|пити|'
    r'add|create|schedule|remind|buy|make|do|finish|submit|write|prepare|study|read|call|clean|go\s+to|meet|pay|check|solve|'
    r'звичк[ау]|habit|дз|домашк[ау]|домашн[єе]|homework|assignment|лаб[ау]|лабораторн[ау]|'
    r'лр|мкр|ргр|звіт|'
    r'(?:о|об|в|у|на|at)\s+\d{1,2}(?:[:.]\d{2}|\s*(?:ранку|вечора|дня|ночі|годин[аиіїу]?|час(?:у)?|am|pm|a\.m\.|p\.m\.|o[\x27’ʼ]?clock))|'
    r'(?:о|об|в|у|на)\s+(?:перш(?:ій|у)|друг(?:ій|у)|трет(?:ій|ю)|четверт(?:ій|у)|п[\x27’ʼ]?ят(?:ій|у)|шост(?:ій|у)|сьом(?:ій|у)|восьм(?:ій|у)|дев[\x27’ʼ]?ят(?:ій|у)|десят(?:ій|у)|одинадцят(?:ій|у)|дванадцят(?:ій|у)|сім|вісім)(?:\s+(?:годин[аиіїуою]?|год|вечора|ранку|дня|ночі))?|'
    r'(?:з|із|зі|від|from)\s+\d{1,2}(?:[:.]\d{2})?\s*(?:до|по|to|-|–)\s*\d{1,2}'
    r')(?![а-яіїєґa-z0-9])';

class _ParsedTimeInfo {
  final int hour;
  final int minute;
  final int durationMinutes;
  final int? pairNumber;
  final String? endTimeStr;

  /// The logical day of a time counted from now ("через 6 годин").
  final DateTime? day;

  _ParsedTimeInfo({
    required this.hour,
    required this.minute,
    required this.durationMinutes,
    this.pairNumber,
    this.endTimeStr,
    this.day,
  });
}

// Compiled once: the parser runs these on every voice command, and
// building a RegExp each time cost more than the matching. A RegExp
// has no state, so one object serves every call.
final _re1 = RegExp(r"[^a-zа-яіїєґ'’]+");
final _re2 = RegExp(
  r'^(?:що(?=\s+(?:завтра|сьогодні|в|у)\s.*\p{L}ти(?!\p{L}))|добр(?:ого|ий)\s+(?:ранку|дня|день|вечора|вечір)|що(?:\s+там)?(?:\s+ще)?(?:\s+а)?(?=\s+\p{L}+ти(?!\p{L}))|ага|угу|план\s+(?:такий|простий)|(?:хотів|хотіла|хотіли)\s+(?:би|б)|було\s+(?:би|б)\s+(?:добре|класно|круто)|пора\s+(?:вже)?|в\s+загальному|стривай|(?:чи\s+)?(?:можеш|можна|міг\s+би|могла\s+б)\s+(?:мені\s+)?(?:додати|записати|створити|поставити|нагадати)|до\s+речі|(?:(?:я|ой)\s+)?(?:забув|забула|згадав|згадала)(?=\s)|напевно|мабуть|ой|ай|ем|е-е|блін|що\s+я\s+(?:хотів|хотіла|хотел)\s+(?:сказати|додати|сказать)|а\s+давай|забу(?:в|ла)(?=\s*,)|а\s+ну-?ка|а\s+ну|ну-?ка|ану-?ка|так|ну|окей|ок|добре|значить|слухай|дивись|отже|загалом|коротше|будь\s+ласка|будь-ласка|прошу|привіт|давай|ok|okay|well|so|please|hey|hi)(?!\p{L})\s*[,!.:;\-–—]*\s*',
  caseSensitive: false,
  unicode: true,
);
final _re3 = RegExp(
  r',\s*(?:будь\s+ласка|будь-ласка|please)\s*,?\s*',
  caseSensitive: false,
  unicode: true,
);
final _re4 = RegExp(
  r',?\s*(?:про\s+те\s*,?\s*)?щоб\s+я\s+(?:міг|могла)\s*,?\s*',
  caseSensitive: false,
  unicode: true,
);
final _re5 = RegExp(
  r',?\s*про\s+те\s*,\s*(?:щоб|що|як)\s+',
  caseSensitive: false,
  unicode: true,
);
final _re7 = RegExp(
  r',\s*те\s+що\s+',
  caseSensitive: false,
  unicode: true,
);
final _re8 = RegExp(
  r',\s*(?:що|щоб)\s+(?=(?:мені|я|потрібно|треба)\b)',
  caseSensitive: false,
  unicode: true,
);
final _re9 = RegExp(
  r',\s*ну\s+(?=(?:мені|я|на|о|об|в|у)\b)',
  caseSensitive: false,
  unicode: true,
);
// A sentence end: not after a short form ("укр. мова", "вул. Лесі").
final _re10 = RegExp(
    r'\.{2,}|\n+|;\s*|[.!?]+(?=\s+[А-ЯA-Z0-9ВуУіІ]|\s*$)|'
    r'(?<=[\p{L}\d]{3})(?<!(?:^|\s)(?:укр|англ|нім|вул|буд|тел|проф|доц|грн|год|хвил|стор|див|грам|літ))[.!?]+(?=\s+\p{L})',
    unicode: true);
final _re11 = RegExp(
  r'(?:^|[.,!?:;\s]+)(?=(?:в|у|in)\s+(?:план(?:[іе]?|ом|у)?(?:\s+на\s+день)?|задач(?:ах|і|а|ам|у)|завданнях|завданні|завдання|розклад(?:[іе]?|ом|у)?|звичк(?:ах|і|а|у))' +
  FastUkrainianVoiceParser._wbEnd +
  r')',
  caseSensitive: false,
  unicode: true,
);
final _re12 = RegExp(
  r'(?:^|[.,!?:;\s]+)(?:а\s+|і\s+|та\s+)?(?=(?:потім|далі|на\s+(?:сьогодні(?:\s+завтра)?|завтра|післязавтра|цей\s+тиждень|наступний\s+тиждень))' +
  FastUkrainianVoiceParser._wbEnd +
  r')',
  caseSensitive: false,
  unicode: true,
);
final _re13 = RegExp(
  r'(?:,\s*|\s+)(?:та|і|й|а\s+також|також|і\s+ще|та\s+ще|плюс|and\s+also|and|also|plus|then)\s+(?:a\s+|an\s+)?(?:нов[уіеий]\s+|new\s+)?(звичк[уаи]|habit|завдання|задач[уаи]|справ[уаи]|task)' +
  FastUkrainianVoiceParser._wbEnd,
  caseSensitive: false,
  unicode: true,
);
final _re14 = RegExp(
  r'(?:,\s*|\s+)(?:а\s+також|і\s+ще|та\s+ще|також|потім|далі|плюс|and\s+then|and\s+also|then|also|і|й|та|а|and)\s+(?=' +
  _clauseStarterPattern +
  r')',
  caseSensitive: false,
  unicode: true,
);
final _re15 = RegExp(
  r',\s*(?=' +
  _clauseStarterPattern +
  r'|(?:сьогодні|завтра|післязавтра|today|tomorrow)' +
  FastUkrainianVoiceParser._wbEnd +
  r')',
  caseSensitive: false,
  unicode: true,
);
final _re16 = RegExp(r'\btomorrow\b', caseSensitive: false);
final _re17 = RegExp(
  r'(на\s+(?:цей\s+)?тиждень|тижнев' +
  FastUkrainianVoiceParser._w +
  r'+\s+завдання|протягом\s+тижня|this\s+week|for\s+the\s+week|weekly\s+task)',
  caseSensitive: false,
  unicode: true,
);
final _re18 = RegExp(
  r'(термінов|негайн|срочн|висок' +
  FastUkrainianVoiceParser._w +
  r'*\s+пріоритет|дуже\s+важлив|\burgent\b|\bhigh\s+priority\b|\basap\b)',
  caseSensitive: false,
  unicode: true,
);
final _re19 = RegExp(
  r'(середн' +
  FastUkrainianVoiceParser._w +
  r'*\s+пріоритет|' +
  FastUkrainianVoiceParser._wbStart +
  r'важлив|\bmedium\s+priority\b|\bimportant\b)',
  caseSensitive: false,
  unicode: true,
);

final _re21 = RegExp(
  r'(звичк|\bhabit\b|\bhabits\b)',
  caseSensitive: false,
  unicode: true,
);
final _re48 = RegExp(r'[a-zA-Z]');
final _re49 = RegExp(r'[а-яёіїєґА-ЯЁІЇЄҐ]');
final _re129 = RegExp(r'^make\s+', caseSensitive: false);
final _re130 = RegExp(r'^buy\s+', caseSensitive: false);
final _re131 = RegExp(r'^call\s+', caseSensitive: false);
final _re132 = RegExp(r'^read\s+', caseSensitive: false);
final _re133 = RegExp(r'^write\s+', caseSensitive: false);
final _re134 = RegExp(r'^prepare\s+', caseSensitive: false);
final _re135 = RegExp(r'^finish\s+', caseSensitive: false);
final _re136 = RegExp(r'^submit\s+', caseSensitive: false);
final _re137 = RegExp(r'^meet\s+(?:with\s+)?', caseSensitive: false);
final _re138 = RegExp(r'^go\s+to\s+(?:the\s+)?', caseSensitive: false);
final _re139 = RegExp(r'\bcoffee\b', caseSensitive: false);
final _re140 = RegExp(r'\bmilk\b', caseSensitive: false);
final _re141 = RegExp(r'\bbread\b', caseSensitive: false);
final _re142 = RegExp(r'\bwater\b', caseSensitive: false);
final _re143 = RegExp(r'\bgym\b', caseSensitive: false);
final _re144 = RegExp(r'\bworkout\b', caseSensitive: false);
final _re145 = RegExp(r'\bhomework\b', caseSensitive: false);
final _re146 = RegExp(r'\bfriend\b', caseSensitive: false);
final _re147 = RegExp(
  r'^(?:випивати|пити|випити)\s+(\d+(?:[.,]\d+)?)\s*(?:літр[аиів]?|л)\s+(?:води)$',
  caseSensitive: false,
  unicode: true,
);
final _re148 = RegExp(
  r'^(?:закінчити|завершити|доробити|зробити|здати|виконати)\s+(першу|другу|третю|четверту|п[\x27’ʼ]?яту|\d+(?:-?[уїй])?)\s+(?:лабораторну(?:\s+роботу)?|лабу|лр)$',
  caseSensitive: false,
  unicode: true,
);
final _re149 = RegExp(
  r'^(?:доробити|закінчити|завершити)\s+',
  caseSensitive: false,
  unicode: true
);
final _re150 = RegExp(r'^(?:зробити)\s+', caseSensitive: false, unicode: true);
final _re151 = RegExp(
  r'^(?:купити|придбати)\s+',
  caseSensitive: false, unicode: true
);
final _re152 = RegExp(
  r'^(?:ходити\s+в|піти\s+в|сходити\s+в)\s+',
  caseSensitive: false,
  unicode: true
);
final _re153 = RegExp(
  r'^зустрітися\s+',
  caseSensitive: false, unicode: true
);
final _re154 = RegExp(
  r'^(?:подзвонити|зателефонувати)\s+',
  caseSensitive: false, unicode: true
);
final _re155 = RegExp(
  r'^(?:прочитати|читати|почитати)\s+',
  caseSensitive: false, unicode: true
);
final _re156 = RegExp(
  r'^написати\s+',
  caseSensitive: false, unicode: true
);
final _re157 = RegExp(
  r'^(?:підготувати)\s+',
  caseSensitive: false, unicode: true
);
final _re158 = RegExp(r'^(?:здати)\s+', caseSensitive: false, unicode: true);
final _re159 = RegExp(r'^вивчити\s+', caseSensitive: false, unicode: true);
final _re160 = RegExp(
  r'(?<![а-яіїєґa-z0-9])(?:каву|кава)(?![а-яіїєґa-z0-9])',
  caseSensitive: false, unicode: true
);
final _re161 = RegExp(
  r'(?<![а-яіїєґa-z0-9])молоко(?![а-яіїєґa-z0-9])',
  caseSensitive: false, unicode: true
);
final _re162 = RegExp(
  r'(?<![а-яіїєґa-z0-9])хліб(?![а-яіїєґa-z0-9])',
  caseSensitive: false, unicode: true
);
final _re163 = RegExp(
  r'(?<![а-яіїєґa-z0-9])(?:воду|вода)(?![а-яіїєґa-z0-9])',
  caseSensitive: false, unicode: true
);
final _re164 = RegExp(
  r'(?<![а-яіїєґa-z0-9])зал(?![а-яіїєґa-z0-9])',
  caseSensitive: false, unicode: true
);
final _re165 = RegExp(
  r'(?<![а-яіїєґa-z0-9])тренування(?![а-яіїєґa-z0-9])',
  caseSensitive: false,
  unicode: true
);
final _re166 = RegExp(
  r'(?<![а-яіїєґa-z0-9])(?:книгу|книга)(?![а-яіїєґa-z0-9])',
  caseSensitive: false, unicode: true
);
final _re167 = RegExp(
  r'(?<![а-яіїєґa-z0-9])(?:лабу|лабораторну)(?![а-яіїєґa-z0-9])',
  caseSensitive: false,
  unicode: true
);
final _re168 = RegExp(
  r'(?<![а-яіїєґa-z0-9])з\s+другом(?![а-яіїєґa-z0-9])',
  caseSensitive: false,
  unicode: true
);
final _re169 = RegExp(
  r'(?<![а-яіїєґa-z0-9])(?:дз|домашку|домашка)(?![а-яіїєґa-z0-9])',
  caseSensitive: false,
  unicode: true
);
final _re170 = RegExp(
  r'(?<![а-яіїєґa-z0-9])з\s+хімії(?![а-яіїєґa-z0-9])',
  caseSensitive: false,
  unicode: true
);
final _re171 = RegExp(
  r'(?<![а-яіїєґa-z0-9])з\s+фізики(?![а-яіїєґa-z0-9])',
  caseSensitive: false,
  unicode: true
);
final _re172 = RegExp(
  r'(?<![а-яіїєґa-z0-9])з\s+математики(?![а-яіїєґa-z0-9])',
  caseSensitive: false,
  unicode: true
);
final _re173 = RegExp(r'[а-яёіїєґА-ЯЁІЇЄҐ]');
final _re174 = RegExp(
  r'(вищ' +
  FastUkrainianVoiceParser._w +
  r'*\s+математ|' +
  FastUkrainianVoiceParser._wbStart +
  r'математ' +
  FastUkrainianVoiceParser._w +
  r'*|' +
  FastUkrainianVoiceParser._wbStart +
  r'вишк[ауиі]' +
  FastUkrainianVoiceParser._wbEnd +
  r'|' +
  FastUkrainianVoiceParser._wbStart +
  r'вишмат|' +
  FastUkrainianVoiceParser._wbStart +
  r'матан|\bmath\b|\bmathematics\b|\bcalculus\b|\bhigher\s+math\b)',
  caseSensitive: false,
  unicode: true,
);
final _re175 = RegExp(
  r'(загальн' +
  FastUkrainianVoiceParser._w +
  r'*\s+фізик|' + FastUkrainianVoiceParser._wbStart + r'ф[іи]зик|\bphysics\b)',
  caseSensitive: false,
  unicode: true,
);
final _re176 = RegExp(
  FastUkrainianVoiceParser._wbStart + r'(?:хімі[яїюєю]|хими[яиюей]|chemistry)' + FastUkrainianVoiceParser._wbEnd,
  caseSensitive: false,
  unicode: true,
);
final _re177 = RegExp(
  r'(технолог' +
  FastUkrainianVoiceParser._w +
  r'*\s+конструкц|конструкц' +
  FastUkrainianVoiceParser._w +
  r'*\s+матеріал|' +
  FastUkrainianVoiceParser._wbStart +
  r'ткм' +
  FastUkrainianVoiceParser._wbEnd +
  r'|матеріалознавств|\bmaterials\s+science\b)',
  caseSensitive: false,
  unicode: true,
);
final _re178 = RegExp(
  r'(основ' +
  FastUkrainianVoiceParser._w +
  r'*\s+національн' +
  FastUkrainianVoiceParser._w +
  r'*\s+спротив|національн' +
  FastUkrainianVoiceParser._w +
  r'*\s+спротив|нацспротив|' +
  FastUkrainianVoiceParser._wbStart +
  r'спротив|' +
  FastUkrainianVoiceParser._wbStart +
  r'онс' +
  FastUkrainianVoiceParser._wbEnd +
  r'|\bnational\s+resistance\b)',
  caseSensitive: false,
  unicode: true,
);
final _re179 = RegExp(
  r'(англійськ|іноземн' +
  FastUkrainianVoiceParser._w +
  r'*\s+мов|' +
  FastUkrainianVoiceParser._wbStart +
  r'інгліш|' +
  FastUkrainianVoiceParser._wbStart +
  r'english' +
  FastUkrainianVoiceParser._wbEnd +
  r')',
  caseSensitive: false,
  unicode: true,
);
final _re180 = RegExp(
  r'(інженерн' +
  FastUkrainianVoiceParser._w +
  r'*\s+(?:та\s+)?(?:комп[\x27’ʼ]?ютерн' +
  FastUkrainianVoiceParser._w +
  r'*\s+)?графік|комп[\x27’ʼ]?ютерн' +
  FastUkrainianVoiceParser._w +
  r'*\s+графік|' +
  FastUkrainianVoiceParser._wbStart +
  r'інжграф|' +
  FastUkrainianVoiceParser._wbStart +
  r'ікг' +
  FastUkrainianVoiceParser._wbEnd +
  r'|' +
  FastUkrainianVoiceParser._wbStart +
  r'кресленн|\bengineering\s+graphics\b)',
  caseSensitive: false,
  unicode: true,
);
final _re181 = RegExp(
  r'(програмуван|программирован|' +
  FastUkrainianVoiceParser._wbStart +
  r'прог[ауи]' +
  FastUkrainianVoiceParser._wbEnd +
  r'|' +
  FastUkrainianVoiceParser._wbStart +
  r'інформатик|\bprogramming\b|\bcomputer\s+science\b|\binformatics\b)',
  caseSensitive: false,
  unicode: true,
);
final _re182 = RegExp(
  r'(?:предмет|дисципліна|пара\s+з|пару\s+з|урок\s+з|лекція\s+з|практика\s+з|лаба\s+з|дз\s+з|домашка\s+з)\s+([а-яіїєґА-ЯІЇЄҐa-zA-Z0-9\-\s]{3,35})',
  caseSensitive: false,
  unicode: true,
);
final _re183 = RegExp(
  FastUkrainianVoiceParser._wbStart +
  r'(на\s+завтра|завтра|сьогодні|в\s+розклад.*|у\s+розклад.*|о\s+\d+.*|в\s+\d+.*|на\s+\d+.*|у\s+понеділок.*|в\s+понеділок.*|у\s+вівторок.*|в\s+серед.*|у\s+четвер.*|в\s+четвер.*|[ув]\s+п[\x27’ʼ]?ятниц.*|в\s+субот.*)',
  caseSensitive: false,
  unicode: true,
);
final _re184 = RegExp(
  FastUkrainianVoiceParser._wbStart +
  r'(?:дз|домашк' +
  FastUkrainianVoiceParser._w +
  r'*|домашн' +
  FastUkrainianVoiceParser._w +
  r'+\s+завдан' +
  FastUkrainianVoiceParser._w +
  r'*|задач\p{L}*\s+(?:з|із|зі|по)\s+(?!робот|беклог|спис|про[єе]кт|джир|дошк|трекер)\p{L}{4,}|курсач\p{L}*|доповід\p{L}*\s+з|мкр|модульн' +
  FastUkrainianVoiceParser._w +
  r'*\s+контрольн' +
  FastUkrainianVoiceParser._w +
  r'*|ргр|розрахунков' +
  FastUkrainianVoiceParser._w +
  r'*|захист\p{L}*\s+лаб\p{L}*|курсов' +
  FastUkrainianVoiceParser._w +
  r'*|колоквіум' +
  FastUkrainianVoiceParser._w +
  r'*|завдання\s+(?:в\s+|у\s+|по\s+)?кпі|задача\s+(?:в\s+)?кпі|кпі|homework|assignment|lab\s+report|coursework|kpi\s+task)' +
  FastUkrainianVoiceParser._wbEnd,
  caseSensitive: false,
  unicode: true,
);
final _re185 = RegExp(
  FastUkrainianVoiceParser._wbStart +
  r'(?:лаб[ауиі]|лабораторн' +
  FastUkrainianVoiceParser._w +
  r'*|лр|звіт|здати|зробити|підготувати|захистити|lab|report|submit|prepare)' +
  FastUkrainianVoiceParser._wbEnd,
  caseSensitive: false,
  unicode: true,
);
final _re186 = RegExp(
  FastUkrainianVoiceParser._wbStart +
  r'(?:лаб[ауиі]|лабораторн' +
  FastUkrainianVoiceParser._w +
  r'*|лр|контрольн(?:а|у|ої|ій|і\s+робот)|реферат' +
  FastUkrainianVoiceParser._w +
  r'*|залік' +
  FastUkrainianVoiceParser._w +
  r'*|екзамен' +
  FastUkrainianVoiceParser._w +
  r'*|іспит' +
  FastUkrainianVoiceParser._w +
  r'*)' +
  FastUkrainianVoiceParser._wbEnd,
  caseSensitive: false,
  unicode: true,
);
final _re187 = RegExp(
  r'(понеділ|' +
  FastUkrainianVoiceParser._wbStart +
  r'(?:у|в|на)\s+пн' +
  FastUkrainianVoiceParser._wbEnd +
  r'|\bmonday\b)',
  caseSensitive: false,
  unicode: true,
);
final _re188 = RegExp(
  r'(вівтор|' +
  FastUkrainianVoiceParser._wbStart +
  r'(?:у|в|на)\s+вт' +
  FastUkrainianVoiceParser._wbEnd +
  r'|\btuesday\b)',
  caseSensitive: false,
  unicode: true,
);
final _re189 = RegExp(
  // Whole words only: "середині" (middle) is not Wednesday.
  r'(серед(?:[ауиі]|ах|ам)' +
  FastUkrainianVoiceParser._wbEnd +
  r'|' +
  FastUkrainianVoiceParser._wbStart +
  r'(?:у|в|на)\s+ср' +
  FastUkrainianVoiceParser._wbEnd +
  r'|\bwednesday\b)',
  caseSensitive: false,
  unicode: true,
);
final _re190 = RegExp(
  // Whole words only: "четверту пару" (the 4th class) is not Thursday.
  r'(четвер(?:г\p{L}*|ові)?' +
  FastUkrainianVoiceParser._wbEnd +
  r'|' +
  FastUkrainianVoiceParser._wbStart +
  r'(?:у|в|на)\s+чт' +
  FastUkrainianVoiceParser._wbEnd +
  r'|\bthursday\b)',
  caseSensitive: false,
  unicode: true,
);
final _re191 = RegExp(
  r'(п[\x27’ʼ]?ятниц|' +
  FastUkrainianVoiceParser._wbStart +
  r'(?:у|в|на)\s+пт' +
  FastUkrainianVoiceParser._wbEnd +
  r'|\bfriday\b)',
  caseSensitive: false,
  unicode: true,
);
final _re192 = RegExp(
  r'(субот(?!ник)|' +
  FastUkrainianVoiceParser._wbStart +
  r'(?:у|в|на)\s+сб' +
  FastUkrainianVoiceParser._wbEnd +
  r'|\bsaturday\b)',
  caseSensitive: false,
  unicode: true,
);
final _re193 = RegExp(
  r'(неділ[яюі]|' +
  FastUkrainianVoiceParser._wbStart +
  r'(?:у|в|на)\s+нд' +
  FastUkrainianVoiceParser._wbEnd +
  r'|\bsunday\b)',
  caseSensitive: false,
  unicode: true,
);
final _re194 = RegExp(
  // Word starts only: "подзвони" is not study, "залишити" is not a gym.
  r'((?<![а-яіїєґa-z0-9])(спорт|тренув|біг|пробіжк|фітнес|здоров|медит|вод(а|и|у|ою|ичк)|зал(і|у|а|ом)?(?![а-яіїєґa-z0-9]))|\bgym\b|\bworkout\b|\brun\b|\bwater\b|\bmeditat)',
  caseSensitive: false,
  unicode: true,
);
final _re195 = RegExp(
  r'((?<![а-яіїєґa-z0-9])(лаб|лекц|практик|кпі|домашк|хімі|фізик|матем|(пар(а|и|у|ою|і)|дз)(?![а-яіїєґa-z0-9]))|\bhomework\b|\blecture\b|\bstudy\b|\bmath\b|\bphysics\b|\bchemistry\b)',
  caseSensitive: false,
  unicode: true,
);
final _re196 = RegExp(
  r'(код|програмув|пет-проєкт|github|leetcode|дебаг|\bcode\b|\bcoding\b)',
  caseSensitive: false,
  unicode: true,
);
final _re197 = RegExp(
  r'(робот|проєкт|проект|зустріч|мітинг|дзвінок|\bwork\b|\bmeeting\b|\bcall\b|\bproject\b)',
  caseSensitive: false,
  unicode: true,
);
final _re198 = RegExp(
  r'^(?:а\s+ну-?ка|а\s+ну|ну-?ка|ану-?ка|так|ну|отже|значить|слухай|дивись|потім|далі|коротше|окей|ок|добре|well|so|okay|ok|hey)(?!\p{L})\s*[,.:;\-–—]*\s*',
  caseSensitive: false,
  unicode: true,
);
final _re199 = RegExp(
  r'^(?:будь\s+ласка|будь-ласка|прошу|please)\s*[,.:;\-–—]*\s*',
  caseSensitive: false,
  unicode: true,
);
final _re200 = RegExp(
  r'^(?:додай(?:те)?|створи(?:ти)?)\s*(?:,?\s*(?:щоб\s+було|щоб))\s*[,.:;\-–—]*\s*',
  caseSensitive: false,
  unicode: true,
);
final _re201 = RegExp(
  r'^(?:в\s+плані\s+на\s+день|у\s+плані\s+на\s+день|в\s+плані|у\s+плані|в\s+задачах|у\s+задачах|в\s+завданнях|у\s+завданнях|в\s+задачі|у\s+задачі|в\s+розкладі|у\s+розкладі|в\s+розклад|у\s+розклад)\s*[:,-]?\s*',
  caseSensitive: false,
  unicode: true,
);
final _re202 = RegExp(
  r'^(?:а\s+)?на\s+(?:сьогодні\s+завтра|сьогодні|завтра|післязавтра|цей\s+тиждень|наступний\s+тиждень)\s*[:,-]?\s*',
  caseSensitive: false,
  unicode: true,
);
final _re203 = RegExp(
  r'^(?:мені\s+вже\s+потрібно)\s*[,.:;\-–—]*\s*',
  caseSensitive: false,
  unicode: true,
);
final _re204 = RegExp(
  r'^(?:додай(?:те)?|створи(?:ти)?|запиши(?:те)?|закинь(?:те)?|постав(?:те)?|заплануй(?:те)?|нагадай(?:те)?)(?!\p{L})\s*(?:,?\s*мені)?\s*(?:,?\s*(?:будь\s+ласка|будь-ласка))?\s*[,.:;\-–—]*\s*',
  caseSensitive: false,
  unicode: true,
);
final _re205 = RegExp(
  r'^(?:щоб\s+я\s+(?:міг|могла|не\s+забув|не\s+забула))\s*[,.:;\-–—]*\s*',
  caseSensitive: false,
  unicode: true,
);
final _re206 = RegExp(
  r'^(?:про\s+те\s*,?\s*щоб(?:\s+я)?|те\s*,?\s*що\s*(?:в\s+мене\s+буде|буде)?|в\s+мене\s+буде|буде|те\s+що|щоб\s+я|що\s+мені)\s*[,.:;\-–—]*\s*',
  caseSensitive: false,
  unicode: true,
);
final _re207 = RegExp(
  r'^(?:мені|я)\s*[,.:;\-–—]*\s*(?=(?:потрібно|треба|необхідно|хочу|маю|на\s+|о\s+|об\s+|в\s+|у\s+|випивав|випивала|пив|пила|ходив|ходила|бігав|бігала|робив|робила|читав|читала|займався|займалася|тренувався|тренувалася|прокидався|прокидалася|лягав|лягала|вставав|вставала))',
  caseSensitive: false,
  unicode: true,
);
final _re208 = RegExp(
  r'^(?:мені\s+|я\s+)?(?:потрібно|треба|необхідно|хочу|маю)\s*(?:буде\s+)?[,.:;\-–—]*\s*',
  caseSensitive: false,
  unicode: true,
);
final _re209 = RegExp(
  r'^(?:i\s+need\s+to|i\s+have\s+to|i\s+want\s+to|remind\s+me\s+to|add\s+a\s+habit\s+that\s+i|add\s+a\s+habit\s+to|add\s+a\s+task\s+to|add\s+task|add\s+habit|new\s+habit|new\s+task|schedule|add|create)\s+',
  caseSensitive: false,
  unicode: true,
);
final _re210 = RegExp(
  r'^(?:в\s+план|у\s+план|в\s+розклад|у\s+розклад|в\s+кпі|у\s+кпі)\s*[:,-]?\s*',
  caseSensitive: false,
  unicode: true,
);
final _re211 = RegExp(
  r'^(?:нов[уіеий]\s+|new\s+)?(?:звичку|habit|завдання|задачу|справу|task|план|пару)\s*(?:в\s+кпі\s+|у\s+кпі\s+|)?(?:про\s+те\s*,?\s*щоб(?:\s+я)?\s*|те\s+що\s*|щоб(?:\s+я)?\s*)?(?::\s*|,?\s+)',
  caseSensitive: false,
  unicode: true,
);
final _re212 = RegExp(
  r'^(?:звичка|habit|завдання|задача|справа|task)\s*(?:в\s+кпі\s+|у\s+кпі\s+|)?(?::\s*|,?\s+)',
  caseSensitive: false,
  unicode: true,
);
final _re213 = RegExp(
  r'^(?:кожен\s+день|кожний\s+день|щодня|щоденно|every\s+day|daily)\s*[,.:;\-–—]*\s*',
  caseSensitive: false,
  unicode: true,
);
final _re214 = RegExp(r'^випивав(?=\s)', caseSensitive: false, unicode: true);
final _re215 = RegExp(r'^випивала(?=\s)', caseSensitive: false, unicode: true);
final _re216 = RegExp(r'^пив(?=\s)', caseSensitive: false, unicode: true);
final _re217 = RegExp(r'^пила(?=\s)', caseSensitive: false, unicode: true);
final _re218 = RegExp(r'^ходив(?=\s)', caseSensitive: false, unicode: true);
final _re219 = RegExp(r'^ходила(?=\s)', caseSensitive: false, unicode: true);
final _re220 = RegExp(r'^бігав(?=\s)', caseSensitive: false, unicode: true);
final _re221 = RegExp(r'^бігала(?=\s)', caseSensitive: false, unicode: true);
final _re222 = RegExp(r'^робив(?=\s)', caseSensitive: false, unicode: true);
final _re223 = RegExp(r'^робила(?=\s)', caseSensitive: false, unicode: true);
final _re224 = RegExp(r'^читав(?=\s)', caseSensitive: false, unicode: true);
final _re225 = RegExp(r'^читала(?=\s)', caseSensitive: false, unicode: true);
final _re226 = RegExp(r'^займався(?=\s)', caseSensitive: false, unicode: true);
final _re227 = RegExp(r'^займалася(?=\s)', caseSensitive: false, unicode: true);
final _re228 = RegExp(r'^тренувався(?=\s)', caseSensitive: false, unicode: true);
final _re229 = RegExp(r'^тренувалася(?=\s)', caseSensitive: false, unicode: true);
final _re230 = RegExp(r'^прокидався(?=\s)', caseSensitive: false, unicode: true);
final _re231 = RegExp(r'^прокидалася(?=\s)', caseSensitive: false, unicode: true);
final _re232 = RegExp(r'^лягав(?=\s)', caseSensitive: false, unicode: true);
final _re233 = RegExp(r'^лягала(?=\s)', caseSensitive: false, unicode: true);
final _re234 = RegExp(r'^вставав(?=\s)', caseSensitive: false, unicode: true);
final _re235 = RegExp(r'^вставала(?=\s)', caseSensitive: false, unicode: true);
// No "пари" after a number: "2 пари шкарпеток" is a count, not class 2.
final _re236 = RegExp(
  r'(?:' +
  FastUkrainianVoiceParser._wbStart +
  r'(?:на|в|у|о|об|on|at)\s+)?' +
  FastUkrainianVoiceParser._wbStart +
  r'(?:[1-5](?:-?(?:ша|га|тя|та|а|шу|гу|тю|ту|у|й|ій|я|ю|st|nd|rd|th))?|перш[ауій]|друг[ауій]|трет[яюій]|четверт[ауій]|п[\x27’ʼ]?ят[ауій]|first|second|third|fourth|fifth)\s+(?:пар(?:а|у|і|ою|е)|pair|class)' +
  FastUkrainianVoiceParser._wbEnd,
  caseSensitive: false,
  unicode: true,
);
final _re237 = RegExp(
  FastUkrainianVoiceParser._wbStart + r'пар[ауіи]\s*№?\s*[1-5]' + FastUkrainianVoiceParser._wbEnd,
  caseSensitive: false, unicode: true
);
final _re238 = RegExp(
  FastUkrainianVoiceParser._wbStart +
  r'(?:з|із|зі|від|from)\s+\d{1,2}(?:[:.]\d{2})?(?:\s*(?:ранку|дня|вечора|ночі|am|pm|a\.m\.|p\.m\.))?\s*(?:до|по|to|-|–|—)\s*\d{1,2}(?:[:.]\d{2})?(?:\s*(?:ранку|дня|вечора|ночі|годин[аиіїуою]?|год|am|pm|a\.m\.|p\.m\.))?' +
  FastUkrainianVoiceParser._wbEnd,
  caseSensitive: false,
  unicode: true,
);
final _re239 = RegExp(r'\b\d{1,2}[:.]\d{2}\s*(?:-|–|—|до|to)\s*\d{1,2}[:.]\d{2}\b');
final _re240 = RegExp(
  r'(?:' +
  FastUkrainianVoiceParser._wbStart +
  r'(?:о|об|в|у|на|до|біля|at|by)\s+)?\b\d{1,2}[:.]\d{2}\b(?:\s*(?:годин[аиіїуою]?|год|ранку|дня|вечора|ночі|am|pm|a\.m\.|p\.m\.))?',
  caseSensitive: false,
  unicode: true,
);
final _re241 = RegExp(
  r'(?:' +
  FastUkrainianVoiceParser._wbStart +
  r'(?:at|by)\s+)?\b\d{1,2}\s*(?:am|pm|a\.m\.|p\.m\.|o[\x27’ʼ]?clock)(?:\s+in\s+the\s+(?:morning|afternoon|evening))?' +
  FastUkrainianVoiceParser._wbEnd,
  caseSensitive: false,
  unicode: true,
);
final _re242 = RegExp(
  FastUkrainianVoiceParser._wbStart +
  r'at\s+\d{1,2}(?:\s+in\s+the\s+(?:morning|afternoon|evening))?' +
  FastUkrainianVoiceParser._wbEnd,
  caseSensitive: false,
  unicode: true,
);
final _re243 = RegExp(
  r'(?:' +
  FastUkrainianVoiceParser._wbStart +
  r'(?:о|об|в|у|на|до)\s+)?\b\d{1,2}(?:\s*-\s*(?:й|ій|ої|му|у|ї)|(?:й|ій|ої|му|у|ї))?\s*(?:годин[аиіїуою]?|год|час)\s*(?:ранку|дня|вечора|ночі)?' +
  FastUkrainianVoiceParser._wbEnd,
  caseSensitive: false,
  unicode: true,
);
final _re244 = RegExp(
  r'(?:' +
  FastUkrainianVoiceParser._wbStart +
  r'(?:о|об|в|у|на|до)\s+)?\b\d{1,2}(?:\s*-\s*(?:й|ій|ої|му|у|ї)|(?:й|ій|ої|му|у|ї))?\s+(?:ранку|дня|вечора|ночі)' +
  FastUkrainianVoiceParser._wbEnd,
  caseSensitive: false,
  unicode: true,
);
final _re245 = RegExp(
  FastUkrainianVoiceParser._wbStart +
  r'(?:о|об|в|у|на)\s+\d{1,2}(?:\s*-\s*(?:й|ій|ої|му|у|ї)|(?:й|ій|ої|му|у|ї))?(?:\s+(?:ранку|дня|вечора|ночі))?' +
  FastUkrainianVoiceParser._wbEnd,
  caseSensitive: false,
  unicode: true,
);
final _re247 = RegExp(
  FastUkrainianVoiceParser._wbStart +
  r'(?:(?:на|до|by|for|until)\s+)?(?:сьогодні(?:шнього\s+дня)?|завтра(?:шнього\s+дня)?|післязавтра(?:шнього\s+дня)?|today|tomorrow)' +
  FastUkrainianVoiceParser._wbEnd,
  caseSensitive: false,
  unicode: true,
);
final _re248 = RegExp(
  FastUkrainianVoiceParser._wbStart +
  r'(?:кожен\s+день|кожний\s+день|щодня|щоденно|every\s+day|daily)' +
  FastUkrainianVoiceParser._wbEnd,
  caseSensitive: false,
  unicode: true,
);
final _re249 = RegExp(
  FastUkrainianVoiceParser._wbStart +
  r'(?:з\s+будильником|без\s+будильника|будильник|нагадування|with\s+alarm|without\s+alarm)' +
  FastUkrainianVoiceParser._wbEnd,
  caseSensitive: false,
  unicode: true,
);
final _re250 = RegExp(
  FastUkrainianVoiceParser._wbStart +
  r'(?:(?:у|в|на|on)\s+)?(?:понеділ(?:ок|ка)?|вівтор(?:ок|ка)?|серед[ау]|четвер(?:га)?|п[\x27’ʼ]?ятниц[юя]|субот[уа]|неділ[юя]|monday|tuesday|wednesday|thursday|friday|saturday|sunday)' +
  FastUkrainianVoiceParser._wbEnd,
  caseSensitive: false,
  unicode: true,
);
final _re251 = RegExp(
  FastUkrainianVoiceParser._wbStart +
      r'(?:через|in)\s+(?:' +
      FastUkrainianVoiceParser._numberWord +
      r'|two|three|four|five|six|seven)\s+(?:дн[іівяей]+|days?)' +
      FastUkrainianVoiceParser._wbEnd,
  caseSensitive: false,
  unicode: true,
);
final _re252 = RegExp(r'\s+');
final _re253 = RegExp(r'^[,.:;\-–—]+\s*|\s*[,.:;\-–—]+$');
final _re254 = RegExp(
  FastUkrainianVoiceParser._wbStart +
  r'(?:в|у)\s+(?:плані\s+на\s+день|плані|задачах|завданнях|розкладі)' +
  FastUkrainianVoiceParser._wbEnd,
  caseSensitive: false,
  unicode: true
);
final _re255 = RegExp(
  FastUkrainianVoiceParser._wbStart +
  r'(?:мені\s+|я\s+)?(?:вже\s+)?(?:потрібно|треба|необхідно|хочу|маю)' +
  FastUkrainianVoiceParser._wbEnd,
  caseSensitive: false,
  unicode: true
);
final _re256 = RegExp(
  r'^до\s+магазину\s+(?:сходити|піти)$',
  caseSensitive: false
);
final _re257 = RegExp(
  r'^(?:урок|пара|заняття)\s+(?:з|зі|із)\s+.*$',
  unicode: true
);
final _re258 = RegExp(
  FastUkrainianVoiceParser._wbStart +
  r'(?:з|із|зі|від|from)\s*(\d{1,2})(?:[:.](\d{2}))?(?:\s*(ранку|дня|вечора|ночі|am|pm|a\.m\.|p\.m\.))?\s*(?:до|по|to|-|–|—)\s*(\d{1,2})(?:[:.](\d{2}))?(?:\s*(ранку|дня|вечора|ночі|am|pm|a\.m\.|p\.m\.))?' +
  // "з 10 по 20 сторінку", "з 2 по 5 тему" are not clock ranges.
  r'(?!\s*(?:сторін|тем|розділ|пункт|глав|задач|завдан|урок(?:и|ів|у)?\s*$|лекці[йїю]|пару|вправ|page|chapter))' +
  FastUkrainianVoiceParser._wbEnd,
  caseSensitive: false,
  unicode: true,
);
final _re259 = RegExp(
  r'\b(\d{1,2})[:.](\d{2})\s*(?:-|–|—|до|to)\s*(\d{1,2})[:.](\d{2})\b',
  caseSensitive: false,
  unicode: true,
);
final _re260 = RegExp(
  r'(?:' +
  FastUkrainianVoiceParser._wbStart +
  r'(?:о|об|в|у|на|до|біля|at|by)\s+)?\b(\d{1,2})([:.])(\d{2})\b(?:\s*(ранку|дня|вечора|ночі|am|pm|a\.m\.|p\.m\.))?',
  caseSensitive: false,
  unicode: true,
);
final _re261 = RegExp(
  r'(?:тем[аиу]|пункт|розд|вар|вправ|задач)\s*$',
  unicode: true
);
final _re262 = RegExp(
  r'(?:^|\s)(?:о|об|at)\s*$|годин|ранку|вечора|дня|ночі|am|pm',
  unicode: true
);
final _re263 = RegExp(
  r'(?:\bat\s+)?\b(\d{1,2})\s*(am|pm|a\.m\.|p\.m\.|o[\x27’ʼ]?clock)(?:\s+in\s+the\s+(morning|afternoon|evening))?\b',
  caseSensitive: false,
  unicode: true,
);
final _re264 = RegExp(
  r'(?:' +
  FastUkrainianVoiceParser._wbStart +
  r'(?:о|об|в|у|на|до)\s+)?\b(\d{1,2})(?:\s*-\s*(?:й|ій|ої|му|у|ї)|(?:й|ій|ої|му|у|ї))?\s*(?:(?:годин[аиіїуою]?|год|час(?:у)?)\s*(ранку|дня|вечора|ночі)?|(ранку|дня|вечора|ночі))' +
  FastUkrainianVoiceParser._wbEnd,
  caseSensitive: false,
  unicode: true,
);
final _re265 = RegExp(
  FastUkrainianVoiceParser._wbStart +
  r'(о|об|в|у|на|at)\s+(\d{1,2})(?:\s*-\s*(?:й|ій|ої|му|у|ї)|(?:й|ій|ої|му|у|ї))?' +
  FastUkrainianVoiceParser._wbEnd +
  // "о 2 пару" is class 2; "о 9 пара" is 09:00 (classes are 1-5).
  r'(?!(?<=(?<!\d)[1-5])\s*пар)' +
  r'(?!\s*(?:літр|л' +
  FastUkrainianVoiceParser._wbEnd +
  r'|раз|част|варіант|хв|дн|тижд|міс|рок|бал|вправ|задач|питань|лаб|робіт|робот(?!а(?![а-яіїєґ]))|min|days|weeks))',
  caseSensitive: false,
  unicode: true,
);
// No "пари" after a number: "купити 2 пари шкарпеток" is a count.
final _re266 = RegExp(
  r'(?:(?:' +
  FastUkrainianVoiceParser._wbStart +
  r'(?:на|в|у|о|об|on|at)\s+)?\b([1-5])(?:-?(?:ша|га|тя|та|а|шу|гу|тю|ту|у|й|ій|я|ю|е|є|st|nd|rd|th))?\s*(?:пар(?:а|у|і|ою|е)|pair)' +
  FastUkrainianVoiceParser._wbEnd +
  r'|' +
  FastUkrainianVoiceParser._wbStart +
  r'пар(?:а|у|і|и)\s*№?\s*([1-5])\b)',
  caseSensitive: false,
  unicode: true,
);
final _re267 = RegExp(
  FastUkrainianVoiceParser._wbStart +
  r'(?:перш(?:а|у|ій|ої|ою)|first)\s+(?:пар(?:а|у|і|и|ою|е)|pair)' +
  FastUkrainianVoiceParser._wbEnd,
  unicode: true,
);
final _re268 = RegExp(
  FastUkrainianVoiceParser._wbStart +
  r'(?:друг(?:а|у|ій|ої|ою)|second)\s+(?:пар(?:а|у|і|и|ою|е)|pair)' +
  FastUkrainianVoiceParser._wbEnd,
  unicode: true,
);
final _re269 = RegExp(
  FastUkrainianVoiceParser._wbStart +
  r'(?:трет(?:я|ю|ій|ьої|ьою)|third)\s+(?:пар(?:а|у|і|и|ою|е)|pair)' +
  FastUkrainianVoiceParser._wbEnd,
  unicode: true,
);
final _re270 = RegExp(
  FastUkrainianVoiceParser._wbStart +
  r'(?:четверт(?:а|у|ій|ої|ою)|fourth)\s+(?:пар(?:а|у|і|и|ою|е)|pair)' +
  FastUkrainianVoiceParser._wbEnd,
  unicode: true,
);
final _re271 = RegExp(
  FastUkrainianVoiceParser._wbStart +
  r'(?:п[\x27’ʼ]?ят(?:а|у|ій|ої|ою)|fifth)\s+(?:пар(?:а|у|і|и|ою|е)|pair)' +
  FastUkrainianVoiceParser._wbEnd,
  unicode: true,
);

// Built once: it was rebuilt on every call.
final _prefixMapToUk = <RegExp, String>{
          _re129: 'Зробити ',
          _re130: 'Купити ',
          _re131: 'Подзвонити ',
          _re132: 'Прочитати ',
          _re133: 'Написати ',
          _re134: 'Підготувати ',
          _re135: 'Завершити ',
          _re136: 'Здати ',
          _re137:
              'Зустрітися з ',
          _re138: 'Піти в ',
        };

// Built once: it was rebuilt on every call.
final _wordReplacementsToUk = <RegExp, String>{
          _re139: 'каву',
          _re140: 'молоко',
          _re141: 'хліб',
          _re142: 'воду',
          _re143: 'зал',
          _re144: 'тренування',
          _re145: 'ДЗ',
          _re146: 'другом',
        };

// Built once: it was rebuilt on every call.
final _prefixMapToEn = <RegExp, String>{
        _re149: 'Finish ',
        _re150:
            'Make ',
        _re151: 'Buy ',
        _re152: 'Go to ',
        _re153: 'Meet ',
        _re154: 'Call ',
        _re155: 'Read ',
        _re156: 'Write ',
        _re157: 'Prepare ',
        _re158:
            'Submit ',
        _re159:
            'Study ',
      };

// Built once: it was rebuilt on every call.
final _wordReplacementsToEn = <RegExp, String>{
        _re160: 'coffee',
        _re161: 'milk',
        _re162: 'bread',
        _re163: 'water',
        _re164: 'the gym',
        _re165: 'workout',
        _re166: 'a book',
        _re167: 'lab',
        _re168: 'with a friend',
        _re169: 'homework',
        _re170: 'in Chemistry',
        _re171: 'in Physics',
        _re172: 'in Math',
      };

// Built once: it was rebuilt on every call.
final _verbMap = <RegExp, String>{
      _re214:
          'Випивати',
      _re215:
          'Випивати',
      _re216: 'Пити',
      _re217: 'Пити',
      _re218: 'Ходити',
      _re219: 'Ходити',
      _re220: 'Бігати',
      _re221: 'Бігати',
      _re222: 'Робити',
      _re223: 'Робити',
      _re224: 'Читати',
      _re225: 'Читати',
      _re226:
          'Займатися',
      _re227:
          'Займатися',
      _re228:
          'Тренуватися',
      _re229:
          'Тренуватися',
      _re230:
          'Прокидатися',
      _re231:
          'Прокидатися',
      _re232: 'Лягати',
      _re233: 'Лягати',
      _re234:
          'Вставати',
      _re235:
          'Вставати',
    };

// Built once: it was rebuilt on every call.
final _wordPairMap = <RegExp, int>{
      _re267: 1,
      _re268: 2,
      _re269: 3,
      _re270: 4,
      _re271: 5,
    };
