import '../../core/utils/logical_date_helper.dart';
import 'fast_ukrainian_voice_parser.dart';
import 'parsed_voice_item.dart';
import 'teacher_message.dart';
import 'thing_numbers.dart';
import 'voice_rules.dart';

class QuickAddList {
  QuickAddList._(this._groups) : _message = null;
  QuickAddList._message(String this._message) : _groups = const [];

  final List<_Group> _groups;
  final String? _message;

  static final _number = RegExp(r'^\s*(\d{1,2})[.)]\s*(?!\d)(?=\S)');
  static const _action = r"(?=[\p{L}'’ʼ]{2,}(?:ти|тися|тись)(?!\p{L}))";
  static final _anyBareNumber = RegExp(r'^\s*(\d{1,2})\s+(?=\p{L}{2})', unicode: true);
  static final _bareNumber = RegExp('^\\s*(\\d{1,2})\\s+$_action', unicode: true);
  static final _bullet = RegExp(r'^\s*(?:[-–—•*▪]\s+|[✅☑✔🔹🔸📌]\uFE0F?\s*)(?=\S)', unicode: true);
  static final _keycap = RegExp('(\\d)\uFE0F?\u20E3\\s*');
  static final _emptyMark = RegExp(r'^\s*(?:\d{1,2}[.)]|[-–—•*▪])\s*$');
  static final _wordStart = RegExp(r'\p{L}', unicode: true);
  static final _digit = RegExp(r'\d');
  static final _edges = RegExp(r'^[\s,;:.\-–—]+|[\s,;:\-–—]+$');
  static final _academic = RegExp(
    r'(?<!\p{L})(?:дз|лр|мкр|ргр|лаб\p{L}*|протокол\p{L}*|домашн?\p{L}*|'
    r'конспект\p{L}*|параграф\p{L}*|вправ\p{L}*|задач\p{L}*|розділ\p{L}*|реферат\p{L}*|'
    r'практичн\p{L}*|контрольн\p{L}*|homework|lab|essay|exercises?)(?!\p{L})',
    caseSensitive: false,
    unicode: true,
  );

  static final _listName = RegExp(
    r'(?<!\p{L})(?:спис\p{L}*|покуп\p{L}*|куп\p{L}*|справ\p{L}*|завдан\p{L}*|задач\p{L}*|план\p{L}*|'
    r'дз|лр|лаб\p{L}*|домашн?\p{L}*|треба|потрібно|зробити|магазин\p{L}*|нотат\p{L}*|разом|терміново|'
    r'list|tasks?|todo|homework|shopping|plan|notes?|urgent)(?!\p{L})',
    caseSensitive: false,
    unicode: true,
  );

  static QuickAddList? read(String text) {
    final plain = text.replaceAllMapped(_keycap, (m) => '${m[1]}. ');
    final groups = _lines(plain) ?? _inline(plain);
    if (TeacherMessage.read(text, 'uk', isList: groups != null) != null) return QuickAddList._message(text);
    if (groups == null) return null;
    return QuickAddList._(groups);
  }

  static List<_Group>? _lines(String text) {
    final lines = [
      for (final l in text.split(RegExp(r'[\r\n]+')))
        if (l.trim().isNotEmpty && !_emptyMark.hasMatch(l)) l.trim(),
    ];
    final marked =
        lines.where((l) => _number.hasMatch(l) || _bullet.hasMatch(l)).length;
    if (marked < 2) return null;
    final groups = [_Group()];
    var loose = <String>[];
    var last = 0;
    final study = lines.any(_academic.hasMatch);
    for (final line in lines) {
      var number = _number.firstMatch(line);
      final bare = number != null
          ? null
          : _bareNumber.firstMatch(line) ?? (study ? _anyBareNumber.firstMatch(line) : null);
      if (bare != null && last > 0 && int.parse(bare[1]!) == last + 1) number = bare;
      if (number != null) last = int.parse(number[1]!);
      final mark = number ?? _bullet.firstMatch(line);
      if (mark == null) {
        loose.add(line);
        continue;
      }
      if (groups.last.items.isEmpty) {
        groups.last.header = loose.join(' ');
      } else if (loose.isNotEmpty) {
        final header = loose.join(' ');
        if (number != null
            ? number[1] == '1'
            : FastUkrainianVoiceParser.extractKpiSubject(header) != null) {
          groups.add(_Group()..header = header);
        } else {
          groups.last.items.last += ' $header';
        }
      }
      loose = [];
      groups.last.items.add(line.substring(mark.end).trim());
    }
    if (loose.isNotEmpty) {
      final tail = loose.removeLast();
      final last = groups.last;
      if (loose.isNotEmpty) last.items.last += ' ${loose.join(' ')}';
      if (last.header.isEmpty && last.isNote(tail)) {
        last.header = tail;
      } else {
        last.items.last += ' $tail';
      }
    }
    return groups;
  }

  static List<_Group>? _inline(String text) {
    final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    final first = RegExp(r'(?<![^\s:])1[.)]\s*(?!\d)(?=\S)').firstMatch(flat);
    if (first == null) return null;
    final head = flat.substring(0, first.start).trim();
    if (head.isNotEmpty && !head.endsWith(':') && _subject(head) == null) {
      return null;
    }
    final group = _Group()..header = head;
    var from = first.end;
    for (var n = 2; n < 100; n++) {
      final next = RegExp('(?<=[\\s,;])$n(?:[.)]\\s*(?=\\p{L})|\\s+$_action)', unicode: true)
          .allMatches(flat, from)
          .firstOrNull;
      if (next == null) break;
      group.items.add(flat.substring(from, next.start).trim());
      from = next.end;
    }
    if (group.items.isEmpty) return null;
    var tail = flat.substring(from).trim();
    if (group._subjectOf(head) == null) {
      final cut = tail.lastIndexOf(' ');
      final word = tail.substring(cut + 1);
      if (cut > 0 &&
          _nominative.hasMatch(word) &&
          tail.substring(0, cut).contains(' ')) {
        group.header = '$head $word'.trim();
        tail = tail.substring(0, cut);
      }
    }
    group.items.add(tail);
    return [group];
  }

  static final _nominative = RegExp(
    r'^(?:хімія|фізика|програмування|інформатика|матан|вишмат|математика|'
    r'англійська|креслення|історія|філософія|chemistry|physics)[.]?$',
    caseSensitive: false,
    unicode: true,
  );

  static String? _subject(String line) {
    if (FastUkrainianVoiceParser.saysInfinitive(line)) return null;
    if (line.split(' ').length > 8) return null;
    return FastUkrainianVoiceParser.extractKpiSubject(line);
  }

  List<GeminiParsedItem> parse(String uiLang) => switch (_message) {
        final text? => TeacherMessage.read(text, uiLang, always: true) ?? const [],
        null => [for (final g in _groups) ...g.parse(uiLang)],
      };

  List<GeminiParsedItem> check(List<GeminiParsedItem> ai, String uiLang) {
    final own = parse(uiLang);
    if (ai.length != own.length) return own;
    return [
      for (var i = 0; i < own.length; i++)
        _sameNumbers(ai[i], own[i])
            ? own[i].copyWith(
                title: FastUkrainianVoiceParser.localizeTitleForUi(
                    ai[i].title, uiLang),
                description: _message == null ? ai[i].description : own[i].description,
                priority: ai[i].priority,
              )
            : own[i],
    ];
  }

  static final _numbers = RegExp(r'\d+(?:[.,]\d+)*(?:\(\d+\))?');

  static bool _sameNumbers(GeminiParsedItem ai, GeminiParsedItem own) {
    List<String> of(String s) => [for (final m in _numbers.allMatches(s)) m[0]!];
    return ai.title.trim().isNotEmpty &&
        of('${ai.title} ${ai.description ?? ''}').join(' ') ==
            of('${own.title} ${own.description ?? ''}').join(' ');
  }
}

class _Group {
  String header = '';
  final List<String> items = [];

  bool get _study => items.any(QuickAddList._academic.hasMatch);

  bool isNote(String line) => _subjectOf(line) != null || _when(line) != null;

  String? _subjectOf(String line) {
    final known = QuickAddList._subject(line);
    if (known != null) return known;
    final name = line.replaceAll(QuickAddList._edges, '');
    if (!_study ||
        name.isEmpty ||
        !name.startsWith(QuickAddList._wordStart) ||
        name.split(' ').length > 3 ||
        QuickAddList._digit.hasMatch(name) ||
        QuickAddList._listName.hasMatch(name) ||
        FastUkrainianVoiceParser.saysInfinitive(name) ||
        _when(name) != null) {
      return null;
    }
    return name[0].toUpperCase() + name.substring(1);
  }

  static final _work = RegExp(
    r'(?<!\p{L})(?:дз|лр|мкр|ргр|зкр|лаб\p{L}*|протокол\p{L}*)(?!\p{L})',
    caseSensitive: false,
    unicode: true,
  );
  static final _clock = RegExp(r'(?<!\p{L})(?:о|об|at)\s+\d|\d:\d\d', caseSensitive: false, unicode: true);

  static bool _isWork(GeminiParsedItem item) =>
      item.type == 'kpi_task' || _work.hasMatch(item.title);

  static GeminiParsedItem _asWritten(
      GeminiParsedItem item, String text, String? when, String uiLang) {
    if (_when(text) != null || _clock.hasMatch(text) || item.type == 'habit') return item;
    final title = text
        .replaceAll(RegExp(r'[_\s]+'), ' ')
        .replaceAll(RegExp(r'[\s.;,!]+$'), '');
    final today = LogicalDateHelper.currentLogicalDate();
    return item.copyWith(
      type: 'kpi_task',
      category: 'Study',
      title: FastUkrainianVoiceParser.localizeTitleForUi(title, uiLang),
      clearScheduledTime: true,
      alarmRequired: false,
      subjectName: item.subjectName ?? (uiLang == 'en' ? 'General (KPI)' : 'Загальне (КПІ)'),
      logicalDate: when == null ? LogicalDateHelper.formatKey(today) : null,
      deadline: when == null ? DateTime(today.year, today.month, today.day, 23, 59) : null,
    );
  }

  static String? _when(String line) {
    final text = FastUkrainianVoiceParser.canonical(line);
    return FastUkrainianVoiceParser.deadlineIn(
                text, LogicalDateHelper.currentLogicalDate())
            ?.phrase ??
        FastUkrainianVoiceParser.dateIn(text);
  }

  List<GeminiParsedItem> parse(String uiLang) {
    final subject = (header.isEmpty ? null : _subjectOf(header)) ??
        (_study ? TeacherMessage.topicOf(items.join(' ')) : null);
    final when = header.isEmpty ? null : _when(header);
    final out = <GeminiParsedItem>[
      if (subject == null &&
          when == null &&
          !header.endsWith(':') &&
          FastUkrainianVoiceParser.hasVerb(header))
        ...FastUkrainianVoiceParser.parse(header, targetLanguage: uiLang),
    ];
    for (final text in items) {
      final dated = when != null && _when(text) == null ? '$when $text' : text;
      var item = FastUkrainianVoiceParser.parseOne(dated, uiLang) ??
          GeminiParsedItem(
            type: 'task',
            title: text,
            logicalDate: LogicalDateHelper.formatKey(
                LogicalDateHelper.currentLogicalDate()),
          );
      item = VoiceRules.normalize(item,
          transcript: ThingNumbers.hide(dated).text);
      if (subject != null &&
          (item.type == 'task' || item.type == 'kpi_task')) {
        final own = FastUkrainianVoiceParser.extractKpiSubject(text);
        final day = LogicalDateHelper.parseStrict(item.logicalDate);
        item = item.copyWith(
          type: 'kpi_task',
          category: 'Study',
          subjectName: own ?? subject,
          deadline: item.deadline ??
              (day == null
                  ? null
                  : DateTime(day.year, day.month, day.day, 23, 59)),
        );
      }
      out.add(_isWork(item) ? _asWritten(item, text, when, uiLang) : item);
    }
    return out;
  }
}
