import 'dart:convert';

import 'canonical_json.dart';

/// FNV-1a over the UTF-8 bytes: the same number on every platform and SDK
/// version (String.hashCode is not promised to stay the same).
int stableHash32(String s) {
  var h = 0x811c9dc5;
  for (final b in utf8.encode(s)) {
    h = fnvMul((h ^ b) & 0xFFFFFFFF);
  }
  return h;
}

/// h * 16777619 (FNV prime) mod 2^32, in two parts: the plain product passes
/// 2^53 and is not exact on the web.
int fnvMul(int h) => (((h << 24) & 0xFFFFFFFF) + h * 403) & 0xFFFFFFFF;

/// Alarm id ranges, wide so that two items rarely share an id:
/// plan items              10 000 000 – 1 009 999 999
/// plan task deadlines  1 100 000 000 – 1 399 999 999
/// KPI task deadlines   1 400 000 000 – 1 699 999 999
/// habits               1 700 000 000 – 1 999 999 999
/// goals                      890 001, 890 002 (fixed)
const int slotAlarmIdBase = 10000000;
const int slotAlarmIdSpan = 1000000000;

/// Alarm id of a plan item.
int slotAlarmId(String slotId) =>
    slotAlarmIdBase + stableHash32(slotId) % slotAlarmIdSpan;

/// True for an alarm id of the old plan-item range (1..799999), stored in
/// plan items made before the wide ranges.
bool isLegacySlotAlarmId(int id) => id >= 1 && id < 800000;

/// An id for a stored record that has none (very old data): the same on
/// every load and every device, so the record is not seen as a new one
/// each time (sync would copy it again and again).
String stableIdFor(String prefix, Map<String, dynamic> map) =>
    '$prefix${stableHash32(jsonEncode(canonicalJson(map))).toRadixString(16)}';
