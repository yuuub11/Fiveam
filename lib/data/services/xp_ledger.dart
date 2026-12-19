/// Deep Work XP that merges without losing points. Each device adds to its own
/// counter; a merge takes the larger one per device. A reset starts a new
/// epoch, and the newer epoch wins. XP from before the ledger is "legacy".
class XpLedger {
  const XpLedger(this.epoch, this.counters);

  /// Time (ms since epoch) of the last reset; 0 = never reset.
  final int epoch;
  final Map<String, int> counters;

  static const legacyId = 'legacy';

  int get total {
    var sum = 0;
    for (final v in counters.values) {
      if (v > 0) sum += v;
    }
    return sum;
  }

  /// Reads a stored or synced ledger. Without one (older versions), the
  /// plain XP number becomes the legacy counter.
  factory XpLedger.fromJson(Object? json, {int legacyXp = 0}) {
    if (json is Map) {
      final epoch = json['epoch'];
      final raw = json['counters'];
      final counters = <String, int>{};
      if (raw is Map) {
        raw.forEach((k, v) {
          // A number from JSON may come as 5.0 (web, other clients).
          if (v is num && v > 0) counters['$k'] = v.toInt();
        });
      }
      return XpLedger(epoch is num ? epoch.toInt() : 0, counters);
    }
    return XpLedger(0, {if (legacyXp > 0) legacyId: legacyXp});
  }

  Map<String, Object> toJson() => {'epoch': epoch, 'counters': counters};

  XpLedger add(String deviceId, int xp) {
    if (xp <= 0) return this;
    return XpLedger(epoch, {
      ...counters,
      deviceId: (counters[deviceId] ?? 0) + xp,
    });
  }

  static XpLedger reset(int nowMs) => XpLedger(nowMs, const {});

  static XpLedger merge(XpLedger a, XpLedger b) {
    if (a.epoch != b.epoch) return a.epoch > b.epoch ? a : b;
    final out = <String, int>{...a.counters};
    b.counters.forEach((k, v) {
      final mine = out[k] ?? 0;
      if (v > mine) out[k] = v;
    });
    return XpLedger(a.epoch, out);
  }

  @override
  bool operator ==(Object other) =>
      other is XpLedger &&
      other.epoch == epoch &&
      other.counters.length == counters.length &&
      counters.entries.every((e) => other.counters[e.key] == e.value);

  @override
  int get hashCode => Object.hash(epoch, total, counters.length);
}
