import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_tracker_app/data/services/external_calendar_service.dart';
import 'package:daily_tracker_app/presentation/widgets/df_ui.dart';

/// The same widget tree as Settings → Sync → calendars.
Widget _list(List<CalendarInfo> list) {
  final svc = ExternalCalendarService();
  return ListenableBuilder(
    listenable: svc,
    builder: (context, _) => DfGroup(children: [
      for (final c in list)
        DfRow(
          key: ValueKey('cal_${c.id}'),
          onTap: () => svc.setCalendarVisible(c.id, svc.isHidden(c.id)),
          body: DfRowText(title: c.name, titleLines: 1),
          trailing: DfSwitch(
            key: ValueKey('sw_${c.id}'),
            value: !svc.isHidden(c.id),
            onChanged: (v) => svc.setCalendarVisible(c.id, v),
          ),
        ),
    ]),
  );
}

void main() {
  testWidgets('calendar switch moves at once', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const cals = [CalendarInfo('a', 'Робота', null, false)];
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: _list(cals))));
    final svc = ExternalCalendarService();
    expect(svc.isHidden('a'), isFalse);

    await tester.tap(find.byKey(const ValueKey('sw_a')));
    await tester.pump();
    expect(svc.isHidden('a'), isTrue, reason: 'switch tap hides');
    expect(tester.widget<DfSwitch>(find.byKey(const ValueKey('sw_a'))).value,
        isFalse);

    await tester.tap(find.text('Робота'));
    await tester.pump();
    expect(svc.isHidden('a'), isFalse, reason: 'row tap shows again');
    await tester.pump(const Duration(seconds: 1));
  });
}
