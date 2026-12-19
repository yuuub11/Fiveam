@Tags(['stress'])
library;

import 'dart:convert';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/cloud_kv_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'stress_limits.dart';

/// Cloud settings at scale: the three-way merge of a large value, and many
/// realtime rows racing an account change.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    // CI runs in UTC: a fixed clock.
    LogicalDateHelper.clock = () => DateTime(2026, 12, 3, 12);
  });
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  test('three-way merge of a large settings value keeps both sides', () {
    Map<String, Object?> config() => {
      'zoom': {for (var i = 0; i < 500; i++) 'link_$i': 'https://zoom.us/j/$i'},
      'pairs': {
        for (var i = 0; i < 200; i++)
          'pair_$i': {'name': 'Pair $i', 'room': '$i', 'week': i % 2},
      },
      'ui': {for (var i = 0; i < 50; i++) 'ui_$i': i},
    };
    final base = config();
    final local = jsonDecode(jsonEncode(base)) as Map<String, dynamic>;
    final remote = jsonDecode(jsonEncode(base)) as Map<String, dynamic>;
    final lz = local['zoom'] as Map, rz = remote['zoom'] as Map;
    final lp = local['pairs'] as Map, rp = remote['pairs'] as Map;
    final lu = local['ui'] as Map, ru = remote['ui'] as Map;
    // Local edits 0..99 and deletes 100..149; remote edits 200..299 and
    // deletes 300..349. Both edit link 400 (local wins), and each side
    // adds new keys.
    for (var i = 0; i < 100; i++) {
      lz['link_$i'] = 'local $i';
    }
    for (var i = 100; i < 150; i++) {
      lz.remove('link_$i');
    }
    for (var i = 200; i < 300; i++) {
      rz['link_$i'] = 'remote $i';
    }
    for (var i = 300; i < 350; i++) {
      rz.remove('link_$i');
    }
    lz['link_400'] = 'both local';
    rz['link_400'] = 'both remote';
    lz['new_local'] = 'l';
    rz['new_remote'] = 'r';
    for (var i = 0; i < 50; i++) {
      (lp['pair_$i'] as Map)['room'] = 'L$i';
      (rp['pair_${i + 100}'] as Map)['room'] = 'R$i';
    }
    lp.remove('pair_199');
    rp.remove('pair_198');
    for (var i = 0; i < 25; i++) {
      lu['ui_$i'] = -i;
      ru['ui_${i + 25}'] = 1000 + i;
    }
    lu.remove('ui_0');
    ru.remove('ui_49');

    final sw = Stopwatch()..start();
    final merged = CloudKvService.merge3ForTest(base, local, remote) as Map;
    sw.stop();
    reportTime('three-way merge of 750 settings', sw);

    final z = merged['zoom'] as Map;
    expect(z['link_5'], 'local 5');
    expect(z['link_250'], 'remote 250');
    expect(z.containsKey('link_120'), isFalse);
    expect(z.containsKey('link_320'), isFalse);
    expect(z['link_400'], 'both local');
    expect(z['link_450'], 'https://zoom.us/j/450');
    expect(z['new_local'], 'l');
    expect(z['new_remote'], 'r');
    expect(z.length, 500 - 50 - 50 + 2);
    final p = merged['pairs'] as Map;
    expect((p['pair_3'] as Map)['room'], 'L3');
    expect((p['pair_103'] as Map)['room'], 'R3');
    expect(p.containsKey('pair_199'), isFalse);
    expect(p.containsKey('pair_198'), isFalse);
    final u = merged['ui'] as Map;
    expect(u.containsKey('ui_0'), isFalse);
    expect(u['ui_3'], -3);
    expect(u['ui_30'], 1005);
    expect(u.containsKey('ui_49'), isFalse);
    expect(sw.elapsedMilliseconds, lessThan(StressLimits.cloudMerge3Ms));
  });

  group('account change during 100 realtime rows', () {
    Map row(int hour) => {
      'key': CloudKvService.settingsKey,
      'sync_user_id': 'user-A',
      'updated_at':
          '2030-01-01T00:00:${(hour % 60).toString().padLeft(2, '0')}Z',
      'value': {
        'app': {'day_start_hour': hour},
        'ui': {},
      },
    };

    Future<int?> dayStartHour() async {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(SettingsService.settingsKey);
      if (raw == null) return null;
      return (jsonDecode(raw) as Map)['day_start_hour'] as int?;
    }

    test('rows queued before sign-out are all dropped', () async {
      SharedPreferences.setMockInitialValues({});
      await SettingsService().getSettings();
      final before = await dayStartHour();
      final kv = CloudKvService();
      final pending = [
        for (var i = 0; i < 100; i++)
          kv.applyRowForTest(row(1 + i % 4), user: 'user-A'),
      ];
      await kv.stop();
      await Future.wait(pending);
      expect(await dayStartHour(), before);
    });

    test('rows after the stop never change what was there', () async {
      SharedPreferences.setMockInitialValues({});
      await SettingsService().getSettings();
      final kv = CloudKvService();
      // The first half is applied by account A while it is signed in.
      final first = [
        for (var i = 0; i < 50; i++)
          kv.applyRowForTest(row(1 + i % 4), user: 'user-A'),
      ];
      await first.first;
      // The rest is still queued when the session stops.
      final rest = [
        for (var i = 50; i < 100; i++)
          kv.applyRowForTest(row(10 + i % 4), user: 'user-A'),
      ];
      await kv.stop();
      final atStop = await dayStartHour();
      await Future.wait([...first, ...rest]);
      expect(await dayStartHour(), atStop);
      expect(await dayStartHour(), isNot(inInclusiveRange(10, 13)));
    });
  });
}
