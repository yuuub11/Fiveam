import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/presentation/screens/habit_detail_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  testWidgets('a week that crosses a month border is split at the real day',
      (tester) async {
    // Monday 16 Nov 2026. 1 Nov 2026 is a Sunday.
    LogicalDateHelper.clock = () => DateTime(2026, 11, 16, 12);
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: HabitDotGrid(doneKeys: {'2026-11-01'}, color: Colors.green, weeks: 4),
      ),
    ));

    // Weeks: 26 Oct (Oct part + 1 Nov), 2 Nov, 9 Nov, 16 Nov -> 5 week
    // columns in 2 month blocks: Oct (1 column), Nov (4 columns).
    final blocks = tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((w) => w.painter)
        .whereType<HabitDotBlockPainter>()
        .toList();
    expect(blocks.map((b) => b.columns), [1, 4]);

    // Every real day is one dot; split weeks add empty cells, not dots.
    final cells = [for (final b in blocks) ...b.cells];
    expect(cells.where((c) => c != HabitDotBlockPainter.empty), hasLength(28));
    // October: Mon 26 .. Sat 31, Sunday 1 Nov is empty there.
    expect(blocks[0].cells.last, HabitDotBlockPainter.empty);
    // 1 Nov (Sunday) is the only done dot, row 7 of the first Nov column.
    final nov = blocks[1];
    expect(nov.cells.where((c) => c == HabitDotBlockPainter.done), hasLength(1));
    expect(nov.cells[6], HabitDotBlockPainter.done);
    expect(nov.cells.sublist(0, 6),
        everyElement(HabitDotBlockPainter.empty));
    // Today (Mon 16 Nov) is a past-or-today dot, the rest of its week is
    // future (outlined).
    expect(nov.cells[21], HabitDotBlockPainter.idle);
    expect(nov.cells.sublist(22), everyElement(HabitDotBlockPainter.future));
    expect(nov.doneColor, Colors.green);

    // Both months are labelled.
    expect(find.text('жов'), findsOneWidget);
    expect(find.text('лис'), findsOneWidget);
    // The November label is centred over the November dots: 4 columns of
    // 9 px dots with 4 px gaps = 48 px.
    final novPaint = find.byWidgetPredicate(
        (w) => w is CustomPaint && identical(w.painter, nov));
    expect(tester.getSize(novPaint), const Size(48, 87));
    expect(tester.getCenter(find.text('лис')).dx,
        closeTo(tester.getCenter(novPaint).dx, 1));
    // The dot of 1 Nov: first column, last row.
    expect(nov.centerOf(0, 6), const Offset(4.5, 82.5));
  });

  test('the painter repaints only when the dots change', () {
    HabitDotBlockPainter p(List<int> cells, Color c) => HabitDotBlockPainter(
        cells: cells,
        dot: 9,
        gap: 4,
        doneColor: c,
        idleColor: Colors.grey,
        lineColor: Colors.black);
    final a = p([1, 2, 3, 0, 1, 1, 1], Colors.green);
    expect(a.shouldRepaint(p([1, 2, 3, 0, 1, 1, 1], Colors.green)), isFalse);
    expect(a.shouldRepaint(p([1, 1, 3, 0, 1, 1, 1], Colors.green)), isTrue);
    expect(a.shouldRepaint(p([1, 2, 3, 0, 1, 1, 1], Colors.red)), isTrue);
  });
}
