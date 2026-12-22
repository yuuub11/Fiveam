import 'dart:io';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';
import 'package:daily_tracker_app/data/services/voice_rules.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Every day x every way to say a time x several actions, in both orders.
/// The answer is computed, not written by hand.
void main() {
  // Monday, 04 January 2027, 05:10: every time below is still ahead.
  final now = DateTime(2027, 1, 4, 5, 10);

  const days = {
    'завтра': 1, 'післязавтра': 2, 'у вівторок': 1, 'в середу': 2,
    'у четвер': 3, "у п'ятницю": 4, 'в суботу': 5, 'у неділю': 6,
    '15 січня': 11, 'сьогодні': 0, //
  };
  const ordinals = {
    'дев\'ятій': 9, 'десятій': 10, 'одинадцятій': 11, 'дванадцятій': 12,
    'тринадцятій': 13, 'чотирнадцятій': 14, 'п\'ятнадцятій': 15,
    'шістнадцятій': 16, 'сімнадцятій': 17, 'вісімнадцятій': 18,
    'дев\'ятнадцятій': 19, 'двадцятій': 20, 'двадцять першій': 21,
    'двадцять другій': 22, 'двадцять третій': 23, //
  };
  const small = {
    'першій': 1, 'другій': 2, 'третій': 3, 'четвертій': 4, 'п\'ятій': 5,
    'шостій': 6, 'сьомій': 7, 'восьмій': 8, //
  };
  const accusative = {
    'першу': 1, 'другу': 2, 'третю': 3, 'четверту': 4, 'п\'яту': 5,
    'шосту': 6, 'сьому': 7, 'восьму': 8, 'дев\'яту': 9, 'десяту': 10,
    'одинадцяту': 11, 'дванадцяту': 12, //
  };
  int pm(int h) => h <= 8 ? h + 12 : h;

  final times = <String, (int, int)>{
    for (var h = 1; h <= 23; h++) 'о $h': (pm(h), 0),
    for (var h = 9; h <= 23; h++) ...{
      'о $h:30': (h, 30),
      'о $h:05': (h, 5),
      'о $h 45': (h, 45),
      'на $h:15': (h, 15),
    },
    for (var h = 6; h <= 11; h++) ...{
      'о $h ранку': (h, 0),
      'о $h:20 ранку': (h, 20),
      'вранці о $h': (h, 0),
      'о $h вечора': (h + 12, 0),
      'о $h годині вечора': (h + 12, 0),
    },
    for (var h = 1; h <= 4; h++) 'о $h дня': (h + 12, 0),
    for (final e in ordinals.entries) ...{
      'о ${e.key}': (e.value, 0),
      'о ${e.key} тридцять': (e.value, 30),
      'о ${e.key} сорок п\'ять': (e.value, 45),
      'о ${e.key} нуль п\'ять': (e.value, 5),
    },
    for (final e in small.entries) ...{
      'о ${e.key}': (e.value + 12, 0),
      'о ${e.key} двадцять': (e.value + 12, 20),
      if (e.value >= 6) 'о ${e.key} ранку': (e.value, 0),
      if (e.value >= 6) 'о ${e.key} вечора': (e.value + 12, 0),
    },
    for (final e in accusative.entries) ...{
      'о пів на ${e.key}': (e.value == 1 ? 12 : pm(e.value - 1), 30),
      'чверть на ${e.key}': (e.value == 1 ? 12 : pm(e.value - 1), 15),
      'за чверть ${e.key.replaceFirst('третю', 'третя').replaceFirst(RegExp(r'у$'), 'а')}':
          (e.value == 1 ? 12 : pm(e.value - 1), 45),
      if (e.value >= 7)
        'вранці о пів на ${e.key}': (e.value - 1, 30),
    },
  };
  // Phrase -> a part of its title.
  const actions = {
    'подзвонити бабусі': 'бабус',
    'зустріч з Олегом': 'олег',
    'забрати посилку': 'посилк',
    'здати кров': 'кров',
    'лікар': 'лікар',
    'купити хліб і молоко': 'хліб',
  };

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LogicalDateHelper.clock = () => now;
  });
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  test('day x time x action: type, date, time and title', () {
    // Every fifth phrase; VOICE_GRID=full checks all of them.
    final step = Platform.environment['VOICE_GRID'] == 'full' ? 1 : 5;
    var n = 0;
    var total = 0;
    final fails = <String>[];
    for (final d in days.entries) {
      for (final t in times.entries) {
        for (final a in actions.entries) {
          for (final text in [
            '${d.key} ${t.key} ${a.key}',
            '${a.key} ${d.key} ${t.key}',
          ]) {
            if (n++ % step != 0) continue;
            total++;
            final out = VoiceRules.forReview(
              GeminiVoiceService.parseOfflineUkrainian(
                text,
                targetUiLang: 'uk',
              ),
            );
            final want = DateTime(
              2027, 1, 4 + d.value, t.value.$1, t.value.$2, //
            );
            final ok =
                out.length == 1 &&
                out.single.type == 'scheduled_event' &&
                out.single.scheduledTime == want &&
                out.single.title.toLowerCase().contains(a.value);
            if (!ok) {
              fails.add(
                '$text -> ${out.map((i) => '${i.type} "${i.title}" ${i.scheduledTime}').join(' | ')}',
              );
            }
          }
        }
      }
    }
    // ignore: avoid_print
    print('[voice grid] ${total - fails.length}/$total');
    final shown = <String, int>{};
    for (final f in fails) {
      final key = times.keys.firstWhere(
        (t) => f.contains(' $t ') || f.contains('$t ->'),
        orElse: () => '?',
      );
      final n = shown[key] = (shown[key] ?? 0) + 1;
      // ignore: avoid_print
      if (n <= 1) print('GRID $key: $f');
    }
    expect(fails, isEmpty, reason: '${fails.length} of $total');
  }, timeout: const Timeout(Duration(minutes: 5)));

  List<String> check(
    Iterable<(String, bool Function(List<GeminiParsedItem>))> all,
    String name,
  ) {
    var total = 0;
    final fails = <String>[];
    for (final (text, ok) in all) {
      total++;
      final out = VoiceRules.forReview(
        GeminiVoiceService.parseOfflineUkrainian(text, targetUiLang: 'uk'),
      );
      if (!ok(out)) {
        fails.add(
          '$text -> ${out.map((i) => '${i.type} "${i.title}" ${i.scheduledTime ?? i.deadline} ${i.repeatDays} x${i.timesPerWeek}').join(' | ')}',
        );
      }
    }
    // ignore: avoid_print
    print('[voice grid] $name ${total - fails.length}/$total');
    // ignore: avoid_print
    fails.take(12).forEach((f) => print('GRID $f'));
    return fails;
  }

  test('habits: every way to say how often', () {
    const often = {
      'щодня': [1, 2, 3, 4, 5, 6, 7],
      'кожен день': [1, 2, 3, 4, 5, 6, 7],
      'кожного дня': [1, 2, 3, 4, 5, 6, 7],
      'щоранку': [1, 2, 3, 4, 5, 6, 7],
      'кожного вечора': [1, 2, 3, 4, 5, 6, 7],
      'щопонеділка': [1],
      'кожен вівторок': [2],
      'щосереди': [3],
      'кожного четверга': [4],
      "щоп'ятниці": [5],
      'кожної суботи': [6],
      'по неділях': [7],
      'по понеділках і середах': [1, 3],
      'щовівторка і щочетверга': [2, 4],
      "по понеділках, середах та п'ятницях": [1, 3, 5],
      'по буднях': [1, 2, 3, 4, 5],
      'по вихідних': [6, 7],
      'щодня крім неділі': [1, 2, 3, 4, 5, 6],
    };
    const counts = {
      'раз на тиждень': 1, 'двічі на тиждень': 2, 'два рази на тиждень': 2,
      'тричі на тиждень': 3, 'три рази на тиждень': 3,
      'чотири рази на тиждень': 4, "п'ять разів на тиждень": 5, //
    };
    const what = {
      'пити воду': 'вод', 'робити зарядку': 'зарядк', 'йога': 'йог',
      'читати книгу': 'книг', 'дзвонити батькам': 'батьк',
      'прибирати кімнату': 'кімнат', //
    };
    final fails = check([
      for (final w in what.entries)
        for (final at in ['', ' о 19:00', ' о 7 ранку']) ...[
          for (final o in often.entries)
            for (final text in [
              '${o.key} ${w.key}$at',
              '${w.key} ${o.key}$at',
              'хочу ${o.key} ${w.key}$at',
            ])
              (
                text,
                (List<GeminiParsedItem> r) =>
                    r.length == 1 &&
                    r.single.type == 'habit' &&
                    // No days: the app makes it daily.
                    '${r.single.repeatDays ?? [1, 2, 3, 4, 5, 6, 7]}' == '${o.value}' &&
                    r.single.title.toLowerCase().contains(w.value),
              ),
          for (final c in counts.entries)
            for (final text in [
              '${c.key} ${w.key}$at',
              '${w.key} ${c.key}$at',
            ])
              (
                text,
                (List<GeminiParsedItem> r) =>
                    r.length == 1 &&
                    r.single.type == 'habit' &&
                    r.single.timesPerWeek == c.value &&
                    r.single.title.toLowerCase().contains(w.value),
              ),
        ],
    ], 'habits');
    expect(fails, isEmpty);
  });

  test('deadlines and plain days', () {
    const until = {
      'до вівторка': 1, 'до середи': 2, "до п'ятниці": 4, 'до неділі': 6,
      'до 20 січня': 16, 'до двадцятого січня': 16, 'до 25-го': 21,
      'до кінця тижня': 6, 'до кінця місяця': 27, 'до завтра': 1, //
    };
    const what = {
      'здати звіт': 'звіт', 'купити квитки': 'квитк',
      'оплатити рахунок': 'рахун', 'написати Марті': 'март',
      'закінчити ремонт': 'ремонт', 'повернути книжку': 'книж', //
    };
    bool on(GeminiParsedItem i, int day) {
      final due = DateTime(2027, 1, 4 + day);
      final d = i.deadline;
      return i.scheduledTime == null &&
          (d == null
              ? i.logicalDate == LogicalDateHelper.formatKey(due)
              : DateTime(d.year, d.month, d.day) == due);
    }

    final fails = check([
      for (final w in what.entries) ...[
        for (final u in {...until, ...days}.entries)
          for (final text in [
            '${u.key} ${w.key}',
            '${w.key} ${u.key}',
            'треба ${u.key} ${w.key}',
            'нагадай ${w.key} ${u.key}',
          ])
            (
              text,
              (List<GeminiParsedItem> r) =>
                  r.length == 1 &&
                  r.single.type == 'task' &&
                  on(r.single, u.value) &&
                  r.single.title.toLowerCase().contains(w.value),
            ),
      ],
    ], 'deadlines');
    expect(fails, isEmpty);
  });

  test('two items: with a comma, with "і", with no joint', () {
    const first = {
      'зустріч з Олегом': 'олег', 'подзвонити бабусі': 'бабус',
      'лікар': 'лікар', 'забрати посилку': 'посилк', //
    };
    const second = {
      'купити хліб': 'хліб', 'помити посуд': 'посуд',
      'тренування': 'трен', 'обід з Юлею': 'юле', //
    };
    final fails = check([
      for (final d in ['завтра', 'в суботу', 'у вівторок'])
        for (final a in first.entries)
          for (final b in second.entries)
            for (final sep in [', ', ' і ', ' а ', ' потім ', ' ']) ...[
              for (final h in [10, 11, 13, 15])
                (
                  '$d о $h ${a.key}$sepо ${h + 3} ${b.key}',
                  (List<GeminiParsedItem> r) =>
                      r.length == 2 &&
                      r.every((i) => i.logicalDate == LogicalDateHelper.formatKey(DateTime(2027, 1, 4 + days[d]!))) &&
                      r[0].scheduledTime?.hour == h &&
                      r[1].scheduledTime?.hour == h + 3 &&
                      r[0].title.toLowerCase().contains(a.value) &&
                      r[1].title.toLowerCase().contains(b.value),
                ),
            ],
    ], 'pairs');
    expect(fails, isEmpty);
  });
}
