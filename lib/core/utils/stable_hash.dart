import 'dart:convert';

import 'canonical_json.dart';

int stableHash32(String s) {
  var h = 0x811c9dc5;
  for (final b in utf8.encode(s)) {
    h = fnvMul((h ^ b) & 0xFFFFFFFF);
  }
  return h;
}

int fnvMul(int h) => (((h << 24) & 0xFFFFFFFF) + h * 403) & 0xFFFFFFFF;

const int slotAlarmIdBase = 10000000;
const int slotAlarmIdSpan = 1000000000;

int slotAlarmId(String slotId) =>
    slotAlarmIdBase + stableHash32(slotId) % slotAlarmIdSpan;

bool isLegacySlotAlarmId(int id) => id >= 1 && id < 800000;

String stableIdFor(String prefix, Map<String, dynamic> map) =>
    '$prefix${stableHash32(jsonEncode(canonicalJson(map))).toRadixString(16)}';
