import 'package:daily_tracker_app/presentation/widgets/df_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

class _Probe extends StatefulWidget {
  const _Probe();
  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> with DfReplayListener<_Probe> {
  int month = 10; // user scrolled back to October
  int calls = 0;

  @override
  void onReplay() => setState(() {
        calls++;
        month = 11; // back to the current month
      });

  @override
  Widget build(BuildContext context) =>
      Text('$month', textDirection: TextDirection.ltr);
}

void main() {
  testWidgets('a screen goes back to the current month when its tab opens',
      (tester) async {
    final replay = ValueNotifier<int>(0);
    await tester.pumpWidget(DfReplayScope(notifier: replay, child: const _Probe()));
    final state = tester.state<_ProbeState>(find.byType(_Probe));
    expect(state.calls, 0);
    expect(find.text('10'), findsOneWidget);

    replay.value++; // the shell shows this tab again
    await tester.pump();
    expect(state.calls, 1);
    expect(find.text('11'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    replay.value++; // disposed screens do not listen any more
    await tester.pump();
    expect(state.calls, 1);
  });
}
