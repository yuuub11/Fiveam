import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daily_tracker_app/presentation/widgets/personalization_panel.dart';

void main() {
  // On a wide (PC) layout the summary must sit at the right edge, next to
  // the chevron, not in the middle of the row.
  for (final width in [380.0, 1100.0]) {
    testWidgets('PrefFold summary is right-aligned at width $width',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: width,
              child: PrefFold(
                title: 'Дата і тиждень',
                summary: 'З понеділка',
                open: false,
                onToggle: () {},
                child: const SizedBox(),
              ),
            ),
          ),
        ),
      ));
      final rowRight = tester.getTopRight(find.byType(PrefFold)).dx;
      final summaryRight = tester.getTopRight(find.text('З понеділка')).dx;
      // Row padding 12 + chevron 16 + summary padding 6 = 34 px.
      expect(rowRight - summaryRight, lessThanOrEqualTo(40));
    });
  }
}
