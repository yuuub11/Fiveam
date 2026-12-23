/// Letters typed as a base letter and a separate mark (some keyboards,
/// macOS, speech to text) become one letter: "и" + "̆" is "й".
String composeLetters(String s) {
  if (!_marks.hasMatch(s)) return s;
  return s.replaceAllMapped(_pair, (m) => _composed[m[0]] ?? m[0]!);
}

final _marks = RegExp('[\u0306\u0308]');
final _pair = RegExp('[иИіІеЕ][\u0306\u0308]');
const _composed = {
  'и\u0306': 'й',
  'И\u0306': 'Й',
  'і\u0308': 'ї',
  'І\u0308': 'Ї',
  'е\u0308': 'ё',
  'Е\u0308': 'Ё',
};

final _apostrophes = RegExp('[\u2019\u02BC\u2018\u0060\u00B4]');

/// Text for a search: any case, any apostrophe, no outer spaces.
String searchKey(String s) =>
    composeLetters(s).toLowerCase().replaceAll(_apostrophes, "'").trim();

const _ukAlphabet = 'абвгґдеєжзиіїйклмнопрстуфхцчшщьюя';

/// Compares by the Ukrainian alphabet, any case. Latin and digits go first.
int compareUk(String a, String b) {
  final x = searchKey(a), y = searchKey(b);
  final n = x.length < y.length ? x.length : y.length;
  for (var i = 0; i < n; i++) {
    if (x[i] == y[i]) continue;
    return _weight(x, i).compareTo(_weight(y, i));
  }
  return x.length.compareTo(y.length);
}

int _weight(String s, int i) {
  final at = _ukAlphabet.indexOf(s[i]);
  return at < 0 ? s.codeUnitAt(i) : 0x410 + at;
}
