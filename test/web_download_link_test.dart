import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:daily_tracker_app/core/config/app_config.dart';
import 'package:daily_tracker_app/presentation/screens/settings_screen.dart';

void main() {
  testWidgets('settings offer the download only on the web', (t) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(400, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const MaterialApp(home: SettingsScreen()));
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Політика конфіденційності'), findsOneWidget);
    expect(find.text('Завантажити застосунок'),
        kIsWeb ? findsOneWidget : findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 2));
  });

  test('the download link is the latest release', () {
    expect(AppConfig.latestReleaseUrl, endsWith('/Fiveam/releases/latest'));
  });
}
