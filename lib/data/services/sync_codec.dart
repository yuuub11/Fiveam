import 'dart:convert';

import '../../core/utils/canonical_json.dart';
import '../../core/utils/stable_hash.dart' show fnvMul;

/// Pure helpers of cloud sync: record fingerprints, pull cursors, cloud
/// rows, quota status. No state, no network: each is tested on its own.
class SyncCodec {
  SyncCodec._();

  /// Pulls start this much before the newest row seen: a row written
  /// during the last pull with an older stamp is not missed.
  static const cursorOverlap = Duration(seconds: 30);

  /// FNV-1a fingerprint of a record (keys sorted, so order does not count).
  static int hashOf(Map<String, dynamic> data) => hashOfText(canonicalText(data));

  /// The canonical JSON text of a record: what [hashOf] fingerprints. Encode
  /// once, then pass it to [hashOfText] and the echo guard (a push used to
  /// encode each record about five times).
  static String canonicalText(Map<String, dynamic> data) =>
      jsonEncode(canonicalJson(data));

  /// [hashOf] of a record whose [canonicalText] is already known.
  static int hashOfText(String text) {
    var h = 0x811c9dc5;
    for (final c in text.codeUnits) {
      h = fnvMul((h ^ c) & 0xffffffff);
    }
    return h;
  }

  /// The next pull cursor: the newest row's time (never later than the
  /// moment of the request, a server clock can run ahead), minus
  /// [cursorOverlap]. Null when nothing came.
  static String? cursorFor(DateTime? newest, DateTime askedAtUtc) {
    if (newest == null) return null;
    final n = newest.toUtc();
    final capped = n.isAfter(askedAtUtc) ? askedAtUtc : n;
    return capped.subtract(cursorOverlap).toIso8601String();
  }

  /// The `data` column of a cloud row: a map, or JSON text of one.
  static Map<String, dynamic> dataOf(Object? raw) => raw is Map
      ? Map<String, dynamic>.from(raw)
      : jsonDecode(raw.toString()) as Map<String, dynamic>;

  /// Habit id, year and bits of a habit-year row.
  static (String, int, String) yearOf(Map<String, dynamic> m) => (
        '${m['habit_id'] ?? ''}',
        (m['year'] as num).toInt(),
        '${m['bits'] ?? ''}',
      );

  /// Why the cloud does not take new data, for a study_os_quota_status()
  /// answer: 'blocked', 'full' (the account limit), 'day' (the daily limit), 'server'
  /// (the database is nearly full) or null.
  static String? quotaReason(Map<String, dynamic>? s) {
    if (s == null) return null;
    num n(String k) => s[k] is num ? s[k] as num : 0;
    if (s['blocked'] == true) return 'blocked';
    // Close to the limit counts: the next record would not fit.
    if (n('limit') > 0 && n('bytes') >= n('limit') * 0.98) return 'full';
    if (n('day_limit') > 0 && n('day_bytes') >= n('day_limit') * 0.98) {
      return 'day';
    }
    if (s['db_full'] == true) return 'server';
    return null;
  }
}
