/// Reading stored JSON lists one record at a time.
library;

/// Turns each map of the JSON list [decoded] into a [T]. A bad record is
/// skipped, not the whole list; [onSkip] gets its error.
List<T> decodeEach<T>(
  Object? decoded,
  T Function(Map<String, dynamic> map) fromMap, {
  void Function(Object error)? onSkip,
}) {
  if (decoded is! List) {
    // Not a list at all: report it, so the caller keeps a backup.
    if (decoded != null) onSkip?.call(FormatException('not a JSON list'));
    return <T>[];
  }
  final out = <T>[];
  for (final e in decoded) {
    try {
      if (e is Map) {
        final m = e is Map<String, dynamic> ? e : Map<String, dynamic>.from(e);
        out.add(fromMap(m));
      } else {
        onSkip?.call(FormatException('not a JSON object: $e'));
      }
    } catch (err) {
      onSkip?.call(err);
    }
  }
  return out;
}
