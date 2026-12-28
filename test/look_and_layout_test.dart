import 'dart:ui' as ui;

import 'package:daily_tracker_app/core/localization/app_strings.dart';
import 'package:daily_tracker_app/core/theme/app_theme.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/feedback_service.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/data/services/ui_prefs_service.dart';
import 'package:daily_tracker_app/presentation/screens/habits_screen.dart';
import 'package:daily_tracker_app/presentation/screens/kpi_hub_screen.dart';
import 'package:daily_tracker_app/presentation/screens/schedule_screen.dart';
import 'package:daily_tracker_app/presentation/screens/settings_screen.dart';
import 'package:daily_tracker_app/presentation/screens/tasks_screen.dart';
import 'package:daily_tracker_app/presentation/widgets/df_ui.dart';
import 'package:daily_tracker_app/presentation/widgets/plan_calendar.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

double contrast(Color a, Color b) {
  final x = a.computeLuminance() + 0.05, y = b.computeLuminance() + 0.05;
  return x > y ? x / y : y / x;
}

void window(WidgetTester t, Size size, {double text = 1}) {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  t.platformDispatcher.textScaleFactorTestValue = text;
  addTearDown(t.view.reset);
  addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
}

Future<void> frames(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.pump(const Duration(milliseconds: 150));
  }
}

class _AndroidScaler extends TextScaler {
  const _AndroidScaler();

  @override
  double scale(double size) => size <= 20 ? size * 1.9 : size + 10;

  @override
  double get textScaleFactor => 1.9;
}

void main() {
  setUp(() async {
    LogicalDateHelper.clock = () => DateTime(2026, 12, 7, 12);
    SharedPreferences.setMockInitialValues({});
    SettingsService().forgetCache();
    await SettingsService().getSettings();
    await HabitsStorageService().clearAllHabitsData();
    await TasksStorageService().clearAll();
    await UiPrefsService().init();
  });
  tearDown(() {
    LogicalDateHelper.clock = DateTime.now;
    AppTheme.applySettings(palette: 'graphite', accent: 'auto');
  });

  Widget kpi() => MaterialApp(
        home: KpiHubScreen(onOpenSettings: ([_]) {}, onOpenVoice: () {}),
      );

  testWidgets('a time stays on one line at any text size', (t) async {
    for (final scale in [1.0, 1.2, 1.5, 2.0]) {
      window(t, const Size(375, 812), text: scale);
      await t.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: Row(children: [DfTimeCol(start: '18:00', end: '19:30')]),
        ),
      ));
      for (final time in ['18:00', '19:30']) {
        final p = t.renderObject<RenderParagraph>(find.text(time));
        final lines = p
            .getBoxesForSelection(
                const TextSelection(baseOffset: 0, extentOffset: 5))
            .map((b) => b.top)
            .toSet();
        expect(lines, hasLength(1), reason: '$time at $scale');
      }
    }
  });

  testWidgets('the time fits when the system enlarges small text more',
      (t) async {
    window(t, const Size(375, 812));
    await t.pumpWidget(const MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(
            size: Size(375, 812), textScaler: _AndroidScaler()),
        child: Row(children: [DfTimeCol(start: '18:00', end: '19:30')]),
      ),
    ));
    expect(t.getSize(find.byType(DfTimeCol)).width, closeTo(46 * 1.9, 0.01));
  });

  testWidgets('the KPI header keeps its place between the two tabs',
      (t) async {
    for (final width in [320.0, 375.0, 812.0]) {
      window(t, Size(width, 700));
      await t.pumpWidget(kpi());
      await frames(t);
      final pane = find.byType(IndexedStack).first;
      final classes = t.getTopLeft(pane).dy;
      await t.tap(find.text(tr('Задачі', 'Tasks')).first);
      await frames(t);
      expect(t.getTopLeft(pane).dy, classes, reason: '$width');
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a wide window shows classes and tasks side by side',
      (t) async {
    window(t, const Size(1280, 800));
    await t.pumpWidget(kpi());
    await frames(t);
    final classes = t.getRect(find.byType(ScheduleScreen));
    final tasks = t.getRect(find.byType(TasksScreen));
    expect(classes.right, lessThan(tasks.left));
    expect(classes.top, tasks.top);
    expect(classes.width, tasks.width);
    expect(t.takeException(), isNull);
    window(t, const Size(375, 812));
    await frames(t);
    expect(find.byType(TasksScreen), findsNothing);
    expect(find.byType(ScheduleScreen), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the month button is visible in every palette', (t) async {
    window(t, const Size(400, 800));
    for (final palette in AppTheme.palettes) {
      AppTheme.applySettings(palette: palette.id, accent: 'auto');
      await t.pumpWidget(MaterialApp(
        key: ValueKey(palette.id),
        home: const Scaffold(body: Center(child: PlanCalendarButton())),
      ));
      final box = t
          .widgetList<Container>(find.descendant(
              of: find.byType(PlanCalendarButton),
              matching: find.byType(Container)))
          .map((c) => c.decoration)
          .whereType<BoxDecoration>()
          .first;
      final border = box.border as Border?;
      final edge = border == null
          ? box.color!
          : Color.alphaBlend(border.top.color, box.color!);
      expect(contrast(edge, AppTheme.bg), greaterThanOrEqualTo(3.0),
          reason: palette.id);
    }
  });

  testWidgets('no straight edge beside the card while it is swiped',
      (t) async {
    window(t, const Size(300, 200));
    const page = Color(0xFF00FF00);
    final shot = GlobalKey();
    await t.pumpWidget(MaterialApp(
      home: RepaintBoundary(
        key: shot,
        child: ColoredBox(
          color: page,
          child: Align(
            alignment: Alignment.topLeft,
            child: DfSwipeDone(
              itemKey: const ValueKey('row'),
              enabled: true,
              color: const Color(0xFFFF0000),
              onDone: () {},
              child: const DfCard(child: SizedBox(width: 300, height: 80)),
            ),
          ),
        ),
      ),
    ));
    final drag = await t.startGesture(const Offset(100, 40));
    await drag.moveBy(const Offset(30, 0));
    await drag.moveBy(const Offset(50, 0));
    await t.pump();
    final left = t.getTopLeft(find.byType(DfCard)).dx;
    expect(left, greaterThan(20));
    final pixel = await t.runAsync(() async {
      final image = await (shot.currentContext!.findRenderObject()!
              as RenderRepaintBoundary)
          .toImage();
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      final at = (1 * image.width + left.round() + 1) * 4;
      return Color.fromARGB(255, data!.getUint8(at), data.getUint8(at + 1),
          data.getUint8(at + 2));
    });
    expect(pixel, isNot(page));
    await drag.up();
    await t.pumpAndSettle();
  });

  testWidgets('a swiped row fills the list and comes back clean after undo',
      (t) async {
    window(t, const Size(300, 200));
    var open = true;
    late StateSetter set;
    await t.pumpWidget(MaterialApp(
      home: StatefulBuilder(builder: (_, s) {
        set = s;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DfSwipeDone(
              itemKey: const ValueKey('row'),
              enabled: open,
              onDone: () => s(() => open = false),
              child: const DfCard(child: SizedBox(width: 20, height: 80)),
            ),
          ],
        );
      }),
    ));
    expect(t.getSize(find.byType(DfCard)).width, 300);
    await t.drag(find.byType(DfCard), const Offset(250, 0));
    await t.pumpAndSettle();
    expect(open, isFalse);
    set(() => open = true);
    await t.pumpAndSettle();
    expect(t.getTopLeft(find.byType(DfCard)).dx, 0);
    expect(
        t
            .widgetList<Container>(find.descendant(
                of: find.byType(DfSwipeDone), matching: find.byType(Container)))
            .where((c) => c.alignment == Alignment.centerLeft),
        isEmpty);
  });

  testWidgets('a habit goes to the archive from its edit form', (t) async {
    window(t, const Size(400, 1400));
    await HabitsStorageService().upsertHabitWithDeduplication(StoredHabit(
      id: 'look_habit',
      title: 'Вода',
      category: '',
      colorHex: '#8F7CF0',
      iconCodePoint: 0,
      description: '',
      frequencyLabel: '',
      streakDays: 0,
    ));
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: HabitsScreen())));
    await frames(t);
    await t.tap(find.byTooltip(tr('Опції звички', 'Habit options')).first);
    await frames(t);
    await t.tap(find.text(tr('Редагувати', 'Edit')));
    await frames(t);
    await t.tap(find.text(tr('В архів', 'Archive')));
    await frames(t);
    expect(HabitsStorageService().archivedHabits.map((h) => h.id),
        ['look_habit']);
    expect(find.byType(UpdateHabitScreen), findsNothing);
    await t.tap(find.byType(SnackBarAction));
    await frames(t);
    expect(HabitsStorageService().archivedHabits, isEmpty);
    await t.pump(const Duration(seconds: 6));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the version is only in the About section', (t) async {
    for (final size in [const Size(400, 2000), const Size(1280, 1600)]) {
      window(t, size);
      await t.pumpWidget(const MaterialApp(home: SettingsScreen()));
      await frames(t);
      expect(find.text(FeedbackService.appVersion), findsNothing);
      await t.tap(find.text(tr('Про застосунок', 'About')));
      await frames(t);
      expect(find.text(FeedbackService.appVersion), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    }
  });
}
