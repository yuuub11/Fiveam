import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

Future<void> waitFor(WidgetTester t, bool Function() ready) async {
  for (var i = 0; i < 250 && !ready(); i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pump(const Duration(milliseconds: 20));
  }
  if (!ready()) {
    throw TimeoutException('waitFor condition was not met within 5 seconds');
  }
}
