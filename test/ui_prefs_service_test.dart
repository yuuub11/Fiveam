import 'package:daily_tracker_app/data/services/ui_prefs_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('defaults: swipe everywhere, goals shown, all notifications on',
      () async {
    SharedPreferences.setMockInitialValues({});
    final ui = UiPrefsService();
    await ui.init();
    for (final s in CompleteSection.values) {
      expect(ui.modeFor(s), CompleteMode.swipe);
    }
    expect(ui.showWeeklyGoal && ui.showMonthlyGoal, isTrue);
    for (final k in NotifyKind.values) {
      expect(ui.notifies(k), isTrue);
    }
  });

  test('presets override the custom choice; custom keeps per-list modes',
      () async {
    SharedPreferences.setMockInitialValues({});
    final ui = UiPrefsService();
    await ui.init();
    await ui.setCustomMode(CompleteSection.plan, CompleteMode.tap);

    await ui.setPreset('swipe');
    expect(ui.modeFor(CompleteSection.plan), CompleteMode.swipe);
    await ui.setPreset('tap');
    expect(ui.modeFor(CompleteSection.habits), CompleteMode.tap);
    await ui.setPreset('custom');
    expect(ui.modeFor(CompleteSection.plan), CompleteMode.tap);
    expect(ui.modeFor(CompleteSection.habits), CompleteMode.swipe);
  });

  test('choices survive a restart', () async {
    SharedPreferences.setMockInitialValues({});
    final ui = UiPrefsService();
    await ui.init();
    await ui.setPreset('custom');
    await ui.setCustomMode(CompleteSection.kpiTasks, CompleteMode.tap);
    await ui.setShowMonthlyGoal(false);
    await ui.setNotify(NotifyKind.weeklyGoal, false);

    await ui.init(); // reads the saved values again
    expect(ui.preset, 'custom');
    expect(ui.modeFor(CompleteSection.kpiTasks), CompleteMode.tap);
    expect(ui.showMonthlyGoal, isFalse);
    expect(ui.showWeeklyGoal, isTrue);
    expect(ui.notifies(NotifyKind.weeklyGoal), isFalse);
    expect(ui.notifies(NotifyKind.monthlyGoal), isTrue);
  });

  test('quiet window crosses midnight', () {
    const from = 23 * 60, to = 7 * 60;
    expect(UiPrefsService.inQuietWindow(23 * 60 + 30, from, to), isTrue);
    expect(UiPrefsService.inQuietWindow(3 * 60, from, to), isTrue);
    expect(UiPrefsService.inQuietWindow(7 * 60, from, to), isFalse);
    expect(UiPrefsService.inQuietWindow(12 * 60, from, to), isFalse);
    expect(UiPrefsService.inQuietWindow(12 * 60, 9 * 60, 9 * 60), isFalse);
  });

  test('week start moves calendar columns', () async {
    SharedPreferences.setMockInitialValues({});
    final ui = UiPrefsService();
    await ui.init();
    final nov2026 = DateTime(2026, 11, 1); // a Sunday
    expect(ui.weekLead(nov2026), 6);
    expect(ui.weekOrder.first, 0);
    await ui.setWeekStartsSunday(true);
    expect(ui.weekLead(nov2026), 0);
    expect(ui.weekLead(DateTime(2026, 12, 1)), 2); // a Tuesday
    expect(ui.weekOrder.first, 6);
  });

  test('tab order, hidden tabs and Plan always visible', () async {
    SharedPreferences.setMockInitialValues({});
    final ui = UiPrefsService();
    await ui.init();
    await ui.setTabOrder([2, 0, 1, 3, 4]);
    await ui.setTabHidden(3, true);
    await ui.setTabHidden(0, true); // ignored
    expect(ui.visibleTabs, [2, 0, 1, 4]);
    await ui.init();
    expect(ui.visibleTabs, [2, 0, 1, 4]);
  });

  test('export and import round trip; bad text is rejected', () async {
    SharedPreferences.setMockInitialValues({});
    final ui = UiPrefsService();
    await ui.init();
    await ui.setDefaultDuration(45);
    await ui.setTaskSort('priority');
    await ui.setAnalyticsHidden('heatmap', true);
    final json = ui.exportJson();

    await ui.setDefaultDuration(90);
    await ui.setTaskSort('created');
    await ui.setAnalyticsHidden('heatmap', false);
    expect(await ui.importJson(json), greaterThan(0));
    expect(ui.defaultDuration, 45);
    expect(ui.taskSort, 'priority');
    expect(ui.visibleCards.contains('heatmap'), isFalse);
    expect(await ui.importJson('not json'), -1);
    expect(await ui.importJson('{"values":{}}'), -1);
  });

  test('short date follows the format choice', () async {
    final d = DateTime(2026, 11, 5);
    expect(formatShortDate(d, numeric: true), '05.11');
    expect(formatShortDate(d, numeric: false), contains('5'));
  });
}
