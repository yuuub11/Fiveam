class ThingNumbers {
  ThingNumbers._(this.text, this._kept);

  final String text;
  final List<({String number, String name, bool aside})> _kept;

  static const _letters = 'бвгґджзклмнпрстфхцч';
  static const _parts = r'\(\d+(?:\s*[,-]\s*\d+)*\)';
  static const _one = '\\d+(?:\\.\\d+)*(?:$_parts)?';

  static const _end = r'(?![\d:(]|\.\d|\s*(?:%|(?:січ|лют|берез|квіт|трав|черв|лип|серп|верес|жовт|'
      r'листоп|груд|год|хв|дн|день|тиж|міс|раз|стор|ран|веч|грн|км|кг|числ|пар[аиу]|am|pm|'
      r'jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)\p{L}*))';
  static const _joint = r'\s*(?:,|(?:та|і|й|и|and)(?!\p{L}))\s*';

  static final _named = RegExp(
    r'(?<!\p{L})(?:(?<aside>задач[аіуию]?|вправ[аиіу]?|приклад\p{L}*|номер\p{L}*|пункт\p{L}*|'
    r'розділ\p{L}*|раздел\p{L}*|параграф\p{L}*|глав[аиіу]|упражнени\p{L}*|пример\p{L}*|'
    r'tasks?|exercises?|problems?|chapters?|sections?)|'
    r'тем[аиіу]|завдан\p{L}*|домашк\p{L}*|дз|д/з|лр|лаб\p{L}*|мкр|ргр|№|'
    r'homework|labs?|python|flutter|dart|java|kotlin|node|android|ios|windows|ubuntu|linux|gradle|unity|blender)'
    '\\s*(?:№\\s*)?(?<list>$_one(?:$_joint$_one$_end)*)$_end',
    caseSensitive: false,
    unicode: true,
  );

  static final _bracketed = RegExp('(?<![\\d.,\\p{L}])\\d+(?:\\.\\d+)*$_parts', unicode: true);

  static final _dateLike = RegExp(r'(?<![\d.])\d{1,2}\.0\d(?![\d(])|\d\.\d+\.\d{2,4}(?!\d)');
  static final _several = RegExp(r'[.(]|\d\D+\d');

  static ThingNumbers hide(String text, {bool withName = false}) {
    final kept = <({String number, String name, bool aside})>[];
    String word(String number, {String name = '', bool aside = false}) {
      if (kept.length >= _letters.length) return number;
      kept.add((number: number, name: name, aside: aside));
      return 'щжщ${_letters[kept.length - 1]}';
    }

    if (!text.contains(RegExp(r'\d'))) return ThingNumbers._(text, kept);
    var out = text.replaceAllMapped(_named, (match) {
      final m = match as RegExpMatch;
      final list = m.namedGroup('list')!;
      if (!_several.hasMatch(list) || _dateLike.hasMatch(list)) return m[0]!;
      final named = m.namedGroup('aside') != null;
      if (named && (withName || text.substring(0, m.start).trim().isEmpty)) {
        return word(m[0]!);
      }
      final head = m[0]!.substring(0, m[0]!.length - list.length);
      return '$head${head.endsWith(' ') ? '' : ' '}'
          '${word(list, name: head.trim(), aside: named)}';
    });
    out = out.replaceAllMapped(_bracketed, (m) => word(m[0]!));
    return ThingNumbers._(out, kept);
  }

  static String _tidy(String s) => s
      .replaceAll(RegExp(r'\s*№\s*(?=\s|$)'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(RegExp(r'\s+(?=[,.])'), '')
      .trim();

  static String without(String title, String number) {
    final short = _tidy(title.replaceAll(number, ' '));
    return short.isEmpty ? title : short;
  }

  bool get isEmpty => _kept.isEmpty;

  ({String title, String? aside}) show(String title, {bool split = false}) {
    final aside = <String>[];
    var out = title;
    for (var i = 0; i < _kept.length; i++) {
      final re = RegExp('щжщ${_letters[i]}', caseSensitive: false, unicode: true);
      if (!re.hasMatch(out)) continue;
      if (split && _kept[i].aside) {
        aside.add(_kept[i].number);
        out = out.replaceAll(re, ' ');
      } else {
        out = out.replaceAll(re, _kept[i].number);
      }
    }
    if (aside.isEmpty) {
      if (out == title || out.isEmpty) return (title: out, aside: null);
      return (title: out[0].toUpperCase() + out.substring(1), aside: null);
    }
    final short = _tidy(out);
    if (!short.contains(RegExp(r'\p{L}', unicode: true))) {
      final full = [
        for (final k in _kept)
          if (k.aside) '${k.name} ${k.number}',
      ].join(', ');
      return (title: full[0].toUpperCase() + full.substring(1), aside: null);
    }
    return (title: short, aside: aside.join(', '));
  }
}
