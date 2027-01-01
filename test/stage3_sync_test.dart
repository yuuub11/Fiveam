import 'dart:convert';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/cloud_kv_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/subject_tasks_service.dart';
import 'package:daily_tracker_app/data/services/sync_port.dart';
import 'package:daily_tracker_app/data/services/ui_prefs_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => LogicalDateHelper.clock = () => DateTime(2026, 11, 11, 12));
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  group('personalization import', () {
    test('a setting reset on the other device is reset here too', () async {
      SharedPreferences.setMockInitialValues({
        'ui_tab_accent_v1_2': 'violet',
        'ui_week_sunday_v1': true,
        UiPrefsService.appIconKey: 'light',
        'ui_field_defaults_v2': true,
      });
      final ui = UiPrefsService();
      await ui.init();
      final n = await ui.importJson(jsonEncode({
        'fiveam_settings': 1,
        'values': {'ui_week_sunday_v1': false},
      }));
      expect(n, 1);
      final p = await SharedPreferences.getInstance();
      expect(p.containsKey('ui_tab_accent_v1_2'), isFalse);
      expect(p.getBool('ui_week_sunday_v1'), isFalse);
      expect(p.getString(UiPrefsService.appIconKey), 'light');
      expect(p.getBool('ui_field_defaults_v2'), isTrue);
    });

    test('a broken import changes nothing', () async {
      SharedPreferences.setMockInitialValues({'ui_week_sunday_v1': true});
      final ui = UiPrefsService();
      await ui.init();
      expect(await ui.importJson('{"not":"fiveam"}'), -1);
      final p = await SharedPreferences.getInstance();
      expect(p.getBool('ui_week_sunday_v1'), isTrue);
    });
  });

  group('cloud settings and account changes', () {
    Map row(String user) => {
          'key': CloudKvService.settingsKey,
          'sync_user_id': user,
          'updated_at': '2030-01-01T00:00:00Z',
          'value': {
            'app': {'day_start_hour': 7},
            'ui': {},
          },
        };

    Future<int?> dayStartHour() async {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(SettingsService.settingsKey);
      if (raw == null) return null;
      return (jsonDecode(raw) as Map)['day_start_hour'] as int?;
    }

    test('a row of another account is not applied', () async {
      SharedPreferences.setMockInitialValues({});
      await SettingsService().getSettings();
      await CloudKvService().applyRowForTest(row('user-A'), user: 'user-B');
      expect(await dayStartHour(), isNot(7));
    });

    test('a row queued before sign-out is dropped', () async {
      SharedPreferences.setMockInitialValues({});
      await SettingsService().getSettings();
      final kv = CloudKvService();
      final before = kv.epochForTest;
      final pending = kv.applyRowForTest(row('user-A'), user: 'user-A');
      await kv.stop();
      await pending;
      expect(kv.epochForTest, greaterThan(before));
      expect(await dayStartHour(), isNot(7));
    });

    test('a row of the signed-in account is applied', () async {
      SharedPreferences.setMockInitialValues({});
      await SettingsService().getSettings();
      await CloudKvService().applyRowForTest(row('user-A'), user: 'user-A');
      expect(await dayStartHour(), 7);
    });
  });

  test('only a KPI task that was deleted gets a new change time', () async {
    SharedPreferences.setMockInitialValues({});
    final old = DateTime(2020);
    await SubjectTasksService().saveTasks([
      for (final id in ['kept', 'gone'])
        SubjectTask(
            id: id, subjectName: 'Math', title: id,
            dueDate: DateTime(2026, 11, 20),
            status: SubjectTaskStatus.notStarted,
            createdAt: DateTime(2026, 11, 1), updatedAt: old),
    ]);
    await SyncPort.instance.deleteSubjectTask('gone');
    await SubjectTasksService().reviveDeleted();
    final byId = {
      for (final t in await SubjectTasksService().getAllTasks()) t.id: t,
    };
    expect(byId['gone']!.updatedAt.isAfter(old), isTrue);
    expect(byId['kept']!.updatedAt, old);
  });
}
