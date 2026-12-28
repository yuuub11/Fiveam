import 'dart:convert';

import '../../core/utils/canonical_json.dart';
import '../../core/utils/stable_hash.dart' show fnvMul;

class SyncCodec {
  SyncCodec._();

  static const cursorOverlap = Duration(seconds: 30);

  static int hashOf(Map<String, dynamic> data) => hashOfText(canonicalText(data));

  static String canonicalText(Map<String, dynamic> data) =>
      jsonEncode(canonicalJson(data));

  static int hashOfText(String text) {
    var h = 0x811c9dc5;
    for (final c in text.codeUnits) {
      h = fnvMul((h ^ c) & 0xffffffff);
    }
    return h;
  }

  static String? cursorFor(DateTime? newest, DateTime askedAtUtc) {
    if (newest == null) return null;
    final n = newest.toUtc();
    final capped = n.isAfter(askedAtUtc) ? askedAtUtc : n;
    return capped.subtract(cursorOverlap).toIso8601String();
  }

  static Map<String, dynamic> dataOf(Object? raw) => raw is Map
      ? Map<String, dynamic>.from(raw)
      : jsonDecode(raw.toString()) as Map<String, dynamic>;

  static (String, int, String) yearOf(Map<String, dynamic> m) => (
        '${m['habit_id'] ?? ''}',
        (m['year'] as num).toInt(),
        '${m['bits'] ?? ''}',
      );

  static String? quotaReason(Map<String, dynamic>? s) {
    if (s == null) return null;
    num n(String k) => s[k] is num ? s[k] as num : 0;
    if (s['blocked'] == true) return 'blocked';
    if (n('limit') > 0 && n('bytes') >= n('limit') * 0.98) return 'full';
    if (n('day_limit') > 0 && n('day_bytes') >= n('day_limit') * 0.98) {
      return 'day';
    }
    if (s['db_full'] == true) return 'server';
    return null;
  }
}
