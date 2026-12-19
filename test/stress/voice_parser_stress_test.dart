@Tags(['stress'])
library;

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/fast_ukrainian_voice_parser.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'stress_limits.dart';

/// The offline voice parser on many phrases and on hostile input: it must
/// stay fast and never throw or hang (its patterns run on user speech).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // CI runs in UTC: a fixed clock keeps "tomorrow" and "at 10" stable.
    LogicalDateHelper.clock = () => DateTime(2026, 12, 3, 12);
  });
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  List<String> phrases() {
    const uk = [
      'купити молоко',
      'подзвонити мамі о {h}:{m}',
      'зустріч з командою завтра о {h}',
      'здати звіт через {n} дні',
      'тренування в понеділок о {h}:{m}',
      'прочитати книгу до {n} грудня',
      'нагадай випити воду через {n} годин',
      'лабораторна з фізики післязавтра',
      'прибрати кімнату, потім помити посуд о {h}',
      'записатися до лікаря на {n} число',
    ];
    const en = [
      'buy milk',
      'call mom at {h}:{m}',
      'team meeting tomorrow at {h}',
      'finish the report in {n} days',
      'gym on monday at {h}:{m} pm',
    ];
    final out = <String>[];
    var i = 0;
    while (out.length < 1200) {
      for (final t in [...uk, ...en]) {
        final h = 6 + i % 15;
        final m = (i * 7 % 60).toString().padLeft(2, '0');
        final n = 1 + i % 9;
        out.add(
          t
              .replaceAll('{h}', '$h')
              .replaceAll('{m}', m)
              .replaceAll('{n}', '$n'),
        );
        i++;
      }
    }
    return out;
  }

  test('1 200 phrases in uk and en parse fast and without errors', () {
    final list = phrases();
    final sw = Stopwatch()..start();
    var items = 0;
    for (final p in list) {
      items += FastUkrainianVoiceParser.parse(p).length;
    }
    sw.stop();
    reportTime('${list.length} voice phrases', sw);
    expect(items, greaterThanOrEqualTo(list.length));
    expect(sw.elapsedMilliseconds, lessThan(StressLimits.voiceParse1200Ms));
  });

  test('hostile input: no hang, no exception', () {
    final inputs = <String>[
      ' ' * 500,
      ':' * 500,
      '-' * 500,
      ':-' * 250,
      List.filled(300, 'о').join(' '),
      List.filled(300, 'в').join(' '),
      List.filled(200, 'at').join(' '),
      List.filled(200, 'через').join(' '),
      '1' * 500,
      '12:' * 300,
      'а' * 2000,
      List.filled(400, 'купити молоко').join(', '),
      List.filled(200, 'о 10:30').join(' '),
      '${'завтра ' * 200}о 10',
      '\u0000\u200b\u202e' * 100,
      '😀' * 500,
    ];
    var slowest = 0;
    for (final input in inputs) {
      final sw = Stopwatch()..start();
      expect(
        () => FastUkrainianVoiceParser.parse(input),
        returnsNormally,
        reason: input.substring(0, 20),
      );
      sw.stop();
      expect(
        sw.elapsedMilliseconds,
        lessThan(StressLimits.voiceParseHostileMs),
        reason: 'slow on: ${input.substring(0, 20)}',
      );
      if (sw.elapsedMilliseconds > slowest) slowest = sw.elapsedMilliseconds;
    }
    debugPrint('[stress] slowest hostile voice input: $slowest ms');
  });
}
