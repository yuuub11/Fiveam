import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_tracker_app/data/services/cloud_kv_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('sessions from both devices are merged by id, newest first', () {
    final local = {
      'sessions': [
        {'id': 'a', 'endedAt': '2026-11-10T10:00:00'},
        {'id': 'b', 'endedAt': '2026-11-12T10:00:00'},
      ],
      'xp': 300,
    };
    final remote = {
      'sessions': [
        {'id': 'b', 'endedAt': '2026-11-12T10:00:00'},
        {'id': 'c', 'endedAt': '2026-11-14T10:00:00'},
      ],
      'xp': 500,
    };
    final merged = CloudKvService.mergeDeepWork(local, remote, true);
    final ids = (merged['sessions'] as List).map((s) => s['id']).toList();
    expect(ids, ['c', 'b', 'a']);
    expect(merged['xp'], 500);
  });

  test('XP of the newer side wins; broken data gives an empty list', () {
    final merged = CloudKvService.mergeDeepWork(
        {'sessions': 'bad', 'xp': 120}, {'xp': 'bad'}, false);
    expect(merged['sessions'], isEmpty);
    expect(merged['xp'], 120);
  });

  test('settings that did not reach the cloud wait for the next try', () async {
    SharedPreferences.setMockInitialValues({});
    await CloudKvService().pushSettings();
    final p = await SharedPreferences.getInstance();
    expect(p.getBool('cloud_kv_dirty_v1_settings'), isTrue);
  });

  test('secrets are never in the synced settings', () {
    for (final k in CloudKvService.sharedSettingKeys) {
      expect(k.contains('key') || k.contains('token') || k.contains('path'),
          isFalse,
          reason: k);
    }
  });
}
