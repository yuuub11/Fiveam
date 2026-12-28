import '../../core/utils/logical_date_helper.dart';
import 'fast_ukrainian_voice_parser.dart';
import 'parsed_voice_item.dart';
import 'thing_numbers.dart';
import 'voice_rules.dart';

class QuickAddList {
  QuickAddList._(this._groups);

  final List<_Group> _groups;

  static final _number = RegExp(r'^\s*(\d{1,2})[.)]\s*(?!\d)(?=\S)');
  static final _bullet = RegExp(r'^\s*[-–—•*▪]\s+(?=\S)');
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
    final byLine = _lines(text);
    final groups = byLine ?? _inline(text);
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
    for (final line in lines) {
      final number = _number.firstMatch(line);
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
      final next = RegExp('(?<=[\\s,;])$n[.)]\\s*(?=\\p{L})', unicode: true)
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

  List<GeminiParsedItem> parse(String uiLang) => [
        for (final g in _groups) ...g.parse(uiLang),
      ];

  List<GeminiParsedItem> check(List<GeminiParsedItem> ai, String uiLang) {
    final own = parse(uiLang);
    if (ai.length != own.length) return own;
    return [
      for (var i = 0; i < own.length; i++)
        _sameNumbers(ai[i], own[i])
            ? own[i].copyWith(
                title: FastUkrainianVoiceParser.localizeTitleForUi(
                    ai[i].title, uiLang),
                description: ai[i].description,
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
            of(own.title).join(' ');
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

  static String? _when(String line) {
    final text = FastUkrainianVoiceParser.canonical(line);
    return FastUkrainianVoiceParser.deadlineIn(
                text, LogicalDateHelper.currentLogicalDate())
            ?.phrase ??
        FastUkrainianVoiceParser.dateIn(text);
  }

  List<GeminiParsedItem> parse(String uiLang) {
    final subject = header.isEmpty ? null : _subjectOf(header);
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
      out.add(item);
    }
    return out;
  }
}
