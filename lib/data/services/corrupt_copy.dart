import 'package:shared_preferences/shared_preferences.dart';

import '../db/record_store.dart';

/// Keeps every unreadable copy of a stored value in [RecordStore.texts]
/// (never in SharedPreferences / localStorage), so a user's data can be
/// recovered by hand after a bad write.
Future<void> keepCorruptCopy(
  SharedPreferences prefs,
  String key,
  String raw, {
  String suffix = '_backup',
  int maxCopies = 5,
}) async {
  if (raw.isEmpty) return;
  // Cap corrupt blobs so backups never bloat.
  final stored = raw.length > 200000
      ? '${raw.substring(0, 200000)}...[truncated ${raw.length}]'
      : raw;
  final first = '$key$suffix';
  String nth(int n) => n == 1 ? first : '${first}_$n';

  try {
    final copies = <String>[];
    for (var n = 1; n <= maxCopies; n++) {
      final v = await RecordStore.readText(nth(n));
      if (v == null) break;
      if (v == stored) return; // Already kept.
      copies.add(v);
    }
    if (copies.length < maxCopies) {
      await RecordStore.writeText(nth(copies.length + 1), stored);
      return;
    }
    for (var n = 2; n < maxCopies; n++) {
      await RecordStore.writeText(nth(n), copies[n]);
    }
    await RecordStore.writeText(nth(maxCopies), stored);
  } catch (_) {
    // Storage error must not prevent the caller from continuing.
  }
}
