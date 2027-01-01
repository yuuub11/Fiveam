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
      r"пр[еи]зентаці|відповід[іьей]|питан|прізвищ|умов|курсов|про[єе]кт|відпрацюв|олімпіад|атестаці|файл|тем[аиу](?!\p{L}))\p{L}*";
  static final _study = _r('(?<!\\p{L})(?:$_noun)');
  static final _exam = _r(r"(?<!\p{L})(?:(?:мкр|зкр|кр)[-_\s]?\d*(?!\p{L})|(?:контрольн|екзам|іспит|залік|олімпіад|тест(?!ув)|сесі[яюї]|консультац)\p{L}*)");
  static final _pairWord = _r(r'(?<!\p{L})[1-5]\s+пар[аіу](?!\p{L})');
  static final _homework = _r(r'^#?(?:лр|дз|ргр|мкр|домашн\p{L}*|лабораторн\p{L}*|щодо\s+\p{L}+)(?!\p{L})');
  static final _strongWork = _r(r'(?<!\p{L})(?:лр|дз|ргр|мкр|зкр)(?!\p{L})');

  static const _deadlineWord = r'(?:де+д?лайн|дедла[йи]н|делайн|дедлан)\p{L}*';
  static final _deadline = _r('(?<!\\p{L})$_deadlineWord');
  static final _dueMark = _r('(?<!\\p{L})(?:$_deadlineWord|'
      r'(?:кінцевий\s+)?термін\s+здачі|приймаю(?:ться)?|приймається|відкрит\p{L}*|відкриватись|закри(?:ється|ються|ття)|'
      r'здача|здавати|здати|доздати|не\s+пізніше|час\s+(?:для|на)\s+виконання)(?!\p{L})');

  static const _ask =
      r"(?:під)?готуйте(?:ся|сь)?|викон(?:уйте|айте)|(?:з|до)?роб(?:іть|ите)|зда(?:вайте|йте|єте|сте)|(?:на)?пиш(?:іть|ете)|"
      r"надсила(?:йте|єте)|надішліть|присилайте|пришліть|прикріп(?:ляйте|іть)|(?:за|під)вантаж(?:уйте|те|іть)|загруз\p{L}*іть|"
      r"видал(?:іть|яйте)|опрацьовуйте|опрацюйте|прогля(?:ньте|дайте|нете)|перегля(?:ньте|дайте|нете)|подивіться|"
      r"(?:про)?чита(?:йте|єте)|вивч(?:іть|айте)|пройд(?:іть|ете)|перев\p{L}{1,5}те|розв'яж\p{L}+|(?:по)?розв'яз(?:ати|увати|уйте)|"
      r"оформ(?:іть|ляйте|люйте)|захищайте|захистіть|принес(?:іть|ете)|перенос(?:ьте|ите)|перенесіть|виправ(?:те|ляйте)|"
      r"зареєструйтес[яь]|обирайте|оберіть|повтор(?:іть|юйте)|скиньте|скидайте|подумайте|не\s+забу(?:вайте|дьте)|"
      r"зверніть\s+увагу\s+на\s+(?=задач|тем|лекці|питан)|(?:при|над)силаємо|нехай\s+буде|"
      r"(?:треба|потрібно|необхідно)\s+(?:\p{L}+\s+){0,2}(?:здати|написати|виконати|зробити|підготувати|надіслати|завантажити|оформити)";
  static final _request = _r("(?<!\\p{L})(?<!не\\s+)(?:$_ask)(?!\\p{L})");
  static final _handIn = _r(r"(?<!\p{L})(?<!не\s+)(?:зда(?:вайте|йте|єте)|надсилайте|надішліть|прикріп(?:ляйте|іть)|(?:за|під)вантаж(?:уйте|те))(?!\p{L})");

  static const _sentWord =
      r'(?:розісла|надісла|призначи|викла|створи|відкри|зада)(?:ла|в)';
  static final _sent = _r('^(?:я\\s+)?$_sentWord(?!\\p{L})|(?<!\\p{L})$_sentWord[\\s.!]*\$');
  static final _sentEnd = _r('[\\s,-]*(?<!\\p{L})$_sentWord[\\s.!]*\$');

  static final _greeting = _r(
      r'^(?:(?:добр(?:ий|ого|ої)|добридень)(?:\s+(?:день|дня|вечір|вечора|ранок|ранку))?|'
      r'вітаю(?:\s+(?:груп|всіх|вас|хлопці|дівчата|студент)[^.!,]*)?|шановні(?:\s+\p{L}+)?|колеги|друзі)(?!\p{L})[\s,.!]*');
  static final _opener = _r(
      r'^(?:нагадую(?:,?\s+що(?!\p{L})|[:,])|будь\s+ласка,?|уточнення!+|також|тому|а|та|і|то|якщо(?=\s+до\s)|щодо)(?!\p{L})[\s,]*');
  static final _newTask = _r(r'^нов[еі]\s+завдан+\p{L}*[\s!.:]*$');
  static final _junkStart = _r(r'^[^\p{L}\p{N}#(«"]+');

  static final _groupCode = _r(r'(?<![\p{L}\d])\p{L}{2}\s?-\s?\d{2}\p{L}?(?![\p{L}\d-])');
  static final _groupLine = _r(r'^\p{Lu}{2}\s?-\s?\d{2}\p{Ll}?(?:\s*(?:,|і|та)\s*(?:\p{Lu}{2}\s?-\s?)?\d{2})*:?$');
  static final _file = _r(r'^(?:файл:\s*)(\S.*)\.(?:docx?|pdf|pptx?|xlsx?|zip|rar|jpe?g|png|txt)$');
  static final _url = RegExp(r'^https?://\S+$');
  static final _numbersOnly = _r(r'^(?:(?:задач[іаи]|№|n|вправ[иа])\s*)?\d+\.\d+(?:\(\d+\))?(?:\s*(?:,|та|і|й)\s*\d+\.\d+(?:\(\d+\))?)*\.?$');
  static final _roster = RegExp(r"^\p{Lu}[\p{Ll}'’ʼ]+(?:\s\p{Lu}[\p{L}.]*)*\s*[-–—]\s*\S{1,8}$", unicode: true);
  static final _mark = RegExp(r'^(?:(\d{1,2})[.)]\s*(?!\d)|[-–—•*▪·]\s+|[✅☑✔🔹🔸📌]\uFE0F?\s*)(?=\S)', unicode: true);
  static final _keycap = RegExp('^(\\d{1,2})\uFE0F?\u20E3\\s*');
  static final _bareMark = RegExp(r'^(\d{1,2})\s+(?=\p{L}{2})', unicode: true);
  static final _rule = _r(
      r"(?<!\p{L})(?:має|мають|забороняється|зобов'язан\p{L}*|повинн\p{L}*|може\s+бути|викону(?:ється|ються)|право)(?!\p{L})");
  static final _infinitiveStart = _r(r"^[\p{L}']+(?:ти|тися|тись)(?!\p{L})");
  static final _row = _r('^(?:${TeacherWhen.weekdays}|${TeacherWhen.shortDays})[,.]?\\s+'
      r'\d{1,2}(?:\.\d{2}(?:\.\d{4})?|\s+\p{L}+)[,:]?\s*(?:о\s+)?(?:\d{1,2}[:.]\d{2})?\s*[-–—:,]?\s*(?=\p{L})');
  static final _datedRow = _r(r'^(\S.{1,70}?)\s*[-–—:]\s*((?:до\s+)?\d{1,2}(?:\.\d{2}(?:\.\d{4})?|\s+\p{L}+))\.?$');
  static final _numberedWork = _r(r'^((?:завдання|лр|дз|лабораторна)\s*№?\s*\d+)\s*[:–—]\s*(\S.*)$');
  static final _spent = _r(r'на\s+(?:час\s+)?виконання\s*[-–—:]?\s*\d');

  static final _telegramHead = RegExp(r'^(.{1,60}), \[(\d{1,2})\.(\d{1,2})\.(\d{4}) (\d{1,2}):(\d{2})(?::\d{2})?\]:?\s*$');
  static final _exportHead = RegExp(r'^#{2,4}\s+(\d{1,2})\.(\d{1,2})\.(\d{4}) (\d{1,2}):(\d{2}), .*$');
  static final _chatHead = RegExp(r'^#{1,2}\s+(\S.*)$');
  static final _chatInfo = _r(r'^чат:\s.*повідомлень:\s*\d+\.?$');
  static final _sentence = RegExp(r'(?<=[.!?…])\s+(?=[^\p{L}\d]*[\p{Lu}])', unicode: true);
  static final _parens = RegExp(r'\([^()]*\)');

  static List<GeminiParsedItem>? read(String text, String uiLang) {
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

    for (final raw in text.split(RegExp(r'[\r\n]+'))) {
      final line = raw.trim();
      final sent = _exportHead.firstMatch(line) ?? _telegramHead.firstMatch(line);
      if (sent != null) {
        head ? close() : lines = [];
        head = true;
        final at = sent.pattern == _telegramHead ? 1 : 0;
        int n(int i) => int.parse(sent[i + at]!);
        now = DateTime(n(3), n(2), n(1), n(4), n(5));
      } else if (_chatHead.firstMatch(line) case final m?) {
        if (head) close();
        chat = m[1]!;
      } else if (!_chatInfo.hasMatch(line)) {
        lines.add(line);
      }
    }
    if (!head && !_isTeacher(text)) return null;
    close();
    all.addAll(part?._found ?? const []);
    return [for (final f in all) f.item(uiLang)];
  }

  static bool _isTeacher(String text) {
    final t = TeacherWhen.plain(text);
    final lines = [for (final l in t.split('\n')) l.trim()];
    if (lines.any((l) =>
        _file.hasMatch(l) ||
        _newTask.hasMatch(l) ||
        l.toLowerCase().startsWith('#дз') ||
        _numberedWork.hasMatch(l))) {
      return true;
    }
    if (lines.where(_roster.hasMatch).length > 2 && _groupCode.hasMatch(t)) return true;
    if (lines.where(_datedRow.hasMatch).length > 1) return true;
    final sentences = [for (final l in lines) ...l.split(_sentence).where((s) => s.trim().isNotEmpty)];
    if (sentences.length > 2 && (_toStudents.hasMatch(t) || _greetingLine.hasMatch(t))) return true;
    final several = sentences.length > 1;
    for (final line in [...lines, if (several) lines.join(' ')]) {
      if (_toGroup.hasMatch(line)) return true;
      for (final s in line.split(_sentence)) {
        final study = _study.hasMatch(s);
        if (_request.hasMatch(s) && (_handIn.hasMatch(s) || study) && _plural.hasMatch(s)) return true;
        if (_sent.hasMatch(s) && study && s.split(' ').length < 8) return true;
        if (study && _spent.hasMatch(s)) return true;
        if (!_deadline.hasMatch(s) && !_teacherDue.hasMatch(s)) continue;
        final found = TeacherWhen.find(s, LogicalDateHelper.clock(), deadline: true);
        if (found != null && (several || found.minutes != null || _teacherDue.hasMatch(s))) return true;
      }
    }
    return false;
  }

  static final _toStudents = _r(r'(?<!\p{L})(?:ви|вас|вам|ваш\p{L}*|студент\p{L}*)(?!\p{L})');
  static final _greetingLine = _r(r'^(?:добр\p{L}+(?:\s+(?:день|дня|вечір|вечора|ранку))?)\s*[.!]', lines: true);
  static final _toGroup = _r(r'(?<!\p{L})(?:шановні|вітаю\s+груп\p{L}*|(?:вітаю|добр\p{L}+\s+\p{L}+)[,\s]+(?:\p{L}+\s+)?студент\p{L}*)(?!\p{L})');
  static final _plural = _r(r"(?<!\p{L})\p{L}+(?:те|теся|тесь|іть|ємо)(?!\p{L})|(?:треба|потрібно)\s.*\sвам");
  static final _teacherDue = _r(
      r'(?<!\p{L})(?:кінцевий\s+термін|термін\s+здачі|приймаю(?:ться)?|(?:буд\p{L}+|тест\p{L}*.*)\s+відкрит\p{L}*|закриється)(?!\p{L})');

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

    if (!_schedule(lines)) _readLines(_datedRows(lines));
    for (final f in _found.skip(before)) {
      f.subject ??= subject;
    }
  }

  static final _topics = [
    (_r(r'гальван|електроліз|гідроліз|корозі[яїю]|неорганічн|будов\p{L}+\s+атома'), 'Хімія'),
    (_r(r'електростат|магнетизм|молекулярн\p{L}+\s+фізи|молекулярці'), 'Загальна фізика'),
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

  List<String> _datedRows(List<String> lines) {
    final rows = {
      for (final l in lines)
        if (_datedRow.firstMatch(l) case final m?)
          if (TeacherWhen.find(m[2]!, _now) case final found? when found.day != null) l: (m[1]!, found),
    };
    if (rows.length < 2) return lines;
    for (final (title, found) in rows.values) {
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
      final list = <String>[];
      var last = 0;
      var j = i;
      for (; j < lines.length; j++) {
        final line = lines[j].replaceFirstMapped(_keycap, (m) => '${m[1]}. ');
        final m = _mark.firstMatch(line) ??
            (list.isEmpty ? null : switch (_bareMark.firstMatch(line)) {
              final b? when int.parse(b[1]!) == last + 1 => b,
              _ => null,
            });
        if (m == null) break;
        last = int.tryParse(m[1] ?? '') ?? last;
        list.add(line.substring(m.end).trim());
      }
      if (list.length > 1) {
        flush();
        _list(list);
        i = j;
        continue;
      }
      prose.add(lines[i++]);
    }
    flush();
  }

  void _list(List<String> list) {
    bool tells(String s) =>
        !_infinitiveStart.hasMatch(TeacherWhen.plain(s)) &&
        !_request.hasMatch(TeacherWhen.plain(s).split(' ').take(4).join(' ')) &&
        (_rule.hasMatch(TeacherWhen.plain(s)) || s.split(' ').length > 20);
    if (list.where(tells).length * 2 > list.length) return;
    for (final s in list) {
      final when = TeacherWhen.find(s, _now);
      final day = when != null && (when.isDue || when.day != null) ? when : null;
      _found.add(_Found(day?.without(s) ?? s, _today)
        ..due = day?.at(_today)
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
        _sentences(text);
        text.clear();
        if (file != null) {
          _addFile(line, file[1]!);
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
    } else if (_exam.hasMatch(title)) {
      _found.add(_Found(title, _today)..hasFile = true);
    }
  }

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
      if (_numberedWork.firstMatch(line) case final m?) {
        _found.add(_Found(m[1]!, _today)..note = m[2]);
        continue;
      }
      line.split(_sentence).forEach(_one);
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
    final t = TeacherWhen.plain(s);
    final main = t.replaceAll(_parens, ' ');
    final deadline = _deadline.hasMatch(t);
    final when = TeacherWhen.find(s, _now, deadline: deadline, lastDay: _lastDay);
    final study = _study.hasMatch(t);
    final asks = _request.hasMatch(main) && (study || _handIn.hasMatch(main));

    if (when?.day != null) _lastDay = when!.day;

    final due = when != null && (_dueMark.hasMatch(t) || when.isDue && study);
    if (due) {
      _addDue(s, when, study);
      return;
    }
    final event = when != null &&
        when.day != null &&
        (_exam.hasMatch(main) || _pairWord.hasMatch(main) && when.minutes != null);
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
      final name = s.replaceFirst(_sentEnd, '');
      _found.add(_Found(name.isEmpty ? s : name, _today));
      return;
    }
    if (_exam.hasMatch(main) && _opens.hasMatch(main) && _someTime.hasMatch(t)) {
      _found.add(_Found.of(s, _today, _exam));
      return;
    }
    final short = s.split(' ').length < 9;
    if (t.startsWith('#') || _homework.hasMatch(t) && _r(r'^(?:дз|лр)').hasMatch(t) && short) {
      _found.add(_Found(s.replaceFirst('#', ''), _today)..takesLinks = true);
      return;
    }
    if (_exam.hasMatch(main) || _strongWork.hasMatch(main) && short) {
      _heading = s;
      _headingIsLast = true;
    } else if (deadline && _found.isEmpty && when != null) {
      _addDue(s, when, study);
    }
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
  static final _onlyDeadline = _r('$_deadlineWord|виконання');

  void _addDue(String s, TeacherWhen when, bool study) {
    final own = study && _study.hasMatch(TeacherWhen.plain(s).replaceAll(_onlyDeadline, ' '));
    final at = when.at(_today);
    if (!own) {
      if (_attachDue(s, at)) return;
      if (_heading != null) {
        _found.add(_Found.of(_heading!, _today, _exam)
          ..note = s
          ..due = at);
        _heading = null;
        return;
      }
    }
    final title = when.without(s);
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
