Object? canonicalJson(Object? v) {
  if (v is Map) {
    final byText = {for (final e in v.entries) e.key.toString(): e.value};
    final keys = byText.keys.toList()..sort();
    return {for (final k in keys) k: canonicalJson(byText[k])};
  }
  if (v is List) return v.map(canonicalJson).toList();
  return v;
}
