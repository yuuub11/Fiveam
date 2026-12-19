import 'package:daily_tracker_app/data/services/xp_ledger.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('XpLedger', () {
    test('XP earned on two devices before sync is kept on both', () {
      final base = XpLedger.fromJson(null, legacyXp: 500);
      final phone = base.add('phone', 100);
      final pc = base.add('pc', 250);
      final a = XpLedger.merge(phone, pc);
      final b = XpLedger.merge(pc, phone);
      expect(a.total, 850);
      expect(b.total, 850);
      expect(a, b);
    });

    test('merging the same copy again changes nothing', () {
      final l = XpLedger.fromJson(null, legacyXp: 40).add('phone', 10);
      expect(XpLedger.merge(l, l), l);
      expect(XpLedger.merge(l, XpLedger.merge(l, l)).total, 50);
    });

    test('old XP is not counted twice when both devices had it', () {
      final phone = XpLedger.fromJson(null, legacyXp: 500);
      final pc = XpLedger.fromJson(null, legacyXp: 500);
      expect(XpLedger.merge(phone, pc).total, 500);
    });

    test('an old app version that earned more raises the legacy counter', () {
      final newApp = XpLedger.fromJson(null, legacyXp: 500).add('pc', 100);
      final oldApp = XpLedger.fromJson(null, legacyXp: 600);
      expect(XpLedger.merge(newApp, oldApp).total, 700);
    });

    test('the newest reset wins over older counters', () {
      final before = XpLedger.fromJson(null, legacyXp: 900).add('pc', 50);
      final reset = XpLedger.reset(1000).add('phone', 20);
      expect(XpLedger.merge(before, reset).total, 20);
      expect(XpLedger.merge(reset, before).total, 20);
      final newerReset = XpLedger.reset(2000);
      expect(XpLedger.merge(reset, newerReset).total, 0);
    });

    test('json round trip and bad data', () {
      final l = XpLedger.reset(5).add('a', 3).add('a', 4).add('b', 1);
      final back = XpLedger.fromJson(l.toJson());
      expect(back, l);
      expect(back.total, 8);
      final bad = XpLedger.fromJson({
        'epoch': 'x',
        'counters': {'a': -5, 'b': 'y', 'c': 2},
      });
      expect(bad.epoch, 0);
      expect(bad.total, 2);
      expect(l.add('a', 0), l);
    });
  });
}
