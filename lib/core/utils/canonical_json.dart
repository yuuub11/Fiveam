/// A JSON value with sorted map keys: equal data then gives equal text,
/// whatever key order the server sent.
Object? canonicalJson(Object? v) {
  if (v is Map) {
    // Keys of any type (an int key would not be found again by its text).
    final byText = {for (final e in v.entries) e.key.toString(): e.value};
    final keys = byText.keys.toList()..sort();
    return {for (final k in keys) k: canonicalJson(byText[k])};
  }
  if (v is List) return v.map(canonicalJson).toList();
  return v;
}
