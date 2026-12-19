import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/data/services/ui_prefs_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:daily_tracker_app/main.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The plan's task list builds its cards in steps (not hundreds at once),
/// and scrolling down shows the rest.
void main() {
  testWidgets('a long task list grows while scrolling', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.runAsync(() async {
      await HabitsStorageService().init();
      await TasksStorageService().init();
      await UiPrefsService().init();
      final today = LogicalDateHelper.currentLogicalDate();
      for (var i = 0; i < 70; i++) {
        await TasksStorageService().applyRemoteTask(TaskItem(
          id: 'page_$i',
          title: 'Paged task ${i.toString().padLeft(2, '0')}',
          logicalDate: LogicalDateHelper.formatKey(
              LogicalDateHelper.addDays(today, -1 - i)),
          category: '',
          updatedAt: DateTime.now(),
        ));
      }
    });
    t.view.physicalSize = const Size(412, 915) * 2;
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);

    Future<void> frames([int n = 6]) async {
      for (var i = 0; i < n; i++) {
        await t.pump(const Duration(milliseconds: 150));
      }
    }

    await t.pumpWidget(const DailyTrackerApp());
    await frames(8);
    await t.tap(find.text('План').last, warnIfMissed: false);
    await frames();
    await t.tap(find.text('Завдання').last, warnIfMissed: false);
    await frames();

    int built() => find.textContaining('Paged task ').evaluate().length;
    final first = built();
    expect(first, greaterThan(0));
    expect(first, lessThan(70), reason: 'not every card is built at once');

    // Scroll to the end a few times: every task gets built.
    for (var i = 0; i < 30 && built() < 70; i++) {
      await t.drag(find.byType(Scrollable).first, const Offset(0, -3000));
      await frames(3);
    }
    expect(built(), 70);
  });
}
