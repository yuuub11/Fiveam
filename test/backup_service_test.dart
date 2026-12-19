import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_tracker_app/data/services/app_data_service.dart';
import 'package:daily_tracker_app/data/services/backup_service.dart';

void main() {
  test('dump keeps app data, drops tokens, sync keys and caches', () async {
    SharedPreferences.setMockInitialValues({
      'app_user_settings_v1': jsonEncode({
        'language': 'uk',
        'google_calendar_access_token': 'secret-a',
        'google_calendar_refresh_token': 'secret-r',
      }),
      'deep_work_sessions_v1': '[{"m":25}]',
      'deep_work_total_xp_v1': 120,
      'subject_tasks_storage_v1': '[]',
      'item_categories_v1': ['Навчання'],
      'ui_text_scale_v1': 1.1,
      'ui_item_colors_v1': true,
      'sync_last_user_id_v1': 'u1',
      'kpi_schedule_cache_v3_6342': '{}',
      'kpi_schedule_cache_v3_6342_fetched_at': 5,
      'sb-abc-auth-token': 'session',
    });
    final p = await SharedPreferences.getInstance();
    final d = BackupService.dump(p);
    expect(d.keys.toSet(), {
      'app_user_settings_v1',
      'deep_work_sessions_v1',
      'deep_work_total_xp_v1',
      'subject_tasks_storage_v1',
      'item_categories_v1',
      'ui_text_scale_v1',
      'ui_item_colors_v1',
    });
    final settings = (d['app_user_settings_v1'] as Map)['v'] as String;
    expect(settings, isNot(contains('secret')));
    expect(settings, contains('"language":"uk"'));
  });

  test('restore writes every type and keeps this device\'s tokens', () async {
    SharedPreferences.setMockInitialValues({});
    final src = await SharedPreferences.getInstance();
    await src.setString('app_user_settings_v1', jsonEncode({'language': 'en'}));
    await src.setInt('deep_work_total_xp_v1', 300);
    await src.setStringList('item_categories_v1', ['A', 'B']);
    await src.setDouble('ui_text_scale_v1', 1.2);
    await src.setBool('ui_item_colors_v1', false);
    final file = jsonDecode(jsonEncode(BackupService.dump(src)))
        as Map<String, dynamic>;

    SharedPreferences.setMockInitialValues({
      'app_user_settings_v1': jsonEncode({
        'language': 'uk',
        'google_calendar_refresh_token': 'device-token',
      }),
      'old_key_v1': 'stale',
      'sync_last_user_id_v1': 'u1',
    });
    final p = await SharedPreferences.getInstance();
    final n = await BackupService.restore(p, file);
    expect(n, 5);
    expect(p.getInt('deep_work_total_xp_v1'), 300);
    expect(p.getStringList('item_categories_v1'), ['A', 'B']);
    expect(p.getDouble('ui_text_scale_v1'), 1.2);
    expect(p.getBool('ui_item_colors_v1'), isFalse);
    expect(p.containsKey('old_key_v1'), isFalse, reason: 'full replace');
    expect(p.getString('sync_last_user_id_v1'), 'u1', reason: 'sync kept');
    final s = jsonDecode(p.getString('app_user_settings_v1')!) as Map;
    expect(s['language'], 'en');
    expect(s['google_calendar_refresh_token'], 'device-token');
  });

  test('a broken backup file changes nothing', () async {
    SharedPreferences.setMockInitialValues({'deep_work_total_xp_v1': 7});
    final ok = await AppDataService().restoreFullBackupJson(jsonEncode({
      'prefs': {'deep_work_total_xp_v1': {'t': 'i', 'v': 99}},
      'habits': ['not a habit'],
    }));
    expect(ok, isFalse);
    final p = await SharedPreferences.getInstance();
    expect(p.getInt('deep_work_total_xp_v1'), 7);
  });
}
