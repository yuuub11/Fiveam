import 'dart:async';
import 'dart:convert';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/core/utils/server_clock.dart';
import 'package:daily_tracker_app/data/services/backup_service.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/month_stats.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/sync_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/data/services/ui_prefs_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:daily_tracker_app/main.dart';
import 'package:daily_tracker_app/presentation/widgets/date_picker_sheet.dart';
import 'package:daily_tracker_app/presentation/widgets/df_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  group('done tasks of the month', () {
    final tasks = TasksStorageService();
    int done(int month) =>
        MonthStats.compute(DateTime(2026, month)).tasksDone;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      LogicalDateHelper.clock = () => DateTime(2026, 12, 10, 12);
      await tasks.clearAll();
      await tasks.applyRemoteTasks([
        for (final id in ['a', 'b', 'c'])
          TaskItem(
            id: id,
            title: id,
            logicalDate: '2026-12-10',
            updatedAt: DateTime(2026, 12, 10),
          ),
      ]);
      await tasks.toggleTask('a');
      await tasks.toggleTask('b');
    });

    test('stay counted after 05:00 and a restart', () async {
      LogicalDateHelper.clock = () => DateTime(2026, 12, 11, 4, 59, 59);
      await tasks.startNewDay();
      expect(done(12), 2);

      LogicalDateHelper.clock = () => DateTime(2026, 12, 11, 5);
      await tasks.startNewDay();
      expect(tasks.allTasks.map((t) => t.id), ['c']);
      expect(done(12), 2);

      await tasks.toggleTask('c');
      expect(done(12), 3);
      await tasks.toggleTask('c');
      expect(done(12), 2);

      final p = await SharedPreferences.getInstance();
      expect(jsonDecode(p.getString(TasksStorageService.doneCountsKey)!),
          {'2026-12': 2});
      LogicalDateHelper.clock = () => DateTime(2027, 1, 5, 12);
      await tasks.startNewDay();
      expect((done(12), done(11)), (2, 0));
    });

    test('a full reset clears them', () async {
      LogicalDateHelper.clock = () => DateTime(2026, 12, 11, 5);
      await tasks.startNewDay();
      await tasks.clearAll();
      expect(done(12), 0);
    });
  });

  test('more than 1000 waiting habit days go up in parts', () async {
    SharedPreferences.setMockInitialValues({});
    await HabitsStorageService().init(replace: true);
    final sizes = <int>[];
    final client = SupabaseClient(
      'https://example.supabase.co',
      'anon-key',
      httpClient: MockClient((req) async {
        var body = '[]';
        if (req.url.path.endsWith('/rpc/study_os_set_habit_days')) {
          final n = (jsonDecode(req.body)['p_ops'] as List).length;
          sizes.add(n);
          if (n > 1000) return http.Response('{"code":"22023"}', 400, request: req);
          body = '$n';
        }
        return http.Response(body, 200,
            headers: {'content-type': 'application/json'}, request: req);
      }),
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    final sync = SyncService()..useClientForTest(client, 'user-1');
    for (var i = 0; i < 1200; i++) {
      final day = LogicalDateHelper.addDays(DateTime(2023), i);
      sync.dayOpsForTest['h|${LogicalDateHelper.formatKey(day)}'] = i.isEven;
    }
    await sync.syncAll();
    expect(sizes, [500, 500, 200]);
    expect(sync.dayOpsForTest, isEmpty);
    sync.useClientForTest(null, '');
  });

  test('a row deleted while it waits in the live batch does not return',
      () async {
    SharedPreferences.setMockInitialValues({});
    LogicalDateHelper.clock = () => DateTime(2026, 12, 10, 12);
    final sync = SyncService()
      ..useClientForTest(null, '')
      ..onRemoteRowForTest('task', {
        'id': 'gone',
        'sync_user_id': '',
        'data': {
          'id': 'gone',
          'title': 'gone',
          'logical_date': '2026-12-10',
          'updated_at': '2026-12-10T10:00:00.000Z',
        },
      });
    await sync.deleteTask('gone');
    await sync.flushRemoteRowsForTest();
    expect(TasksStorageService().allTasks.where((t) => t.id == 'gone'), isEmpty);
  });

  test('the clock offset of this device is not in a backup', () {
    expect(BackupService.isBackedUpKey(ServerClock.prefsKey), isFalse);
  });

  testWidgets('the menu fits at the largest text size', (t) async {
    LogicalDateHelper.clock = () => DateTime(2026, 12, 7, 12);
    SharedPreferences.setMockInitialValues({
      SettingsService.settingsKey: jsonEncode({'language': 'uk'}),
    });
    SettingsService().forgetCache();
    await t.runAsync(() => SettingsService().getSettings());
    await UiPrefsService().init();
    t.view.physicalSize = const Size(320, 568) * 2;
    t.view.devicePixelRatio = 2;
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearAllTestValues);
    await t.pumpWidget(const DailyTrackerApp());
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 150));
    }
    expect(t.takeException(), isNull);
  });

  Widget host(Widget child) => MaterialApp(home: Scaffold(body: child));

  testWidgets('a switch row is read with its name', (t) async {
    final semantics = t.ensureSemantics();
    var on = true;
    await t.pumpWidget(host(StatefulBuilder(
      builder: (_, set) => Column(children: [
        DfFormRow(
          onTap: () => set(() => on = !on),
          trailing: DfSwitch(value: on, onChanged: (v) => set(() => on = v)),
          child: const Text('Reminder'),
        ),
        DfRow(
          onTap: () => set(() => on = !on),
          body: const Text('Plan'),
          trailing: DfSwitch(value: on, onChanged: (v) => set(() => on = v)),
        ),
      ]),
    )));
    for (final name in ['Reminder', 'Plan']) {
      final before = on;
      final node = t.getSemantics(find.text(name));
      expect(node.label, name);
      expect(node, isSemantics(hasToggledState: true));
      t.semantics.tap(find.semantics.byLabel(name));
      await t.pumpAndSettle();
      expect(on, !before, reason: name);
    }
    await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
    semantics.dispose();
  });

  testWidgets('day numbers of the date picker are whole with large text',
      (t) async {
    t.view.physicalSize = const Size(360, 800) * 2;
    t.view.devicePixelRatio = 2;
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearAllTestValues);
    late BuildContext ctx;
    await t.pumpWidget(host(Builder(builder: (c) {
      ctx = c;
      return const SizedBox();
    })));
    unawaited(pickDateSheet(ctx,
        initialDate: DateTime(2026, 12, 7),
        firstDate: DateTime(2026),
        lastDate: DateTime(2027)));
    await t.pumpAndSettle();
    final day = find.text('28');
    final scaler = MediaQuery.textScalerOf(t.element(day));
    expect(scaler.scale(10), lessThanOrEqualTo(13));
  });
}
