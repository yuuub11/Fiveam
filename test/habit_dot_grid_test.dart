import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/presentation/screens/habit_detail_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  testWidgets('a week that crosses a month border is split at the real day',
      (tester) async {
    LogicalDateHelper.clock = () => DateTime(2026, 11, 16, 12);
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: HabitDotGrid(doneKeys: {'2026-11-01'}, color: Colors.green, weeks: 4),
      ),
    ));

    final blocks = tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((w) => w.painter)
        .whereType<HabitDotBlockPainter>()
        .toList();
    expect(blocks.map((b) => b.columns), [1, 4]);

    final cells = [for (final b in blocks) ...b.cells];
    expect(cells.where((c) => c != HabitDotBlockPainter.empty), hasLength(28));
    expect(blocks[0].cells.last, HabitDotBlockPainter.empty);
    final nov = blocks[1];
    expect(nov.cells.where((c) => c == HabitDotBlockPainter.done), hasLength(1));
    expect(nov.cells[6], HabitDotBlockPainter.done);
    expect(nov.cells.sublist(0, 6),
        everyElement(HabitDotBlockPainter.empty));
    expect(nov.cells[21], HabitDotBlockPainter.idle);
    expect(nov.cells.sublist(22), everyElement(HabitDotBlockPainter.future));
    expect(nov.doneColor, Colors.green);

    expect(find.text('жов'), findsOneWidget);
    expect(find.text('лис'), findsOneWidget);
    final novPaint = find.byWidgetPredicate(
        (w) => w is CustomPaint && identical(w.painter, nov));
    expect(tester.getSize(novPaint), const Size(48, 87));
    expect(tester.getCenter(find.text('лис')).dx,
        closeTo(tester.getCenter(novPaint).dx, 1));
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
