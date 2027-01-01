import '../../core/utils/logical_date_helper.dart';
import 'fast_ukrainian_voice_parser.dart';
import 'parsed_voice_item.dart';
import 'settings_service.dart';
import 'teacher_when.dart';

class TeacherMessage {
  TeacherMessage._(this._now, this._group);

  static RegExp _r(String p, {bool lines = false}) =>
      RegExp(p, caseSensitive: false, unicode: true, multiLine: lines);

  static const _noun =
      r"(?:лр|дз|ргр|мкр|зкр|кр)[-_\s]?\d*(?![\p{L}])|(?:лаб[аиуі]?(?!\p{L})|лабораторн|протокол|домашн|завдан|задач|"
      r"тест(?!ув)|контрольн|екзам|іспит|залік|сесі[яюї]|захист(?!ит)|робот[аиіу]?(?!\p{L})|робіт|здач|звіт|лекці|конспект|реферат|"
      r"пр[еи]зентаці|відповід[іьей]|питан|прізвищ|умов|курсов|про[єе]кт|відпрацюв|олімпіад|атестаці|доповід|вправ|есе(?!\p{L})|колоквіум|домашк|заяв|параграф|розділ|етап|статт|відгук|бланк|самостійн[ау](?!\p{L})|заборгован|анкет|список|практичн|самостійн\p{L}*\s+робот|тестуванн|борг|скрін|варі?ан[тц]|варант|файл|тем(?:[аиу]|ах)(?!\p{L}))\p{L}*";
  static final _study = _r('(?<!\\p{L})(?:$_noun)');
  static final _exam = _r(r"(?<!\p{L})(?:(?:мкр|зкр|кр)[-_\s]?\d*(?!\p{L})|(?:контрольн|екзам|іспит|залік|олімпіад|колоквіум|тест(?!ув)|сесі[яюї]|консультац|опитуванн|перездач|відпрацюванн|перескладанн|семінар(?!с)|самостійн[ау](?!\p{L})|модульн\p{L}+\s+контрол|захист(?!ит))\p{L}*)");
  static final _pairWord = _r(r'(?<!\p{L})[1-5]\s+пар[аіу](?!\p{L})');
  static final _homework = _r(r'^#?(?:лр|дз|ргр|мкр|домашн\p{L}*|лабораторн\p{L}*|щодо\s+\p{L}+)(?!\p{L})');
  static final _strongWork = _r(r'(?<!\p{L})(?:лр|дз|ргр|мкр|зкр)(?!\p{L})');

  static const _ordinal = "(?:перше|друге|третє|четверте|п'яте|шосте|сьоме|восьме|дев'яте|десяте)";

  static const _deadlineWord = r'(?:де+д?лайн|дедла[йи]н|делайн|дедлан)\p{L}*';
  static final _deadline = _r('(?<!\\p{L})$_deadlineWord');
  static final _dueMark = _r('(?<!\\p{L})(?:$_deadlineWord|'
      r'(?:кінцевий\s+|останній\s+|крайній\s+)?термін\s+(?:здачі|виконання|подачі)|термін(?=\s*[-–—:]|\s+(?:до|дз|лр|ргр|мкр|звіт\p{L}*|захист\p{L}*)\s)|чекаю|доступн\p{L}*|(?:пройти|проходити)\s+до\s|останній\s+день\s+(?:здач|подач|подан|прийом)\p{L}*|приймаю(?:ться)?|приймається|відкрит\p{L}*|відкриватись|закри(?:ється|ються|вається|ваються|ваю|ття|ю)|до\s+кінця\s+пари|'
      r'здача|здавати|здати|доздати|не\s+пізніше|час\s+(?:для|на)\s+виконання)(?!\p{L})');

  static const _ask =
      r"(?:під)?готу(?:йте|єте)(?:ся|сь)?|викон(?:уйте|айте|уєте)|дооформ\p{L}+(?:те|ть)|продовжуйте|відправ(?:ляйте|те|ляєте|ляємо)|(?:при|під)ходьте|(?:під)?готуємо(?:ся|сь)?|скинути|розташ(?:овуйте|уйте)|(?:з|до|пере)?роб(?:іть|ите)|зда(?:вайте|йте|єте|сте)|(?:на)?пиш(?:іть|ете)|"
      r"надсила(?:йте|єте)|надішліть|присилайте|пришліть|прикріп(?:ляйте|іть)|(?:за|під)вантаж(?:уйте|те|іть)|загруз\p{L}*іть|"
      r"видал(?:іть|яйте)|опрацьовуйте|опрацюйте|прогля(?:ньте|дайте|нете)|перегля(?:ньте|дайте|нете)|подивіться|"
      r"(?:про)?чита(?:йте|єте)|вивч(?:іть|айте)|про(?:йд(?:іть|ете)|ходьте|ходимо)|візьміть|згадайте|здамо|отримаєте|підготовлять|перев\p{L}{1,5}те|розв'яж\p{L}+|(?:по)?розв'яз(?:ати|увати|уйте)|"
      r"оформ(?:іть|ляйте|люйте)|захищайте|захистіть|принес(?:іть|ете)|перенос(?:ьте|ите)|перенесіть|виправ(?:те|ляйте)|"
      r"зареєструйтес[яь]|обирайте|оберіть|повтор(?:іть|юйте)|скиньте|скидайте|подумайте|не\s+забу(?:вайте|дьте|ваємо)|(?:задача|завдання)\s+на\s+парі|"
      r"зверніть\s+увагу\s+на(?=\s+(?:задач|тем|лекці|питан))|(?:при|над)силаємо|здаємо|здають|заповнити|нехай\s+буде|чекаю(?=\s+(?:на\s+)?(?:ваш|скрін|протокол|робот|звіт|захист))|"
      "(?:треба|потрібно|необхідно)\\s+(?:[\\p{L}\\d.]+\\s+){0,4}(?:$_do)|"
      "(?:повинні|можете\\s+ще)\\s+(?:\\p{L}+\\s+){0,2}(?:$_do)";
  static const _do =
      'здати|обрати|вибрати|доздати|написати|виконати|зробити|підготувати|надіслати|завантажити|оформити|подивитися|розташувати|мати|пройти|завершити';
  static final _request = _r("(?<!\\p{L})(?<!не\\s+)(?:$_ask)(?!\\p{L})");
  static final _handIn = _r(r"(?<!\p{L})(?<!не\s+)(?:напишіть\s+(?:мені|сюди)|зда(?:вайте|йте|єте|мо)|надсила(?:йте|єте|ємо)|надішліть|скиньте|скидайте|відправ(?:ляйте|те)|розташ(?:овуйте|уйте)|прикріп(?:ляйте|іть)|(?:за|під)вантаж(?:уйте|те))(?!\p{L})");

  static const _sentWord =
      r'(?:(?:розісла|надісла|призначи|зада)(?:ла|в))';
  static const _hedge = r'(?:(?:я|ніби|наче(?:бто)?|всім|усім|вже|вам)\s+)*';
  static final _sent = _r('^$_hedge$_sentWord(?!\\p{L})|(?<!\\p{L})$_sentWord(?:\\s+(?:всім|усім|вам))?[\\s.!]*\$|(?<!\\p{L})призначаю(?!\\p{L})');
  static final _sentMid = _r('^(?:мкр|зкр|кр|захист|тест|дз)\\s*\\d*\\s+$_hedge$_sentWord(?!\\p{L})(?!.*(?<!\\p{L})на\\s+(?:завтра|${TeacherWhen.weekdays}))');
  static final _sentEnd = _r('[\\s,-]+(?<!\\p{L})$_hedge$_sentWord(?:\\s+(?:всім|усім|вам))?[\\s.!]*\$');
  static final _sentStart = _r('^$_hedge$_sentWord\\s+(?:вам\\s+)?(?=захист|мкр|зкр|тест|дз|лр|ргр)');

  static final _greeting = _r(
      r'^(?:(?:добр(?:ий|ого|ої)|добридень)(?:\s+(?:день|дня|вечір|вечора|ранок|ранку))?|'
      r'вітаю(?:\s+(?:груп|всіх|вас|хлопці|дівчата|студент)[^.!,]*)?|шановні(?:\s+\p{L}+)?|колеги|друзі|увага|(?:всім\s+)?привіт(?:\s+(?:всім|усім))?|(?:хай|hi|hello)\s+everyone|хлопці(?:\s+(?:та\s+)?дівчата)?)(?!\p{L})[\s,.!]*');
  static final _opener = _r(
      r'^(?:нагадую(?:,?\s+що(?!\p{L})|[:,])|будь\s+ласка,?|уточнення!+|також|тому|а|та|і|то|якщо(?=\s+до\s)|щодо|отже|так(?=\s+(?:треба|потрібно)))(?!\p{L})[\s,]*');
  static final _newTask = _r(r'^нов[еі]\s+завдан+\p{L}*[\s!.:]*$');
  static final _junkStart = _r(r'^[^\p{L}\p{N}#(«"]+');

  static final _emojiStart = _r(r'^(?:[\p{Extended_Pictographic}\uFE0F]\s*)+(?=\p{L})');
  static final _groupCode = _r(r'(?<![\p{L}\d])\p{L}{2}\s?-\s?\d{2}\p{L}?(?![\p{L}\d-])');
  static final _groupLine = _r(r'^\p{Lu}{2}\s?-\s?\d{2}\p{Ll}?(?:\s*(?:,|і|та)\s*(?:\p{Lu}{2}\s?-\s?)?\d{2})*:?$');
  static final _file = _r(r'^(?:файл:\s*)(\S.*)\.(?:docx?|pdf|pptx?|xlsx?|zip|rar|jpe?g|png|txt|ino|dwg|py|cpp|csv|od[tsp])$');
  static final _link = RegExp(r'https?://\S+');
  static final _url = RegExp(r'^https?://\S+$');
  static final _numbersOnly = _r(r'^(?:(?:задач[іаи]|№|n|вправ[иа])\s*)?\d+\.\d+(?:\(\d+\))?(?:\s*(?:,|та|і|й)\s*\d+\.\d+(?:\(\d+\))?)*\.?$');
  static final _roster = RegExp(r"^\p{Lu}[\p{Ll}'’ʼ]+(?:\s\p{Lu}[\p{L}.]*)*\s*[-–—]\s*\S{1,8}$", unicode: true);
  static final _mark = RegExp(r'^(?:(\d{1,2})[.)]\s*(?!\d)|[-–—•*▪·]\s+|[✅☑✔🔹🔸📌]\uFE0F?\s*)(?=\S)', unicode: true);
  static final _keycap = RegExp('^(\\d{1,2})\uFE0F?\u20E3\\s*');
  static final _bareMark = RegExp(r'^(\d{1,2})\s+(?=\p{L}{2})', unicode: true);
  static final _rule = _r(
      r"(?<!\p{L})(?:має|мають|забороняється|зобов'язан\p{L}*|обов'язков(?:ий|а|е|і)|повинн\p{L}*|може\s+бути|викону(?:ється|ються)|право)(?!\p{L})");
  static final _row = _r('^(?:${TeacherWhen.weekdays}|${TeacherWhen.shortDays})[,.]?\\s+'
      r'\d{1,2}(?:\.\d{2}(?:\.\d{4})?|\s+\p{L}+)[,:]?\s*(?:о\s+)?(?:\d{1,2}[:.]\d{2})?\s*[-–—:,]?\s*(?=\p{L})|'
      r'^\d{1,2}\.\d{2}(?:\.\d{4})?,?\s+(?:о\s+)?\d{1,2}[:.]\d{2}\s*[-–—:]\s*(?=\p{L})');
  static final _datedRow = _r(r'^(\S.{1,70}?)\s*[-–—:]\s*((?:до\s+)?\d{1,2}(?:\.\d{2}(?:\.\d{4})?|\s+\p{L}+))\.?$');
  static final _numberedWork = _r(r'^((?:завдання|лр|дз|лабораторна)\s*№?\s*\d+)\s*[:–—]\s*(\S.*)$');
  static final _spent = _r(r'на\s+(?:час\s+)?виконання\s*[-–—:]?\s*\d');

  static final _telegramHead = RegExp(r'^(.{1,60}), \[(\d{1,2})\.(\d{1,2})\.(\d{4}) (\d{1,2}):(\d{2})(?::\d{2})?\]:?\s*$');
  static final _inlineHead = RegExp(r'^\[(\d{1,2})\.(\d{1,2})\.(\d{4}) (\d{1,2}):(\d{2})\]\s*[^:\[\]]{1,60}:\s*(\S.*)$');
  static final _exportHead = RegExp(r'^#{2,4}\s+(\d{1,2})\.(\d{1,2})\.(\d{4}) (\d{1,2}):(\d{2}), .*$');
  static final _chatHead = RegExp(r'^#{1,2}\s+(\S.*)$');
  static final _chatInfo = _r(r'^чат:\s.*повідомлень:\s*\d+\.?$');
  static final _sentence = RegExp(r'(?<=[.!?…])\s+(?=[^\p{L}\d]*[\p{Lu}])', unicode: true);
  static final _parens = RegExp(r'\([^()]*\)');

  static List<GeminiParsedItem> dated(String text, String uiLang) => [
        if (_study.hasMatch(text) || _exam.hasMatch(text))
        for (final i in read(text, uiLang, always: true)!)
          if (i.deadline != null) i,
      ];

  static List<GeminiParsedItem>? read(String text, String uiLang, {bool always = false, bool isList = false}) {
    final own = SettingsService().cachedSettings.groupCode;
    final all = <_Found>[];
    var chat = '';
    var head = false;
    var now = LogicalDateHelper.clock();
    var lines = <String>[];
    TeacherMessage? part;
    void close() {
      if (lines.any((l) => l.isNotEmpty)) {
        final next = TeacherMessage._(now, own);
        if (part != null && part!._chat == chat) {
          next._found.addAll(part!._found);
          next._own = next._found.length;
          next._isNext = now.difference(part!._now).inHours.abs() < 24;
          if (next._isNext) next._heading = part!._heading;
        } else if (part != null) {
          all.addAll(part!._found);
        }
        next
          .._chat = chat
          .._read(lines);
        part = next;
      }
      lines = [];
    }

    for (final raw in _inlineLists(_withoutTypos(text)).split(RegExp(r'[\r\n]+'))) {
      final line = raw.trim();
      final inline = _inlineHead.firstMatch(line);
      final sent = inline ?? _exportHead.firstMatch(line) ?? _telegramHead.firstMatch(line);
      if (sent != null) {
        head ? close() : lines = [];
        head = true;
        final at = sent.pattern == _telegramHead ? 1 : 0;
        int n(int i) => int.parse(sent[i + at]!);
        now = DateTime(n(3), n(2), n(1), n(4), n(5));
        if (inline != null) lines.add(inline[6]!);
      } else if (_chatHead.firstMatch(line) case final m?) {
        if (head) close();
        chat = m[1]!;
      } else if (!_chatInfo.hasMatch(line)) {
        lines.add(line);
      }
    }
    if (!always && !head && !_isTeacher(_withoutTypos(text), isList)) return null;
    close();
    all.addAll(part?._found ?? const []);
    if (all.isEmpty && !always && _ownWish.hasMatch(text.trim())) return null;
    return [for (final f in all) f.item(uiLang)];
  }

  static final _word = RegExp(r"[\p{L}'’ʼ`]{5,}", unicode: true);
  static const _rightWords = [
    'дедлайн', 'дедлайну', 'дедлайни', 'понеділок', 'понеділка', 'вівторок', 'вівторка', 'середа', 'середи', 'середу',
    'четвер', 'четверга', "п'ятниця", "п'ятниці", "п'ятницю", 'субота', 'суботи', 'суботу', 'неділя', 'неділі', 'неділю',
  ];
  static final _hourAfter = RegExp(r'^\s*,?\s*(?:о\s+)?\d{1,2}[-:.]\d{2}');

  static String _withoutTypos(String text) => text.replaceAllMapped(_word, (m) {
        final said = TeacherWhen.plain(m[0]!).toLowerCase();
        if (_rightWords.contains(said)) return m[0]!;
        final isDay = _hourAfter.hasMatch(text.substring(m.end));
        for (final right in _rightWords) {
          if (!isDay && !right.startsWith('дедл')) continue;
          if (isDay && right.startsWith('дедл') && !said.startsWith('де')) continue;
          if (_oneEdit(said, right)) {
            return m[0]![0] == m[0]![0].toUpperCase() ? right[0].toUpperCase() + right.substring(1) : right;
          }
        }
        return m[0]!;
      });

  static bool _oneEdit(String a, String b) {
    if ((a.length - b.length).abs() > 1) return false;
    var i = 0;
    while (i < a.length && i < b.length && a[i] == b[i]) {
      i++;
    }
    if (a.length > b.length) return a.substring(i + 1) == b.substring(i);
    if (a.length < b.length) return a.substring(i) == b.substring(i + 1);
    return i < a.length && a.substring(i + 1) == b.substring(i + 1);
  }

  static final _workList = _r(r'^(.*(?<!\p{L})(?:дз|завдання)\s+на\s[^:]{0,40}:)\s*(1[.)]\s*\S.*)$', lines: true);

  static String _inlineLists(String text) => text.replaceAllMapped(_workList, (m) {
        var rest = m[2]!;
        for (var n = 2; n < 20; n++) {
          final next = RegExp('[\\s;；,]+(?=$n[.)]\\s*\\D)')
              .allMatches(rest)
              .where((m) => '('.allMatches(rest.substring(0, m.start)).length <= ')'.allMatches(rest.substring(0, m.start)).length)
              .firstOrNull;
          if (next == null) break;
          rest = rest.replaceRange(next.start, next.end, '\n');
        }
        return '${m[1]}\n$rest';
      });

  static final _workHeader = _r(r'^(?:домашнє(?:\s+завдання)?|дз|завдання(?:\s+на\s+тиждень)?):$|(?<!\p{L})(?:дз|домашнє|завдання)\s+на\s.*:$');

  static bool _isTeacher(String text, bool isList) {
    final t = TeacherWhen.plain(text);
    final lines = [for (final l in t.split('\n')) l.trim().replaceFirst(_emojiStart, '')];
    if (!isList && !_mine.hasMatch(t) && _saysTeacher(t.trim())) return true;
    if (_hadTo.hasMatch(t) && _study.hasMatch(t)) return true;
    final points = [for (final l in lines) if (_mark.firstMatch(l) case final m?) l.substring(m.end)];
    if (isList && points.where(_loose.hasMatch).length * 2 > points.length) return true;
    if (isList && lines.every((l) => l.isEmpty || _mark.hasMatch(l) && _rule.hasMatch(l))) return true;
    if (_study.hasMatch(t) && !_mine.hasMatch(t) && !t.trim().contains('\n') && _doAndSend.hasMatch(t.trim())) return true;
    if (!text.trim().contains('\n') && _infinitiveStart.hasMatch(t.trim()) && t.trim().split(_sentence).length < 2) return false;
    if (lines.any((l) =>
        _file.hasMatch(l) ||
        _newTask.hasMatch(l) ||
        l.toLowerCase().startsWith('#дз') ||
        _numberedWork.hasMatch(l) ||
        _workHeader.hasMatch(l) ||
        _workList.hasMatch(l) ||
        _bareWork.hasMatch(l) ||
        _dayAndHour.hasMatch(l) ||
        _tasksFor.hasMatch(l) ||
        _inlineHead.hasMatch(l) ||
        _label.hasMatch(l) && lines.length > 1 && _exam.hasMatch(t) ||
        _talk.hasMatch(l))) {
      return true;
    }
    if (lines.where(_roster.hasMatch).length > 2 && _groupCode.hasMatch(t)) return true;
    if (!isList && _study.hasMatch(t) && _notNeeded.hasMatch(t)) return true;
    if (!isList && _study.hasMatch(t) && _severalDue.hasMatch(t)) return true;
    if ((_exam.hasMatch(t) || _lesson.hasMatch(t)) && _movedExam.hasMatch(t)) return true;
    if (lines.where(_datedRow.hasMatch).length > 1) return true;
    final sentences = [for (final l in lines) ...l.split(_sentence).where((s) => s.trim().isNotEmpty)];
    if (isList && _lastDue.hasMatch(lines.last) && TeacherWhen.find(lines.last, LogicalDateHelper.clock()) != null) {
      return true;
    }
    if (!isList && sentences.length > 1 && (_study.hasMatch(t) || _exam.hasMatch(t)) && !_mine.hasMatch(t)) return true;
    if (!isList && sentences.length > 1 && sentences.skip(1).any(_weHand.hasMatch) && !_mine.hasMatch(t)) return true;
    if (sentences.length > 1 && _toStudents.hasMatch(t) && _graded.hasMatch(t)) return true;
    if (sentences.length > 1 && _greetingLine.hasMatch(t)) return true;
    if (sentences.length > 2 && (_toStudents.hasMatch(t) || _greetingLine.hasMatch(t))) return true;
    final several = sentences.length > 1;
    for (final line in [...lines, if (several) lines.join(' ')]) {
      if (_toGroup.hasMatch(line)) return true;
      for (final s in line.split(_sentence)) {
        final study = _study.hasMatch(s);
        if (_request.hasMatch(s) && (_handIn.hasMatch(s) || study) && _plural.hasMatch(s)) return true;
        if (_sent.hasMatch(s) && study && s.split(' ').length < 10) return true;
        if (study && _spent.hasMatch(s)) return true;
        if (!_deadline.hasMatch(s) && !_teacherDue.hasMatch(s)) continue;
        final found = TeacherWhen.find(s, LogicalDateHelper.clock(), deadline: true);
        if (found != null && (several || found.minutes != null || _deadlineColon.hasMatch(s) || _teacherDue.hasMatch(s))) return true;
      }
    }
    return false;
  }

  static final _workFirst = _r(r'^(?:дз|лр|ргр|мкр|зкр)[-_\s№]*\d');
  static final _untilHour = _r('(?<![\\p{L}\\d]|\\d\\s)до\\s+(?:${TeacherWhen.weekdays}[,\\s]+)?\\d{1,2}[-:.]\\d{2}(?!\\d)|(?<!\\p{L})${TeacherWhen.weekdays}\\s+\\d{1,2}-(?:00|15|30|45)(?!\\d)');
  static final _weekNeeds = _r(r'^до\s+кінця\s+(?:дня|тижня|місяця)\s+(?:всім\s+)?(?:треба|потрібно|необхідно)(?!\p{L})');
  static final _teacherDoes = _r(
      r'(?<!\p{L})(?:(?:розішлю|розсилаю|роздам|викладу|виставлю|оголошу|повідомлю|уточню)(?!\p{L})|(?:робот|звіт|протокол|практичн)\p{L}*\s+(?:\p{L}+\s+)?приймаю|(?:посиланн\p{L}|варіант\p{L}*|білет\p{L}*|оцінк\p{L}|бал\p{L}|завданн\p{L})\s+(?:\p{L}+\s+)?(?:скину|надішлю|дам|напишу))(?!\p{L})');
  static final _takesPlace = _r(r'(?<!\p{L})відбу(?:деться|дуться|вається|ватиметься)(?!\p{L})');
  static final _toMany = _r(r'(?<!\p{L})\p{L}+(?:йте|іть|ьте|[жчшщ]те|[вр]те)(?:с[ья])?(?!\p{L})');
  static final _points1 = _r(r'(?<!\p{L})(?:мінус|штраф|знімаю|максимум)\s+\d+\s+бал');
  static final _dates = _r(r'^((?:розклад|графік|дати|терміни|здача|захист)\s+[^:\d]*):\s+(\S.*)$');
  static final _teacherDid = _r(r'(?<!\p{L})(?:перевір|вистав|онов|переглян|отрима)(?:ила?|ив|ула|ув|ала|ав)(?!\p{L})');
  static final _toYou = _r(r'(?<!\p{L})\p{L}{3,}(?:єте|ете|ите|їте)(?:с[ья])?(?!\p{L})');
  static final _mustHave = _r(r'(?<!\p{L})ма(?:є|ють)\s+бути\s+(?!здан|захищ|готов|викон|оформ|наді|заверш)');
  static final _homeworks = _r("^(?:$_ordinal\\s+домашн|домашні\\s.*(?:здати|здавати)\\s+до\\s)");
  static final _drawing = _r(r'(?<!\p{L})кресленн\p{L}*');
  static final _finite = _r(
      r'(?<!\p{L})(?:\p{L}{2,}(?:ється|иться|ються|яться|ують|ають|иметься|имуться)|буде|будуть|є|має|мають|стоїть|немає|можна)(?!\p{L})');
  static final _handUntil = _r(r'^здати\s+до\s+\d{1,2}[:.]\d{2}(?!\d)');
  static final _refuses = _r(r'(?<!\p{L})не\s+(?:можу|буду|зараховую|приймаю|приймаються|приймається|оцінюю|розглядаю|перевіряю)(?!\p{L})');
  static final _openHours = _r(r'(?<!\p{L})о\s+\d{1,2}[:.]\d{2}\s+до\s+\d');
  static final _named = _r(r'^\p{L}[^:\d]*:\s+\p{L}');
  static final _toGet = _r(r'^(?:для\s+(?:одержання|отримання|допуску)|чекаю)\s');
  static final _aboutThis = _r(r'^(?:це|ці)\s');
  static final _yours = _r(r'(?<!\p{L})(?:ви|вас|вам|ваш\p{L}*)(?!\p{L})');
  static final _marks = _r(r'(?<!\p{L})(?:оцінюю|зараховую|ставлю|повертаю|перевіряю|приймаю)(?!\p{L})');
  static final _beforeClass = _r(r'(?<!\p{L})до\s+(?:початку|кінця)\s+(?:пари|заняття)(?!\p{L})');
  static final _solo = _r(r'^(?:самостійно\s+)?(?:викон(?:уєте|уйте|айте)|робите|робіть|зробіть|опрацюйте|опрацьовуєте)(?!\p{L})');
  static final _testHours = _r(r'^(?:тест|мкр)[\s№_]*\d+\s+(?:\p{L}+\s+)?з\s+\d{1,2}[:.]\d{2}\s+до\s+\d{1,2}[:.]\d{2}');
  static final _hello = _r(r'^(?:добр(?:ий|ого)\s+(?:день|дня|вечір|вечора|ранок|ранку)|добридень|вітаю)(?!\p{L})');
  static final _cause = _r(r'^.*,\s+тому\s+');
  static final _questions = _r(r'питан\p{L}*');
  static final _hadTo = _r(r'(?<!\p{L})(?:треба|потрібно)\s+було(?!\p{L})');
  static final _reminds = _r(r'^(?:отже|тому|нагадую|уточнення)(?!\p{L})');
  static final _lessonOff = _r(r'(?<!\p{L})(?:пар[аиу]?|лекці\p{L}|занятт\p{L}|практик\p{L}|консультаці\p{L}|семінар\p{L}*)\s+(?:[\p{L}\d.]+\s+){0,3}(?:не\s+(?:буде|відбудеться)|скасован\p{L}*|пропускаємо)(?!\p{L})');
  static final _whoever = _r(r'^(?:хто|ті,?\s+(?:хто|кому|в\s+кого)|студенти,?\s+(?:які|що))(?!\p{L})');
  static final _allDiffer = _r(r'(?<!\p{L})(?:у|в)\s+(?:всіх|усіх|кожного)\s+(?:\p{L}+\s+)?(?:різн|свій|своя|свої|інш)\p{L}*');

  static bool _saysTeacher(String t) {
    final study = _study.hasMatch(t) || _exam.hasMatch(t) || _drawing.hasMatch(t);
    if (_lessonOff.hasMatch(t) || study && (_teacherDid.hasMatch(t) || _toYou.hasMatch(t) || _mustHave.hasMatch(t)) || study && (_forbids.hasMatch(t) || _aboutTask.hasMatch(t) || _whoever.hasMatch(t))) return true;
    if (_request.hasMatch(t) && _toMany.hasMatch(t) && (TeacherWhen.find(t, LogicalDateHelper.clock())?.isDue ?? false)) return true;
    if (_teacherDoes.hasMatch(t) || _exam.hasMatch(t) && _takesPlace.hasMatch(t) || study && (_allDiffer.hasMatch(t) || _weekNeeds.hasMatch(t))) return true;
    if (_handUntil.hasMatch(t) || _testHours.hasMatch(t)) return true;
    if (_infinitiveStart.hasMatch(t)) return false;
    if (study && (_sentMid.hasMatch(t) || _hello.hasMatch(t) || _reminds.hasMatch(t) || _yours.hasMatch(t) || _lasts.hasMatch(t) || _marks.hasMatch(t) || _beforeClass.hasMatch(t) || _aboutThis.hasMatch(t) || _toGet.hasMatch(t) || _refuses.hasMatch(t) || _openHours.hasMatch(t) || _named.hasMatch(t) && (TeacherWhen.find(t, LogicalDateHelper.clock())?.isDue ?? false))) return true;
    return _workFirst.hasMatch(t) || study && _finite.hasMatch(t) && t.split(' ').length > 2 || _homeworks.hasMatch(t) || _points1.hasMatch(t) || _dates.hasMatch(t) || _untilHour.hasMatch(t) && (study || _untilHour.matchAsPrefix(t) != null);
  }

  static final _graded = _r(r"(?<!\p{L})(?:$_noun|розв'яз\p{L}*|бал(?:и|ів|а)?(?!\p{L}))".replaceFirst(r'$_noun', _noun));
  static final _movedExam = _r(r'(?<!\p{L})(?:перенос(?:имо|ить(?:ся)?)|переношу|переносяться|перенесл[аи]|перен[іе]с|перенесен[оаи]й?)(?!\p{L}).*(?<!\p{L})на\s');
  static final _ownWish = _r(r'^(?:потрібно|прохання)\s[^.!?\n]*[.!]?$');
  static final _severalDue = _r(r'(?<!\p{L})напередодні(?!\p{L})|^потрібно\s+до\s|до\s+\d.*,\s.*\sдо\s+\d|\d\.\d{2},\s\D.*\d\.\d{2}\.?$');
  static final _doAndSend = _r(r'^\p{L}+ти\s.*(?<!\p{L})(?:і|та|й)\s+(?:надіслати|здати|завантажити|відправити)\s.*(?<!\p{L})до\s');
  static final _lesson = _r(r'(?<!\p{L})(?:пар[аиу](?!\p{L})|занятт|лекці|практик)\p{L}*');
  static final _tasksFor = _r('^(?:задачі|вправи|№)\\s.*\\sна\\s+${TeacherWhen.weekdays}');
  static final _lastDue = _r(r'^(?:здати|здаємо|здача|термін)(?!\p{L})');
  static final _notNeeded = _r(r'(?<!\p{L})(?:не\s+(?:треба|потрібно)|можна\s+не)(?!\p{L})');
  static final _mine = _r(r'(?<!\p{L})(?:мені|мене|мій|моя|моє|нагадай|додай|запиши|постав|треба\s+мені)(?!\p{L})');
  static final _bareWork = _r(r'^(?:практична|самостійна\s+робота)(?:\s*№?\s*\d+)?$');
  static final _onlyWork = _r(
      r'^(?:(?:практична|лабораторна|самостійна|ргр|дз|лр|мкр|завдання)(?:\s+робота)?(?:[\s_]*№?\s*\d+)?(?:\s+частина)?|.*[-–—]\s*самостій\p{L}*\s+робота)$');
  static final _dayAndHour = _r('^(?:${TeacherWhen.weekdays}\\s+\\d{1,2}-\\d{2}\$|для\\s+${TeacherWhen.weekdays}(?!\\p{L}))');
  static final _deadlineColon = _r('$_deadlineWord\\s*:|$_deadlineWord.*(?<!\\p{L})(?:перен[ео]с|продовж)|$_deadlineWord\\s+\\d');
  static final _infinitiveStart = _r(r"^(?!(?:студен|робо|тес|результа|варіан|про[єе]к|звіт|конспек|рефера|біле|пунк|аспіран)ти(?!\p{L}))[\p{L}']+(?:ти|тися|тись)(?!\p{L})");
  static final _talk = _r(r'(?<!\p{L})(?:атестаці\p{L}*|перевірятиму|перевіряти\s+буду|буду\s+перевіряти|зараховую|зарахуванн\p{L}*|'
      r'проставлятиму|розпорядженн\p{L}*|допуск\p{L}*|мої\s+бригад\p{L}|ма(?:є|ють)\s+містити|методичк\p{L}*|силабус\p{L}*|на\s+наступний\s+раз|у\s+вас\s+буде|перевірю|пар[аи]\s+(?:\p{L}+\s+)?не\s+буде|'
      r'в\s+списку|заплановані\s+тести|задача\s+на\s+парі|прописуємо|переписувати|віртуальні\s+лабораторні|'
      r'від\s+руки|вартує|ще\s+доздати|будемо\s+захищати|домашні\p{L}?\s+(?:завдання\s+)?(?:відновимо|в\s+онлайн)|потрібно\s+розв.язувати)(?!\p{L})|'
      r'^сем\.?\s*\d|^так\s+само\s+\d|^з\s+\d{1,2}[:.]\d{2}\s*-\s*\d{1,2}[:.]\d{2}$|виконувати\s+домашні|^на\s+наступн\p{L}+\s+(?:раз|заняття)\s*[-–—:]|^(?:домашка|домашнє(?:\s+завдання)?|дз|завдання\s+до)(?:\s[^:]{0,30})?:|^студенти[,\s]|^прохання\s|не\s+зможу\s+бути|(?:лр|лаб\p{L}*|дз)\s*\d+\s+до\s.*,\s.*\sдо|має\s+бути\s+готов\p{L}+\s+до|^посилання\s+на\s|^(?:колеги|староста),|ауд\.\s*\d');
  static final _toStudents = _r(r'(?<!\p{L})(?:ви|вас|вам|ваш\p{L}*|студент\p{L}*)(?!\p{L})');
  static final _greetingLine = _r(r'^(?:добр\p{L}+(?:\s+(?:день|дня|вечір|вечора|ранку))?|вітаю|(?:всім\s+)?привіт(?:\s+(?:всім|усім))?)(?:,?\s+(?:колеги|усім|всім))?\s*(?:[.!]|$)', lines: true);
  static final _toGroup = _r(r'^(?:колеги|друзі)[!,]|(?<!\p{L})(?:шановні|вітаю\s+груп\p{L}*|(?:вітаю|добр\p{L}+\s+\p{L}+)[,\s]+(?:\p{L}+\s+)?студент\p{L}*)(?!\p{L})');
  static final _plural = _r(r"(?<!\p{L})\p{L}+(?:те|теся|тесь|іть|ємо)(?!\p{L})|(?:треба|потрібно)\s.*\sвам");
  static final _teacherDue = _r(
      r'(?<!\p{L})(?:кінцевий\s+термін|термін\s+(?:здачі|виконання)|закрию|закриваю|чекаю\s+до|приймаю(?:ться)?|(?:буд\p{L}+|тест\p{L}*.*)\s+відкрит\p{L}*|закри(?:ється|вається|ваються)|доступн\p{L}*\s+(?:до|з)|чекаю\s+(?:на\s+)?(?:ваш\p{L}*|протокол\p{L}*|звіт\p{L}*|робот\p{L}*|скрін\p{L}*)|moodle|classroom|класрум\p{L}*|гугл\s+клас\p{L}*)(?!\p{L})');

  final DateTime _now;
  final String _group;
  final _found = <_Found>[];
  int _own = 0;
  bool _isNext = false;
  String _chat = '';
  String? _heading;
  bool _headingIsLast = false;
  DateTime? _lastDay;

  bool get _hasOwn => _found.length > _own;

  DateTime get _today => LogicalDateHelper.getLogicalDate(_now);

  void _read(List<String> source) {
    final before = _found.length;
    var lines = [for (final l in source) if (l.isNotEmpty && !_newTask.hasMatch(TeacherWhen.plain(l))) l];
    if (lines.where(_roster.hasMatch).length > 2) {
      lines = [for (final l in lines) if (!_roster.hasMatch(l) && !_groupLine.hasMatch(l)) l];
    }
    final whole = lines.join('\n');
    var subject = _subjectOf(_chat) ?? _subjectOf(whole);
    if (subject == null && _chat.isNotEmpty) subject = _chat.split(':').first.trim();

    if (!_schedule(lines)) _readLines(_datedRows(_labelled(lines)));
    final text = [for (final l in lines) if (!_file.hasMatch(l)) l];
    if (_found.length == before && text.length == 1 && _onlyWork.hasMatch(text.single)) {
      _found.add(_Found(text.single, _today));
      lines.where(_file.hasMatch).forEach(_found.last.add);
    }
    final named = [for (final l in text) ...l.split(_sentence)].where((l) => !_greetingLine.hasMatch(l));
    final work = named.isEmpty ? '' : named.first.replaceFirst(RegExp(r'[.!]+$'), '');
    if (_found.length == before && text.length != lines.length && _onlyWork.hasMatch(work)) {
      _found.add(_Found(work, _today));
      named.skip(1).forEach(_found.last.add);
      lines.where(_file.hasMatch).forEach(_found.last.add);
    }
    if (_tierDue != null) {
      if (_found.length == before && _heading != null) _found.add(_Found(_heading!, _today));
      for (final f in _found.skip(before)) {
        if (f.fromList || _found.length == before + 1) f.due ??= _tierDue;
      }
    }
    for (final f in _found.skip(before)) {
      f.subject ??= subject;
    }
  }

  static final _topics = [
    (_r(r'гальван|електроліз|гідроліз|корозі[яїю]|неорганічн|будов\p{L}+\s+атома|окисно-відновн|оксид|каталіз|адсорбці|буферн\p{L}+\s+розчин|термохімі|ентальпі|нейтралізаці|дисперсн\p{L}+\s+систем|комплексн\p{L}+\s+сполук|хімічн\p{L}+\s+(?:термодинамік|рівноваг|кінетик)'), 'Хімія'),
    (_r(r'електростат|магнетизм|молекулярн\p{L}+\s+фізи|молекулярці|кінематик|(?<!термо)динамік'), 'Загальна фізика'),
    (_r(r'функці\p{L}+\s+(?:однієї|багатьох|двох)\s+змінн'), 'Вища математика. Частина 1'),
  ];

  static String? _subjectOf(String text) =>
      FastUkrainianVoiceParser.extractKpiSubject(text) ??
      topicOf(text);

  static String? topicOf(String text) =>
      _topics.where((t) => t.$1.hasMatch(text)).firstOrNull?.$2;

  static String _groupKey(String s) => s.toLowerCase().replaceAll(RegExp(r'[\s-]'), '');

  bool _schedule(List<String> lines) {
    final rows = <({String group, String text})>[];
    var group = '';
    String? title;
    for (final raw in lines) {
      if (_groupLine.hasMatch(raw)) {
        group = raw.replaceAll(RegExp(r':$'), '');
        continue;
      }
      final line = raw.replaceFirst(_mark, '');
      if (_row.hasMatch(line)) {
        rows.add((group: group, text: line));
      } else {
        title ??= _exam.stringMatch(line);
      }
    }
    if (rows.length < 2) return false;
    final mine = _groupKey(_group);
    final hasMine = mine.isNotEmpty && rows.any((r) => _groupKey(r.group) == mine);
    for (final r in rows) {
      if (hasMine && _groupKey(r.group) != mine) continue;
      final lead = _row.firstMatch(r.text)!;
      final rest = r.text.substring(lead.end);
      final first = rest.split(RegExp(r'[;,]')).first.trim();
      final day = TeacherWhen.find(lead[0]!, _now);
      if (day == null) continue;
      final time = day.minutes != null ? day : TeacherWhen.find(first, _now.copyWith(hour: 0, minute: 0));
      var name = title == null || _exam.hasMatch(first) ? first : '$title: $first';
      if (!hasMine && r.group.isNotEmpty) name = '$name (${r.group})';
      _found.add(_Found(name, _today)
        ..note = rest == first ? null : rest
        ..due = time == null ? day.at(_today) : time.onDay(day.day!).at(_today)
        ..isEvent = time != null && !time.isDue);
    }
    return true;
  }

  static final _points = _r(r'^\d+\s+бал');
  static final _kinds = [
    (_r(r'практичн'), 'Практична'),
    (_r(r'лабораторн'), 'Лабораторна'),
    (_r(r'домашн'), 'Домашнє завдання'),
    (_r(r'завдан'), 'Завдання'),
  ];
  static final _datesHead = _r(r'^(?:розклад|графік|дати|терміни)(?!\p{L})');
  DateTime? _tierDue;

  List<String> _datedRows(List<String> lines) {
    final rows = {
      for (final l in lines)
        if (_datedRow.firstMatch(l) case final m?)
          if (TeacherWhen.find(m[2]!, _now) case final found? when found.day != null) l: (m[1]!, found),
    };
    if (rows.length < 2) return lines;
    final around = [for (final l in lines) if (!rows.containsKey(l)) l].join(' ');
    final tiers = [for (final (title, found) in rows.values) if (_points.hasMatch(title)) found.at(_today)]..sort();
    if (tiers.length == rows.length) {
      _tierDue = tiers.first;
      return [for (final l in lines) if (!rows.containsKey(l) && !_points.hasMatch(l)) l];
    }
    final kind = _kinds.where((k) => k.$1.hasMatch(around)).firstOrNull?.$2;
    final dateKind = _datesHead.hasMatch(around) ? _dateKind(around) : null;
    for (final (said, found) in rows.values) {
      final title = kind != null && int.tryParse(said) != null ? '$kind $said' : dateKind != null && !_study.hasMatch(said) ? '$dateKind: $said' : said.replaceFirst(_deadlineEnd, '');
      _found.add(_Found(title.replaceFirst(_mark, ''), _today)..due = found.at(_today));
    }
    return [for (final l in lines) if (!rows.containsKey(l)) l];
  }

  void _readLines(List<String> lines) {
    final prose = <String>[];
    void flush() {
      _prose(prose);
      prose.clear();
    }

    var i = 0;
    while (i < lines.length) {
      if (_hashWork.hasMatch(lines[i])) {
        flush();
        _hashed(lines.sublist(i));
        return;
      }
      final (list, end) = _listFrom(lines, i);
      final header = prose.isEmpty ? '' : prose.last;
      final isWork = _workHeader.hasMatch(header);
      if (list.length > 1 || isWork && list.isNotEmpty) {
        final when = isWork ? TeacherWhen.find(header, _now) : null;
        if (isWork) prose.removeLast();
        flush();
        _list(list, header, when, isWork);
        i = end;
        continue;
      }
      prose.add(lines[i++]);
    }
    flush();
  }

  static (List<String>, int) _listFrom(List<String> lines, int start) {
    final list = <String>[];
    var last = 0;
    var end = start;
    Match? markOf(String line) {
      final m = _mark.firstMatch(line);
      if (m != null || list.isEmpty) return m;
      final bare = _bareMark.firstMatch(line);
      return bare != null && int.parse(bare[1]!) == last + 1 ? bare : null;
    }

    for (var j = start; j < lines.length; j++) {
      final line = lines[j].replaceFirstMapped(_keycap, (m) => '${m[1]}. ');
      final m = markOf(line);
      if (m == null) {
        if (list.isEmpty || last == 0 || _deadline.hasMatch(line)) break;
        final goesOn = lines.skip(j + 1).take(3).any((l) => int.tryParse(_mark.firstMatch(l)?[1] ?? '') == last + 1);
        if (!goesOn) break;
        list.last = '${list.last} $line';
        continue;
      }
      last = int.tryParse(m[1] ?? '') ?? last;
      list.add(line.substring(m.end).trim());
      end = j + 1;
    }
    return (list, end);
  }

  static final _hashWork = _r(r'^#\s*дз(?!\p{L})');

  void _hashed(List<String> lines) {
    final first = lines.first.replaceFirst(RegExp(r'^#\s*'), '');
    final named = first.length > 3 || lines.length < 2 || _numbersOnly.hasMatch(lines[1]);
    final rest = lines.skip(named ? 1 : 2).toList();
    TeacherWhen? dueOf(String l) => _dueMark.hasMatch(l) ? TeacherWhen.find(l, _now, deadline: true) : null;
    final due = rest.map(dueOf).where((w) => w?.day != null).firstOrNull;
    final note = rest.where((l) => dueOf(l)?.day == null).join('\n');
    _found.add(_Found(named ? first : lines[1], _today)
      ..due = due?.at(_today)
      ..note = note.isEmpty ? null : note
      ..hasFile = true);
  }

  static final _aboutList = _r(
      r'(?<!\p{L})(?:пропозиці\p{L}*|наприклад|підказ\p{L}*|звіт\p{L}*|містить|питан\p{L}*|способ\p{L}*|faq|помил\p{L}*|вимог\p{L}*|теми)(?!\p{L})');
  static final _partsOfWork = _r(r'(?<!\p{L})(?:звіт\p{L}*|містить|питан\p{L}*)(?!\p{L})');
  static final _loose = _r(r'^(?:якщо|можна|бажано|краще|вказуйте)(?!\p{L})');
  static final _doing = _r(r"^(?!(?:студен|робо|тес|результа|варіан|про[єе]к|конспек|рефера|біле|пунк)ти(?!\p{L}))(?:не\s+забуваємо|[\p{L}'’ʼ]+(?:ти|тися|тись|йте|іть)(?!\p{L}))");

  void _list(List<String> list, String header, TeacherWhen? headerWhen, bool isHomework) {
    bool isWork(String s) {
      final t = TeacherWhen.plain(s);
      if (_loose.hasMatch(t) || _rule.hasMatch(t)) return false;
      return _doing.hasMatch(t) || _strongWork.hasMatch(t) || s.split(' ').length < 8 && _study.hasMatch(t);
    }

    if (!isHomework &&
        (_aboutList.hasMatch(header) || list.where(isWork).length * 2 <= list.length)) {
      if (_partsOfWork.hasMatch(header) && _hasOwn) {
        list.forEach(_found.last.add);
      }
      return;
    }
    for (final s in list) {
      final own = TeacherWhen.find(s, _now);
      final when = own != null && (own.isDue || own.day != null) ? own : null;
      _found.add(_Found(when?.without(s) ?? s, _today)
        ..due = (when ?? headerWhen)?.at(_today)
        ..list = list);
    }
    _headingIsLast = false;
  }

  void _prose(List<String> lines) {
    final links = <String>[];
    final text = <String>[];
    for (final line in lines) {
      final file = _file.firstMatch(line);
      if (file != null || _url.hasMatch(line) || _numbersOnly.hasMatch(line)) {
        final isVariants = text.isNotEmpty && _variants.hasMatch(text.last);
        _sentences(text);
        text.clear();
        if (file != null) {
          if (!isVariants) _addFile(line, file[1]!);
        } else if (_numbersOnly.hasMatch(line) && _hasOwn) {
          _found.last.add(line);
        } else if (_url.hasMatch(line) && _hasOwn && links.isEmpty && _found.last.takesLinks) {
          _found.last.add(line);
        } else {
          links.add(line);
        }
        continue;
      }
      if (links.isNotEmpty) {
        final before = _found.length;
        _sentences([line]);
        if (_found.length == before && _study.hasMatch(line)) {
          _found.add(_Found(line, _today));
        }
        if (_found.length > before) {
          links.forEach(_found.last.add);
          links.clear();
        }
        continue;
      }
      if (_subjectLine(line)) continue;
      text.add(line);
    }
    _sentences(text);
  }

  bool _subjectLine(String line) {
    final subject = line.split(' ').length > 3 || _study.hasMatch(line) ? null : _subjectOf(line);
    if (subject == null || _request.hasMatch(line) || _deadline.hasMatch(line)) return false;
    for (final f in _found) {
      f.subject ??= subject;
    }
    return true;
  }

  void _addFile(String line, String name) {
    final title = name.replaceAll(RegExp(r'[_\s]+'), ' ').trim();
    if (_hasOwn && !_found.last.hasFile && !_exam.hasMatch(title)) {
      _found.last
        ..hasFile = true
        ..add(line);
    } else if (_exam.hasMatch(title) && !_plans.hasMatch(title) || _taskFile.hasMatch(title) && !_hasOwn) {
      final named = _headingIsLast && _homework.hasMatch(_heading!) && !_exam.hasMatch(title);
      _found.add(_Found(named ? _heading! : title, _today)
        ..note = named ? line : null
        ..hasFile = true);
    }
  }

  static final _variants = _r(r'^(?:\p{L}+\s+)?вар[іи]?[ва]?н?н?т\p{L}*(?!\p{L})');
  static final _plans = _r(r'^(?:плани?|програма|семінари?)(?!\p{L})');
  static final _taskFile = _r(r'^(?:завдання|дз|ргр)\s*№?\s*\d+$');
  static final _digits = RegExp(r'\d');
  static final _nextSeminar = _r(r'[,;]\s+(?=сем\.?\s*\d+\s+\d{1,2}\.\d{2})');
  static final _nextPair = _r(r',\s+(?=(?:а\s+)?(?:на\s+)?[1-5]\s+пар[аіу](?!\p{L}))');
  static final _dateLine = _r(r'^(?:до\s+)?\d{1,2}(?:\.\d{2}(?:\.\d{4})?|\s+\p{L}{5,})\.?$');

  void _sentences(List<String> lines) {
    final joined = <String>[];
    for (final line in lines) {
      if (joined.isNotEmpty &&
          (_dateLine.hasMatch(line) ||
              RegExp(r'^\p{Ll}', unicode: true).hasMatch(line) &&
                  !RegExp(r'[.!?:…]$').hasMatch(joined.last) &&
                  !_deadline.hasMatch(line))) {
        joined.last = '${joined.last} $line';
      } else {
        joined.add(line);
      }
    }
    for (final line in joined) {
      final parts = line.split(_sentence).expand((p) => p.split(_nextSeminar)).expand((p) => _pairWord.hasMatch(p.split(_nextPair).first) ? p.split(_nextPair) : [p]).toList();
      if (_numberedWork.firstMatch(parts.first) case final m?) {
        _found.add(_Found(m[1]!, _today)..note = m[2]);
        parts.removeAt(0);
      }
      _before = null;
      parts.forEach(_one);
    }
  }

  void _one(String source) {
    var s = source.trim();
    for (var i = 0; i < 6; i++) {
      final next = s
          .replaceFirst(_junkStart, '')
          .replaceFirst(_greeting, '')
          .replaceFirst(_opener, '');
      if (next == s) break;
      s = next;
    }
    final wasHeading = _headingIsLast;
    _headingIsLast = false;
    if (s.isEmpty || _newTask.hasMatch(s)) return;
    if (_nextTime.firstMatch(s) case final m?) {
      _found.add(_Found(m[1]!, _today));
      return;
    }
    s = s.replaceFirst(_teacherPart, '').replaceFirst(_insteadOf, '');
    final afterCause = s.replaceFirst(_cause, '');
    final cause = s.substring(0, s.length - afterCause.length);
    if (!_study.hasMatch(cause.replaceAll(_questions, '')) && _request.hasMatch(TeacherWhen.plain(afterCause)) && TeacherWhen.find(s, _now) == null) s = afterCause;
    final t = TeacherWhen.plain(s);
    if (_cancelled.hasMatch(t)) {
      final rest = s.replaceFirst(_cancelledStart, '');
      if (rest != s && _request.hasMatch(TeacherWhen.plain(rest))) _one(rest);
      return;
    }
    if (_aboutTask.hasMatch(t) || _aside.hasMatch(t) || _sessionStarts.hasMatch(t)) return;
    if (_selfWork.hasMatch(t) && !_request.hasMatch(t)) return;
    final main = t.replaceAll(_parens, ' ');
    final deadline = _deadline.hasMatch(t);
    final when = TeacherWhen.find(_movedTo(s), _now, deadline: deadline || _dueMark.hasMatch(t) || _dayAndHour.hasMatch(t) || _untilHour.hasMatch(t), lastDay: _lastDay);
    if (when?.day == null && _forbids.hasMatch(t) && !_request.hasMatch(t) && !_dueMark.hasMatch(t)) return;
    final study = _study.hasMatch(t);
    final doing = _taskStart.hasMatch(main) ||
        when?.day != null && _taskStart.hasMatch(TeacherWhen.plain(when!.without(s)));
    final asks = _request.hasMatch(main) && (study || _handIn.hasMatch(main)) || doing && !_weHand.hasMatch(main) || _tasksFor.hasMatch(t) || study && when == null && _workToDo.hasMatch(main);

    if (_refuses.hasMatch(t) && !deadline && !_request.hasMatch(t) && when?.isDue != true) return;
    if (when == null && (_lasts.hasMatch(t) || _marks.hasMatch(t) && !_request.hasMatch(t) && !_sent.hasMatch(t)) || _mustHave.hasMatch(t) && !_request.hasMatch(t)) return;
    if (_teacherDid.hasMatch(t) && !_request.hasMatch(t) && !_deadline.hasMatch(t)) return;
    final awaits = when?.minutes != null && !when!.isDue && _awaits.hasMatch(t);

    if (when?.day != null) _lastDay = when!.day;
    final earlier = _before;
    _before = study || doing ? s : earlier;

    if (when?.day != null && (_listedDates(s) || _ownDates(s))) return;
    final due = when != null && !awaits &&
        (_dueMark.hasMatch(t) || when.isDue || _dayAndHour.hasMatch(t) || _hasOwn && when.day != null && when.without(s).replaceAll(_link, '').trim().isEmpty);
    if (!due && when?.day == null && _standing.hasMatch(t)) return;
    if (due) {
      _addDue(s, when, study, earlier);
      return;
    }
    if (when?.day != null && !study && (_handIn.hasMatch(main) || _weHand.hasMatch(main))) {
      if (_attachDue(s, when!.at(_today))) return;
      if (earlier != null && !_hasOwn) {
        _found.add(_Found.of(earlier, _today, _request)..due = when.at(_today));
        return;
      }
    }
    final meets = when?.minutes != null && _meeting.hasMatch(main);
    final event = meets || awaits ||
        when?.day != null &&
            (_exam.hasMatch(main) || _lesson.hasMatch(main) && _movedExam.hasMatch(main) || _defend.hasMatch(main) || when!.minutes != null && (study || _pairWord.hasMatch(main) || _admission.hasMatch(main)));
    if (event && when!.day != null && _hasOwn && _sameWork(s) && _attachDue(s, when.at(_today))) return;
    if (!due && !asks && !_sent.hasMatch(main) && _sentMid.hasMatch(main)) {
      _found.add(_Found.of(when?.without(s) ?? s, _today, _exam));
      return;
    }
    if (event || asks && when?.day != null) {
      _found.add(_Found.of(when!.without(s), _today, _request, s)
        ..due = when.at(_today)
        ..isEvent = when.minutes != null);
      return;
    }
    if (asks) {
      if (wasHeading && _homework.hasMatch(_heading!)) {
        _found.add(_Found(_heading!, _today)..note = s);
      } else {
        _found.add(_Found.of(s, _today, _request));
      }
      return;
    }
    if (study && _sent.hasMatch(main)) {
      final name = s.replaceFirst(_sentEnd, '').replaceFirst(_sentStart, '');
      _found.add(_Found(name.isEmpty ? s : name, _today));
      return;
    }
    if (_exam.hasMatch(main) && _opens.hasMatch(main) && _someTime.hasMatch(t)) {
      _found.add(_Found.of(s, _today, _exam));
      return;
    }
    if (earlier != null && !_hasOwn && when == null && _solo.hasMatch(t)) {
      _found.add(_Found.of(earlier, _today, _study)..note = s);
      return;
    }
    final short = s.split(' ').length < 9 || _homework.hasMatch(s) && _named.hasMatch(s.replaceAll(_digits, ''));
    if (wasHeading && _homeworkLine.hasMatch(t) && _homework.hasMatch(_heading!)) {
      _found.add(_Found(_heading!, _today)..note = s);
      return;
    }
    if (_homeworkLine.hasMatch(t) || _homework.hasMatch(t) && _r(r'^(?:дз|лр)').hasMatch(t) && short) {
      final day = when?.day == null ? null : when;
      _found.add(_Found((day?.without(s) ?? s).replaceFirst('#', ''), _today)
        ..due = day?.at(_today)
        ..takesLinks = true);
      return;
    }
    if (_exam.hasMatch(main) || _strongWork.hasMatch(main) && short) {
      _heading = s;
      _headingIsLast = true;
    } else if (deadline && _found.isEmpty && when != null) {
      _addDue(s, when, study);
    }
  }

  static final _nextTime = _r(r'^на\s+наступн\p{L}+\s+(?:раз|занятт\p{L}*)\s*[-–—:]\s*(\S.*)$');
  static final _teacherPart = _r(
      r"(?:,?\s+(?:а|і|бо|тоді)\s+(?:\p{L}+\s+){0,2}|,\s+(?:\p{L}+\s+)?)(?:я(?!.*(?<!\p{L})ви(?!\p{L}))\s.*|(?:перевірю|подивлюся|подивлюсь|гляну|перегляну|оціню))[\s.!]*$|"
      r",\s+(?:посилання|дату|час|аудиторію|варіанти?|деталі|завдання|білети?|код)\s+(?:\p{L}+\s+){0,2}(?:надішлю|скину|дам|напишу|розішлю|повідомлю|уточню).*$|"
      r",\s+(?:\p{L}+\s+){0,2}не\s+прий(?:му|маю|маються).*$|"
      r",\s+(?:запитан\p{L}*|питан\p{L}*)\s+(?:\p{L}+\s+)?пишіть.*$");
  static final _insteadOf = _r(r'^.*(?<!\p{L})не\s+буде,?\s+(?:а\s+)?замість\s+(?:неї|нього|цього|них)\s+');
  static final _lasts = _r(r'(?<!\p{L})[ву]\s+(?:усній|письмовій|тестовій)\s+формі|(?<!\p{L})(?:пишете|триває|триватиме|тривалість)\s.*\d+\s*(?:хв|годин)');
  static final _awaits = _r(r'(?<!\p{L})чекаю\s+(?:всіх|усіх|вас)\s');
  static final _eve = _r(r'(?<!\p{L})напередодні(?!\p{L})');
  static final _cancelled = _r(r'(?<!\p{L})(?:не\s+(?:буде|відбудеться)|скасован\p{L}*|пропускаємо)(?!\p{L})');
  static final _cancelledStart = _r(r'^[^,]*(?<!\p{L})(?:не\s+(?:буде|відбудеться)|скасован)[^,]*,\s+(?:тому\s+)?');
  static final _forbids = _r(r'(?<!\p{L})не\s+(?!забу)\p{L}+(?:те|іть)(?:с[ья])?(?!\p{L})');
  static final _aboutTask = _r(r'(?<!\p{L})(?:оціню|прийма|зарахову)(?:ється|ються)\s+(?:тільки|лише|якщо|за)(?!\p{L})|(?<!\p{L})склада(?:ється|ються|тиметься)\s+з\s|\d+\s+бал.*\d+\s+бал|(?<!\p{L})помилка\s+в\s+|(?<!\p{L})буд(?:е|уть)\s+(?:\p{L}+\s+)?\d+\s+(?:\p{L}+\s+)?(?:задач|питан|завдан|запитан|тестов)|на\s+виконання\s+(?:дається|дам|буде|маєте|є)(?!\p{L})');
  static final _workToDo = _r(
      '^(?:\\p{L}+\\s+)?(?:$_noun)(?:\\s+(?!буде|вже|встиг|залиш)\\S+){0,6}?\\s+(?<!(?:мож\\p{L}+|змож\\p{L}+|щоб|як|хоч\\p{L}+|право|ті,?\\s+хто)\\s+(?:\\S+\\s+){0,3})(?:$_do|опрацювати|вивчити|переробити|доробити|принести|переписати)(?!\\p{L})');
  static final _admission = _r(r'(?<!\p{L})допуск\p{L}*');
  static final _selfWork = _r(r'(?<!\p{L})(?:розішлю|розсилаю|перевірю|перегляну|виставлю(?!.*(?:тест|мкр|контрольн))|викладу|оголошу|роздам|скину|надішлю)(?!\p{L})');
  static final _sessionStarts = _r(r'(?<!\p{L})почн\p{L}+\s+(?:\p{L}+[-\s])*сесія');
  static final _aside = _r(r'^(?:результати|(?:головне\s+)?пишіть\s+(?:номер|умов|чітко)\p{L}*|щоб|наприклад|якщо\s+(?:хочете|здаєте|здано|стоїть|просто)|якщо\s+до\s.*\sбуде|або|обов.язково(?!\s+(?:на|при|ви|з|за|про|пере|під)\p{L}+(?:іть|йте)))(?!\p{L})|атестаці\p{L}*\s.*(?<!\p{L})з\s+\d|(?<!\p{L})якщо\s+до\s.*\sбуде(?!\p{L})|'
      r'(?<!\p{L})(?:запитан\p{L}*|питан\p{L}*)\s.*пишіть|(?<!\p{L})(?:зроблю|оцінка\s+перетворюється|не\s+забу\p{L}+\s+підпис\p{L}+|уважно\s+читайте|не\s+(?:треба|потрібно)|можна\s+не)(?!\p{L})');
  static final _standing = _r(r'від\s+руки|за\s+посібник|в\s+зошиті|теоретичні\s+відомості');
  static final _meeting = _r(r'(?<!\p{L})(?:зустріч(?!а)|зустрінемо\p{L}+|занятт\p{L}\s.*перенос|зустрічаємо\p{L}+|(?:пар[ау]|занятт\p{L}|лекці\p{L})\s+(?:розпочн|почн|почин|перенос)\p{L}+|підключ(?:ення|а\p{L}+)|відбу(?:деться|дуться|ватиметься|вається|ватися)|^сем\p{L}*\.?\s*\d)');
  static final _defend = _r(r'(?<!\p{L})(?:будемо\s+захищати|захищаємо|захища(?:ють|єте)|мої\s+бригади\s+проход\p{L}+)(?!\p{L})');

  static final _dateKinds = [
    (_r(r'екзам|іспит|сесі'), 'Екзамен'),
    (_r(r'залік'), 'Залік'),
    (_r(r'захист'), 'Захист'),
    (_r(r'консультац'), 'Консультація'),
    (_r(r'контрольн|мкр'), 'Контрольна'),
    (_r(r'перездач|перескладан'), 'Перездача'),
  ];

  static String? _dateKind(String text) => _dateKinds.where((k) => k.$1.hasMatch(text)).firstOrNull?.$2;

  bool _listedDates(String s) {
    final m = _dates.firstMatch(s);
    if (m == null) return false;
    final kind = _datesHead.hasMatch(s) ? _dateKind(m[1]!) : m[1]!;
    if (kind == null) return false;
    final parts = <_Found>[];
    for (final c in m[2]!.split(RegExp(r'[,;]\s+(?=\p{L}|\d+\s\p{L})', unicode: true))) {
      final when = TeacherWhen.find(c, _now);
      if (when?.day == null) return false;
      final name = when!.without(c);
      parts.add(_Found('$kind: $name', _today)
        ..due = when.at(_today)
        ..isEvent = when.minutes != null && !when.isDue
        ..subject = _subjectOf(name));
    }
    _found.addAll(parts);
    return true;
  }

  bool _ownDates(String s) {
    final clauses = s.split(RegExp(r',\s+(?![^(]*\))'));
    if (clauses.length < 2 || _whoever.hasMatch(s)) return false;
    final parts = <_Found>[];
    var lead = '';
    for (final clause in clauses) {
      final c = '$lead$clause';
      final when = TeacherWhen.find(c, _now, deadline: _dueMark.hasMatch(s), lastDay: _eve.hasMatch(c) ? parts.lastOrNull?.due : null);
      if (when?.day == null && parts.isEmpty && lead.isEmpty) {
        lead = '$c, ';
        continue;
      }
      if (when?.day == null || lead.isNotEmpty && !when!.isDue) return false;
      lead = '';
      final name = when!.without(c);
      final isWork = _study.hasMatch(name) || _strongWork.hasMatch(name);
      if (!isWork && (parts.isEmpty || !name.contains(_letter) || !when.isDue && name.split(' ').length > 3)) return false;
      final single = name.contains(' ') || _study.hasMatch(name) || parts.isEmpty;
      parts.add(_Found(single ? name : '$name (${parts.first.title.split(',').first})', _today)
        ..due = when.at(_today)
        ..isEvent = !_dueMark.hasMatch(s) && !when.isDue && when.minutes != null && _exam.hasMatch(name));
    }
    if (parts.length < 2) return false;
    if (_hasOwn && _found.last.due == null) {
      final whole = _found.removeLast();
      for (final p in parts) {
        p.note = whole.title;
      }
    }
    _found.addAll(parts);
    return true;
  }

  static final _letter = RegExp(r'\p{L}', unicode: true);
  static final _label = _r(r'^(?:дата|час|початок|коли)\s*:\s*\S');
  static final _place = _r(r'^(?:аудиторія|місце|де|корпус)\s*:\s*\S');

  List<String> _labelled(List<String> lines) {
    final at = lines.indexWhere(_label.hasMatch);
    if (at < 1) return lines;
    var end = at;
    while (end < lines.length && (_label.hasMatch(lines[end]) || _place.hasMatch(lines[end]))) {
      end++;
    }
    final facts = lines.sublist(at, end).join(', ');
    final when = TeacherWhen.find(facts, _now);
    if (when?.day == null) return lines;
    _found.add(_Found(lines[at - 1], _today)
      ..note = facts
      ..due = when!.at(_today)
      ..isEvent = when.minutes != null);
    return [...lines.take(at - 1), ...lines.skip(end)];
  }

  String? _before;
  static final _homeworkLine = _r('^(?:$_ordinal\\s+)?' r'(?:домашка|домашнє(?:\s+завдання)?|дз|завдання)(?:\s[^:]{0,30})?:\s*\S');
  static final _taskStart = _r(r"^(?:вдома:\s*|прохання\s+)?(?:про|пере)?(?:читати|надсилати|здавати|підписувати|скидати|вивчити|глянути|розв'язати|виконати|зробити|підготувати(?:ся|сь)?|оформити|написати|"
      r"опрацювати|повторити|доробити|завантажити|надіслати|знайти|обчислити|скласти|побудувати|законспектувати|принести)(?!\p{L}|\s+(?:будете|можна|треба))");
  static final _weHand = _r(r'(?<!\p{L})(?:здаємо|здача|здати|обговорюємо|розбираємо|приносимо)(?!\p{L})');
  static final _moved = _r(r'(?<!\p{L})перен[еоі]с\p{L}*\s+(?=на\s)');

  static String _movedTo(String s) {
    final m = _moved.firstMatch(s);
    return m == null ? s : s.substring(m.end).padLeft(s.length, '_');
  }

  bool _sameWork(String title) {
    final work = _exam.stringMatch(title)?.toLowerCase();
    if (work == null || _found.isEmpty) return false;
    return _found.last.title.toLowerCase().contains(work.length > 4 ? work.substring(0, 4) : work);
  }

  bool _attachDue(String s, DateTime at) {
    final near = _hasOwn || _isNext && _deadline.hasMatch(s);
    if (!near || _found.isEmpty || _found.last.due != null) return false;
    _found.last.due = at;
    if (_found.last.fromList) {
      for (var i = _found.length - 2; i >= 0 && identical(_found[i].list, _found.last.list); i--) {
        _found[i].due ??= at;
      }
    }
    return true;
  }

  static final _opens = _r(r'(?<!\p{L})буд\p{L}+\s+(?:відкрит\p{L}*|відкриватис[ья])');
  static final _someTime = RegExp(r'\d{1,2}[:.]\d{2}');
  static final _deadlineEnd = _r('[\\s,:]*(?:(?:до|поки)\\s+)?(?:(?<!продовж\\p{L}*\\s+)$_deadlineWord|(?<=,\\s*)термін)[\\s:]*\$');
  static final _onlyDeadline = _r('$_deadlineWord|(?:крайній\\s+|кінцевий\\s+|останній\\s+)?термін\\p{L}*\\s+(?:здачі|подачі)[\\s:.–—-]*(?=\\d|${TeacherWhen.weekdays}|до\\s)|виконання');

  void _addDue(String s, TeacherWhen when, bool study, [String? earlier]) {
    final own = study && _study.hasMatch(TeacherWhen.plain(s).replaceAll(_onlyDeadline, ' '));
    final at = when.at(_today);
    if (!own) {
      if (_attachDue(s, at)) return;
      final about = _heading ?? earlier;
      if (about != null) {
        _found.add(_Found.of(about, _today, _exam)
          ..note = s
          ..due = at);
        _heading = null;
        return;
      }
    }
    if (!study && !_dueMark.hasMatch(s) && !_dayAndHour.hasMatch(TeacherWhen.plain(s)) && !_untilHour.hasMatch(TeacherWhen.plain(s)) && when.without(s).isEmpty) return;
    final title = _deadline.matchAsPrefix(s) != null
        ? when.withoutAll(s)
        : when.without(s).replaceFirst(_deadlineEnd, '').replaceFirst(_sentEnd, '');
    if (_deadline.matchAsPrefix(s) != null && _sameWork(title) && _attachDue(s, at)) return;
    _found.add(_Found.of(title.isEmpty ? s : title, _today, _dueMark, s)..due = at);
  }
}

class _Found {
  _Found(this.title, this.today);

  factory _Found.of(String full, DateTime today, RegExp key, [String? source]) {
    if (full.length <= _long) return _Found(full, today);
    final text = full.replaceAll(RegExp(r'\s*\([^()]*\)'), '');
    if (text.length <= _long) return _Found(text, today)..note = source ?? full;
    final clauses = text.split(RegExp(r'(?<=[,;:])\s+(?![^(]*\))'));
    var i = clauses.indexWhere((c) => key.hasMatch(TeacherWhen.plain(c)));
    if (i < 0) i = 0;
    var title = clauses[i];
    while (++i < clauses.length && title.length + clauses[i].length < _long) {
      title = '$title ${clauses[i]}';
    }
    return _Found(title.replaceFirst(_lead, ''), today)..note = source ?? full;
  }

  static final _lead = RegExp(r'^(?:а|то|і|та|що|якщо|тому)\s+', caseSensitive: false);
  static const _long = 100;

  String title;
  final DateTime today;
  String? note;
  String? subject;
  DateTime? due;
  bool isEvent = false;
  List<String>? list;
  bool get fromList => list != null;
  bool hasFile = false;
  bool takesLinks = false;

  void add(String line) => note = note == null ? line : '$note\n$line';

  static final _short = RegExp(r'(?<!\p{L})(?:лр|дз|мкр|ргр|зкр)(?!\p{L})', caseSensitive: false, unicode: true);
  static final _edges = RegExp(r'^[\s,;:.\-–—]+|[\s,;:.!*\-–—]+$');

  GeminiParsedItem item(String uiLang) {
    final open = title.contains(')') ? -1 : title.lastIndexOf('(');
    final clean = (open > 0 ? title.substring(0, open) : title)
        .replaceAll('_', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceAll(RegExp(r' (?=,)'), '')
        .replaceAllMapped(_short, (m) => m[0]!.toUpperCase())
        .replaceAll(_edges, '');
    final at = due;
    return GeminiParsedItem(
      type: isEvent ? 'scheduled_event' : 'kpi_task',
      title: FastUkrainianVoiceParser.localizeTitleForUi(clean.isEmpty ? title : clean, uiLang),
      description: isEvent && subject != null ? [subject, ?note].join('\n') : note,
      scheduledTime: isEvent ? at : null,
      deadline: at,
      alarmRequired: isEvent,
      category: 'Study',
      logicalDate: LogicalDateHelper.formatKey(
          at == null ? LogicalDateHelper.currentLogicalDate() : LogicalDateHelper.getLogicalDate(at)),
      subjectName: isEvent ? null : subject ?? (uiLang == 'en' ? 'General (KPI)' : 'Загальне (КПІ)'),
    );
  }
}
