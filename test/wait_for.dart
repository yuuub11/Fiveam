import 'package:flutter_test/flutter_test.dart';

/// Real time for storage and requests until [ready], 5 s at most. A fixed
/// pause is too short on a busy machine.
Future<void> waitFor(WidgetTester t, bool Function() ready) async {
  for (var i = 0; i < 250 && !ready(); i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pump(const Duration(milliseconds: 20));
  }
}
