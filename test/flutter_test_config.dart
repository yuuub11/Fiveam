import 'dart:async';

import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/sync_service.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  SettingsService.systemLanguage = () => 'uk';
  SyncService.register();
  await testMain();
}
