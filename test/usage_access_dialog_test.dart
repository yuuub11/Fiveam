import 'package:daily_tracker_app/presentation/widgets/usage_access_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<bool?> ask(WidgetTester tester, {String? tap}) async {
    bool? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => result = await confirmUsageAccess(context),
          child: const Text('go'),
        ),
      ),
    ));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    // The dialog says what is read and that it stays on the device.
    expect(find.textContaining('не залишають пристрій'), findsOneWidget);
    if (tap != null) {
      await tester.tap(find.text(tap));
    } else {
      await tester.tapAt(const Offset(5, 5));
    }
    await tester.pumpAndSettle();
    return result;
  }

  testWidgets('"Continue" opens the system screen', (tester) async {
    expect(await ask(tester, tap: 'Продовжити'), isTrue);
  });

  testWidgets('"Not now" does not', (tester) async {
    expect(await ask(tester, tap: 'Не зараз'), isFalse);
  });

  testWidgets('a tap outside is a no', (tester) async {
    expect(await ask(tester), isFalse);
  });
}
