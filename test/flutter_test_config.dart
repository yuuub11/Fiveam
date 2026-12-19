import 'dart:async';

import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/sync_service.dart';

/// Runs before every test file. A fresh install takes the device language;
/// the test machine may be English, so tests use Ukrainian, the language
/// they were written for.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  SettingsService.systemLanguage = () => 'uk';
  SyncService.register();
  await testMain();
}
