import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';

class StressLimits {
  static final double _factor =
      double.tryParse(Platform.environment['STRESS_TIME_FACTOR'] ?? '')
              ?.clamp(1, 20)
              .toDouble() ??
          1;

  static int _scaled(int ms) => (ms * _factor).round();

  static int get save10kTasksMs => _scaled(500);

  static int get load10kTasksMs => _scaled(750);

  static int get saveHabitLogsMs => _scaled(500);

  static int get loadHabitLogsMs => _scaled(1200);

  static int get habitDerivedMs => _scaled(150);

  static int get oneHabitMarkMs => _scaled(100);

  static int get oneDeleteOf5kTasksMs => _scaled(3);

  static int get writeListOneOf5kMs => _scaled(60);

  static int get voiceParse1200Ms => _scaled(3000);

  static int get voiceParseHostileMs => _scaled(600);

  static int get fiveYearLoadMs => _scaled(750);

  static int get fiveYearStatsYearMs => _scaled(150);

  static int get fiveYearOneDeepWorkMs => _scaled(3);

  static int get fiveYearOneHabitMarkMs => _scaled(3);

  static int get fiveYearOneDeleteMs => _scaled(3);

  static int get fiveYearOneMarkerMs => _scaled(3);

  static int get fiveYearOneDayOpMs => _scaled(1);

  static int get fiveYearBulk11kMs => _scaled(100);

  static int get fiveYearPurge1000Ms => _scaled(700);

  static int get cloudMerge3Ms => _scaled(120);
}

void reportTime(String what, Stopwatch sw) =>
    debugPrint('[stress] $what: ${sw.elapsedMilliseconds} ms');
