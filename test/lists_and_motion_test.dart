import 'package:daily_tracker_app/core/theme/app_theme.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/subject_tasks_service.dart';
import 'package:daily_tracker_app/data/services/ui_prefs_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:daily_tracker_app/presentation/screens/tasks_screen.dart';
import 'package:daily_tracker_app/presentation/widgets/df_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Widget still(Widget child) => MaterialApp(
        theme: AppTheme.darkTheme,
        home: MediaQuery(
          data: const MediaQueryData(
              size: Size(412, 915), disableAnimations: true),
          child: Scaffold(body: child),
        ),
      );

  testWidgets('many KPI tasks are built page by page', (t) async {
    SharedPreferences.setMockInitialValues({});
    await SettingsService().getSettings();
    await UiPrefsService().init();
    await SubjectTasksService().init();
    await SubjectTasksService().saveTasks([
      for (var i = 0; i < 70; i++)
        SubjectTask(
          id: 'lab_$i',
          subjectName: 'Math',
          title: 'Lab ${'$i'.padLeft(2, '0')}',
          dueDate: DateTime(2030, 1, 1 + i),
          createdAt: DateTime(2026),
        ),
    ]);
    t.view.physicalSize = const Size(412, 915) * 2;
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
        theme: AppTheme.darkTheme,
        home: TasksScreen(onOpenVoice: () {}, onOpenSettings: ([_]) {})));
    await t.pumpAndSettle();

    int built() => find.textContaining('Lab ').evaluate().length;
    expect(built(), 20);
    for (var i = 0; i < 20 && built() < 70; i++) {
      await t.drag(find.byType(SingleChildScrollView).first,
          const Offset(0, -3000));
      await t.pumpAndSettle();
    }
    expect(built(), 70);
  });

  testWidgets('without motion content, dialogs and swipes are instant',
      (t) async {
    var done = false;
    await t.pumpWidget(still(Builder(
      builder: (c) => Column(children: [
        const DfEnter(index: 6, child: Text('entered')),
        DfPressable(
          onTap: () => showAppDialog<void>(
              context: c, builder: (_) => const DfDialog(title: 'Hello')),
          child: const Text('open'),
        ),
        DfSwipeDone(
          itemKey: const ValueKey('row'),
          enabled: true,
          onDone: () => done = true,
          child: const SizedBox(height: 60, child: Text('row')),
        ),
      ]),
    )));
    double opacityOf(String text) => t
        .widget<FadeTransition>(find
            .ancestor(
                of: find.text(text), matching: find.byType(FadeTransition))
            .first)
        .opacity
        .value;
    expect(opacityOf('entered'), 1);

    await t.drag(find.text('row'), const Offset(380, 0));
    await t.pump();
    await t.pump();
    expect(done, isTrue);

    await t.tap(find.text('open'));
    await t.pump();
    await t.pump();
    expect(opacityOf('Hello'), 1);
  });

  testWidgets('a screen reader hears which option is selected', (t) async {
    final handle = t.ensureSemantics();
    await t.pumpWidget(still(Column(children: [
      DfSegmented<int>(
        value: 1,
        onChanged: (_) {},
        items: const [DfSeg(0, 'Day'), DfSeg(1, 'Week')],
      ),
      DfChip(label: 'Five', selected: true, onTap: () {}),
      DfChip(label: 'Ten', onTap: () {}),
    ])));
    for (final (label, on) in [
      ('Day', false),
      ('Week', true),
      ('Five', true),
      ('Ten', false),
    ]) {
      expect(t.getSemantics(find.text(label)),
          isSemantics(label: label, isButton: true, isSelected: on));
    }
    handle.dispose();
  });
}
