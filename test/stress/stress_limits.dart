import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';

/// Time limits of the stress tests, in one place. Each limit is about 3x
/// the time measured on the dev PC (Windows ARM64, `flutter test`, JIT),
/// because a CI runner can be slower. After the first CI runs, compare the
/// `[stress]` lines of the log with these limits. Raise a limit only with
/// a reason in the PR.
///
/// A slower machine sets `STRESS_TIME_FACTOR` (CI: 1.5, so a 4.5x slowdown
/// already fails; with 2 a 5x one passed): every limit
/// is multiplied by it. Without it the limits are as written.
class StressLimits {
  static final double _factor =
      double.tryParse(Platform.environment['STRESS_TIME_FACTOR'] ?? '')
              ?.clamp(1, 20)
              .toDouble() ??
          1;

  static int _scaled(int ms) => (ms * _factor).round();

  /// Measured: 128 ms.
  static int get save10kTasksMs => _scaled(500);

  /// Measured: 208 ms.
  static int get load10kTasksMs => _scaled(750);

  /// ~19 000 habit marks. Measured: 38 ms.
  static int get saveHabitLogsMs => _scaled(500);

  /// Measured: 343 ms.
  static int get loadHabitLogsMs => _scaled(1200);

  /// Current streak + best streak + plan cover for 20 habits with 3 years
  /// of marks. Measured: ~22 ms (best streak by day numbers, audit 2 run 5;
  /// it was ~1400 ms).
  static int get habitDerivedMs => _scaled(150);

  /// Average time of one habit mark (on and off) with ~19 000 marks: one
  /// row is written, one habit's streak is counted again. Measured: ~33 ms
  /// on a busy PC, of which ~8 ms storage and streaks; the rest is the
  /// offline delete markers of sync (audit 2, run 4). The old code wrote all
  /// 19 000 rows on every mark.
  static int get oneHabitMarkMs => _scaled(100);

  /// Average time of one task delete with 5 000 tasks: one row is deleted
  /// (RecordStore.writeRows). Measured: ~0.7 ms (300 deletes in 204 ms); it
  /// was ~34 ms when each delete wrote the whole list. 3 ms: about 4x, as
  /// sub-millisecond times are noisy.
  static int get oneDeleteOf5kTasksMs => _scaled(3);

  /// One record removed or added at the top of a 5 000-record list, saved
  /// with the whole list (RecordStore.writeList). Measured: 12-22 ms (in
  /// memory; before the place fix the rows after the change were rewritten).
  static int get writeListOneOf5kMs => _scaled(60);

  /// 1 200 voice phrases (uk, en, ru). Measured: 770-930 ms.
  static int get voiceParse1200Ms => _scaled(3000);

  /// The slowest hostile voice input (2 000 letters, 500 colons...).
  /// Measured: ~185 ms.
  static int get voiceParseHostileMs => _scaled(600);

  // ── Five years of data (five_years_stress_test.dart) ─────────────────
  // Measured 2026-12-08 on the dev PC; these are the "before" numbers of
  // docs/longevity-plan.md.

  /// Tasks, plan and habits read from storage. Measured: ~215 ms (it was
  /// ~430 ms: the habit streak count at start parsed every day key with
  /// a RegExp; session 5).
  static int get fiveYearLoadMs => _scaled(750);

  /// MonthStats of 12 months. Measured: ~34 ms (it was ~280-360 ms: a
  /// local DateTime per day and habit; UTC days since the speed audit).
  static int get fiveYearStatsYearMs => _scaled(150);

  /// One Deep Work session saved over 3 000. Measured: ~0.2 ms (one new
  /// row; it was ~117 ms when the whole history was written again).
  static int get fiveYearOneDeepWorkMs => _scaled(3);

  /// One habit mark tap. Measured: ~0.6 ms (8.5 ms before session 3: a
  /// weekly habit counted its covered days over all 5 years on each mark;
  /// 1.4 ms before session 5: a scan of all mark records).
  static int get fiveYearOneHabitMarkMs => _scaled(3);

  /// One task delete tap. Measured: ~0.6 ms (noisy, so 5x).
  static int get fiveYearOneDeleteMs => _scaled(3);

  /// One delete marker stored over 2 000 (the whole map is written).
  /// Measured: ~0.55 ms (noisy, so 5x).
  static int get fiveYearOneMarkerMs => _scaled(3);

  /// One offline habit day change queued. Measured: ~0.1 ms.
  static int get fiveYearOneDayOpMs => _scaled(1);

  /// 11 000 delete markers stored at once (SyncService.deleteTasks).
  /// Measured: ~10 ms (one marker save).
  static int get fiveYearBulk11kMs => _scaled(100);

  /// A load that purges 1 000 tasks done on past days. Measured: ~210 ms
  /// (one batch of delete markers; per task it was ~1 300 ms, and ~62 s
  /// for 11 000: the time grew with the square of the count).
  static int get fiveYearPurge1000Ms => _scaled(700);

  /// Three-way merge of a large settings value (500 links, 200 pairs, 50
  /// UI keys). Measured: ~35 ms.
  static int get cloudMerge3Ms => _scaled(120);
}

/// Prints a measured time, so the CI log shows how close it is to the limit.
void reportTime(String what, Stopwatch sw) =>
    debugPrint('[stress] $what: ${sw.elapsedMilliseconds} ms');
