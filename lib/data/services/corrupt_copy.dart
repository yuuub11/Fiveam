import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../db/record_store.dart';

/// Keeps every unreadable copy of a stored value in [RecordStore.texts]
/// (never in SharedPreferences / localStorage), so a user's data can be
/// recovered by hand after a bad write. Returns true if kept (or already
/// present), false if storing failed.
Future<bool> keepCorruptCopy(
  SharedPreferences prefs,
  String key,
  String raw, {
  String suffix = '_backup',
  int maxCopies = 5,
  Future<String?> Function(String key)? readText,
  Future<void> Function(String key, String value)? writeText,
}) async {
  if (raw.isEmpty) return true;
  // Cap corrupt blobs so backups never bloat.
  final stored = raw.length > 200000
      ? '${raw.substring(0, 200000)}...[truncated ${raw.length}]'
      : raw;
  final first = '$key$suffix';
  String nth(int n) => n == 1 ? first : '${first}_$n';
  final read = readText ?? RecordStore.readText;
  final write = writeText ?? RecordStore.writeText;

  try {
    final copies = <String>[];
    for (var n = 1; n <= maxCopies; n++) {
      final v = await read(nth(n));
      if (v == null) break;
      if (v == stored) return true; // Already kept.
      copies.add(v);
    }
    if (copies.length < maxCopies) {
      await write(nth(copies.length + 1), stored);
      return true;
    }
    for (var n = 2; n < maxCopies; n++) {
      await write(nth(n), copies[n]);
    }
    await write(nth(maxCopies), stored);
    return true;
  } catch (_) {
    // Storage error must not prevent the caller from continuing.
    return false;
  }
}

/// When each kept copy was first seen: {"key": ms}.
const corruptSeenKey = 'corrupt_copies_seen_v1';

final _copyKey = RegExp(r'_backup(_\d+)?$');

/// Removes unreadable copies older than [keep]: by then nobody repairs them.
Future<void> pruneCorruptCopies({
  DateTime? now,
  Duration keep = const Duration(days: 180),
}) async {
  final p = await SharedPreferences.getInstance();
  final t = (now ?? DateTime.now()).millisecondsSinceEpoch;
  Map<String, dynamic> seen;
  try {
    seen = Map<String, dynamic>.from(
        jsonDecode(p.getString(corruptSeenKey) ?? '{}') as Map);
  } catch (_) {
    seen = {};
  }
  final still = <String, int>{};
  await RecordStore.removeTexts((k) {
    if (!_copyKey.hasMatch(k)) return false;
    final at = seen[k] is int ? seen[k] as int : t;
    if (t - at > keep.inMilliseconds) return true;
    still[k] = at;
    return false;
  });
  still.isEmpty
      ? await p.remove(corruptSeenKey)
      : await p.setString(corruptSeenKey, jsonEncode(still));
}
