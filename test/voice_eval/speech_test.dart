@Timeout(Duration(minutes: 3))
library;

import 'dart:io';
import 'dart:math';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';
import 'package:daily_tracker_app/data/services/voice_rules.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'voice_eval.dart';

/// How people talk: openers, slips of the tongue, chains of three, small talk.
void main() {
  // Monday, 04 January 2027, 05:10.
  final now = DateTime(2027, 1, 4, 5, 10);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LogicalDateHelper.clock = () => now;
  });
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  void check(
    String name,
    Iterable<(String, bool Function(List<GeminiParsedItem>))> cases,
  ) {
    var total = 0;
    final fails = <String>[];
    for (final (text, ok) in cases) {
      total++;
      final out = VoiceRules.forReview(
        GeminiVoiceService.parseOfflineUkrainian(text, targetUiLang: 'uk'),
      );
      if (!ok(out)) {
        fails.add(
          '$text -> ${out.map((i) => '${i.type} "${i.title}" ${i.logicalDate} ${i.scheduledTime ?? '-'}').join(' | ')}',
        );
      }
    }
    // ignore: avoid_print
    print('[voice speech] $name ${total - fails.length}/$total');
    // Spread over the list: one opener must not hide the others.
    final step = fails.length ~/ 40 + 1;
    for (var i = 0; i < fails.length; i += step) {
      // ignore: avoid_print
      print('SAY ${fails[i]}');
    }
    expect(fails, isEmpty);
  }

  bool onDay(GeminiParsedItem i, int d) {
    final key = LogicalDateHelper.formatKey(DateTime(2027, 1, 4 + d));
    return i.logicalDate == key ||
        (i.deadline != null &&
            LogicalDateHelper.formatKey(i.deadline!) == key);
  }

  bool item(GeminiParsedItem i, String word, int day, [int? h, int m = 0]) =>
      i.title.toLowerCase().contains(word) &&
      (h == null
          ? i.type == 'task' && i.scheduledTime == null && onDay(i, day)
          : i.type == 'scheduled_event' &&
                i.scheduledTime == DateTime(2027, 1, 4 + day, h, m));

  const openers = [
    '', 'ну ', 'так ', 'слухай ', 'ой ', 'блін ', 'коротше ', 'значить ',
    'ну коротше ', 'так слухай ', 'ой ну ', 'ага ', 'добре ', 'окей ',
    'дивись ', 'ну дивись ', 'і ще ', 'а ще ', 'ще ', 'до речі ',
    'доброго ранку ', 'привіт ', 'будь ласка ', 'слухай будь ласка ',
    'мені треба ', 'мені потрібно ', 'треба ', 'треба буде ', 'мені ще треба ',
    'нагадай ', 'нагадай мені ', 'нагадай мені будь ласка ',
    'не забути ', 'не забудь ', 'запиши ', 'запиши мені ', 'запиши будь ласка ',
    'додай ', 'додай задачу ', 'додай завдання ', 'додай будь ласка ',
    'постав нагадування ', 'створи завдання ', 'можеш додати ',
    'можеш нагадати ', 'заплануй ', 'я хочу ', 'хочу ', 'хотів би ',
    'я маю ', 'маю ', 'мушу ', 'ем ', 'е-е ', 'ммм ', 'ой блін ',
    'слухай ну коротше ', 'так ну що ', 'ну і ще ', 'ой забув ',
    'ой згадав треба ', 'напевно треба ', 'мабуть ', 'взагалі треба ',
    'обовʼязково ', 'терміново ', 'в загальному треба ', 'отже ', //
  ];

  test('an opener changes nothing', () {
    check('openers', [
      for (final o in openers) ...[
        (
          '$oзавтра купити хліб',
          (List<GeminiParsedItem> r) => r.length == 1 && item(r[0], 'хліб', 1),
        ),
        (
          '$oкупити хліб завтра',
          (List<GeminiParsedItem> r) => r.length == 1 && item(r[0], 'хліб', 1),
        ),
        (
          '$oкупити хліб',
          (List<GeminiParsedItem> r) => r.length == 1 && item(r[0], 'хліб', 0),
        ),
        (
          '$oзавтра о 15 забрати посилку',
          (List<GeminiParsedItem> r) =>
              r.length == 1 && item(r[0], 'посилк', 1, 15),
        ),
        (
          '$oзавтра о пів на шосту вечора подзвонити мамі',
          (List<GeminiParsedItem> r) =>
              r.length == 1 && item(r[0], 'мам', 1, 17, 30),
        ),
        (
          '$oв суботу помити вікна і полити квіти',
          (List<GeminiParsedItem> r) =>
              r.length == 2 && item(r[0], 'вікн', 5) && item(r[1], 'квіт', 5),
        ),
        (
          '$oзавтра о 10 здати кров а о 12 забрати ключі',
          (List<GeminiParsedItem> r) =>
              r.length == 2 &&
              item(r[0], 'кров', 1, 10) &&
              item(r[1], 'ключ', 1, 12),
        ),
      ],
    ]);
  });

  test('a slip of the tongue: the last one counts', () {
    const slips = [
      ' ні ', ', ні, ', ' ой ', ' ой ні ', ', ой ні, ', ' а ні ', ' точніше ',
      ', точніше ', ' вірніше ', ' тобто ', ' ой тобто ', ' стоп ', ' ні стоп ',
      ' ні краще ', ' вибач ', ' ой вибач ', ' хоча ні ', ' чекай ',
      ' ні ні ', ' ой ні ні ', ' ні чекай ', //
    ];
    check('slips', [
      for (final s in slips) ...[
        for (final (a, b, h, m) in [
          ('о 10', 'о 11', 11, 0),
          ('о 15:00', 'о 15:30', 15, 30),
          ('о десятій', 'об одинадцятій', 11, 0),
          ('о третій', 'о четвертій', 16, 0),
          ('о 9 ранку', 'о 10 ранку', 10, 0),
          ('о 7 вечора', 'о 8 вечора', 20, 0),
          ('о пʼятій', 'о пів на шосту', 17, 30),
          ('о шостій вечора', 'о сьомій вечора', 19, 0),
        ]) ...[
          (
            'завтра $a$s$b масаж',
            (List<GeminiParsedItem> r) =>
                r.length == 1 && item(r[0], 'масаж', 1, h, m),
          ),
          (
            'завтра $a масаж$s$b',
            (List<GeminiParsedItem> r) =>
                r.length == 1 && item(r[0], 'масаж', 1, h, m),
          ),
          (
            'завтра масаж $a$s$b',
            (List<GeminiParsedItem> r) =>
                r.length == 1 && item(r[0], 'масаж', 1, h, m),
          ),
        ],
        for (final (a, b, d) in [
          ('завтра', 'післязавтра', 2),
          ('в середу', 'у четвер', 3),
          ("у п'ятницю", 'в суботу', 5),
          ('сьогодні', 'завтра', 1),
        ])
          (
            '$a$s$b здати ключі',
            (List<GeminiParsedItem> r) =>
                r.length == 1 && item(r[0], 'ключ', d),
          ),
      ],
    ]);
  });

  test('chains of three', () {
    const nouns = {
      'масаж': 'масаж', 'обід з Юлею': 'обід', 'стоматолог': 'стоматолог',
      'спортзал': 'зал', 'здати звіт': 'звіт', 'купити хліб': 'хліб',
      'забрати посилку': 'посилк', 'помити посуд': 'посуд', //
    };
    final names = nouns.keys.toList();
    final cases = <(String, bool Function(List<GeminiParsedItem>))>[];
    for (var i = 0; i < names.length; i++) {
      final a = names[i];
      final b = names[(i + 3) % names.length];
      final c = names[(i + 5) % names.length];
      final (ka, kb, kc) = (nouns[a]!, nouns[b]!, nouns[c]!);
      for (final d in {'завтра': 1, 'в суботу': 5}.entries) {
        for (final o in ['', 'так ', 'слухай ', 'в мене ']) {
          final day = o == 'в мене ' ? '${d.key} в мене' : '$o${d.key}';
          for (final sep in [' ', ', ', ' а ']) {
            cases.add((
              '$day о 10 $a$sepо 13 $b$sepо 17 $c',
              (r) =>
                  r.length == 3 &&
                  item(r[0], ka, d.value, 10) &&
                  item(r[1], kb, d.value, 13) &&
                  item(r[2], kc, d.value, 17),
            ));
          }
          for (final sep in [' ', ', ', ' а ']) {
            cases.add((
              '$day о дванадцятій $a$sepо третій $b$sepо сьомій $c',
              (r) =>
                  r.length == 3 &&
                  item(r[0], ka, d.value, 12) &&
                  item(r[1], kb, d.value, 15) &&
                  item(r[2], kc, d.value, 19),
            ));
          }
          for (final sep in [' потім ', ', потім ', ' а потім ', ' далі ']) {
            cases.add((
              '$day о 10 $a$sep$b$sep$c',
              (r) =>
                  r.length == 3 &&
                  item(r[0], ka, d.value, 10) &&
                  item(r[1], kb, d.value) &&
                  item(r[2], kc, d.value),
            ));
          }
          for (final e in [' і ввечері ', ' а ввечері ', ', ввечері ', ' ввечері ']) {
            cases.add((
              '$day о 10 $a о 13 $b$e$c',
              (r) =>
                  r.length == 3 &&
                  item(r[0], ka, d.value, 10) &&
                  item(r[1], kb, d.value, 13) &&
                  item(r[2], kc, d.value),
            ));
            cases.add((
              '$day о 10 $a потім $b$e$c',
              (r) =>
                  r.length == 3 &&
                  item(r[0], ka, d.value, 10) &&
                  item(r[1], kb, d.value) &&
                  item(r[2], kc, d.value),
            ));
          }
        }
      }
      for (final sep in [' ', ', ', ' а ']) {
        cases.add((
          'завтра $a$sepв середу $b$sepв суботу $c',
          (r) =>
              r.length == 3 &&
              item(r[0], ka, 1) &&
              item(r[1], kb, 2) &&
              item(r[2], kc, 5),
        ));
        cases.add((
          'завтра о 10 $a$sepв середу о 12 $b$sepв суботу о 14 $c',
          (r) =>
              r.length == 3 &&
              item(r[0], ka, 1, 10) &&
              item(r[1], kb, 2, 12) &&
              item(r[2], kc, 5, 14),
        ));
      }
    }
    check('chains', cases);
  });

  test('small talk adds nothing', () {
    const who = {
      'він': 'в', 'мій брат': 'в', 'кіт': 'в', 'вона': 'ла', 'мама': 'ла',
      'сусідка': 'ла', 'вони': 'ли', 'діти': 'ли', 'ми': 'ли', //
    };
    const did = [
      'поїха* додому', 'прийш*', 'купи* машину', 'зроби* уроки', 'засну*',
      'забу* ключі', 'приготува* обід', 'дзвони* вранці', //
    ];
    const does = {
      'він': 'є', 'мама': 'є', 'кіт': 'є', 'діти': 'ють', 'вони': 'ють',
      'сусіди': 'ють', //
    };
    const now3 = ['співа*', 'працю*', 'гуля* в парку', 'чита* книгу', 'чека*'];
    const feel = [
      'холодно', 'спекотно', 'нудно', 'весело', 'сумно', 'тихо', 'темно',
      'страшно', 'смачно', 'цікаво', //
    ];
    String past(String v, String end) => v == 'прийш*'
        ? (end == 'в' ? 'прийшов' : 'прийш$end')
        : v.replaceAll('*', end);
    check('talk', [
      for (final text in [
        for (final w in who.entries)
          for (final v in did)
            for (final t in ['', 'вчора ', 'сьогодні '])
              '$t${w.key} ${past(v, w.value)}',
        for (final w in does.entries)
          for (final v in now3)
            for (final t in ['', 'зараз ', 'знову '])
              '$t${w.key} ${v.replaceAll('*', w.value)}',
        for (final f in feel)
          for (final p in ['', 'мені ', 'сьогодні ', 'тут ', 'дуже ', 'як ', 'сьогодні дуже '])
            '$p$f',
        for (final q in ['де', 'коли', 'чому', 'хто', 'скільки', 'який', 'як'])
          for (final r in ['мій телефон', 'ти був', 'це коштує', 'він прийде'])
            '$q $r?',
      ])
        (text, (List<GeminiParsedItem> r) => r.isEmpty),
    ]);
  });

  bool due(GeminiParsedItem i, String word, int day) =>
      i.title.toLowerCase().contains(word) &&
      i.type == 'task' &&
      i.deadline != null &&
      LogicalDateHelper.formatKey(i.deadline!) ==
          LogicalDateHelper.formatKey(DateTime(2027, 1, 4 + day));
  bool habit(GeminiParsedItem i, String word, List<int> days) =>
      i.title.toLowerCase().contains(word) &&
      i.type == 'habit' &&
      '${i.repeatDays ?? [1, 2, 3, 4, 5, 6, 7]}' == '$days';

  test('a mix of kinds in one phrase', () {
    final kinds = <(String, bool Function(GeminiParsedItem))>[
      ("до п'ятниці здати звіт", (i) => due(i, 'звіт', 4)),
      ('оплатити рахунок до 20 січня', (i) => due(i, 'рахун', 16)),
      ('щодня пити воду', (i) => habit(i, 'вод', [1, 2, 3, 4, 5, 6, 7])),
      ('кожен вівторок басейн', (i) => habit(i, 'басейн', [2])),
      ('завтра о 15 зустріч з Олею', (i) => item(i, 'зустріч', 1, 15)),
      ('в суботу о 10 ранку манікюр', (i) => item(i, 'манікюр', 5, 10)),
      ('в середу купити корм', (i) => item(i, 'корм', 2)),
      ('післязавтра забрати пальто', (i) => item(i, 'пальт', 2)),
      ('сьогодні помити вікна', (i) => item(i, 'вікн', 0)),
      ('через годину вимкнути піч', (i) => item(i, 'піч', 0, 6, 10)),
      ('15 січня поїхати до бабусі', (i) => item(i, 'бабус', 11)),
    ];
    check('mixes', [
      for (final a in kinds)
        for (final b in kinds)
          if (a.$1 != b.$1)
            for (final sep in [', ', ' і ', ' а ', ' потім ', '. ', ' а ще '])
              (
                '${a.$1}$sep${b.$1}',
                (List<GeminiParsedItem> r) =>
                    r.length == 2 && a.$2(r[0]) && b.$2(r[1]),
              ),
    ]);
  });

  test('Russian and English', () {
    const ruDays = {
      'завтра': 1, 'послезавтра': 2, 'во вторник': 1, 'в среду': 2,
      'в четверг': 3, 'в пятницу': 4, 'в субботу': 5, 'в воскресенье': 6,
      '15 января': 11, //
    };
    const ruTimes = {
      '': null, 'в 15:30': (15, 30), 'в 10': (10, 0), 'в девять утра': (9, 0),
      'в семь вечера': (19, 0), 'в три часа дня': (15, 0),
      'в десять тридцать': (10, 30), 'в пол восьмого вечера': (19, 30),
      'в двенадцать': (12, 0), 'в пять': (17, 0), //
    };
    const ruWhat = {
      'позвонить маме': 'мам', 'купить хлеб и молоко': 'хлеб',
      'встреча с Олегом': 'олег', 'забрать посылку': 'посыл',
      'тренировка': 'тренир', 'сдать кровь': 'кров', //
    };
    const enDays = {
      'tomorrow': 1, 'on Tuesday': 1, 'on Wednesday': 2, 'on Friday': 4,
      'on Saturday': 5, 'on January 15': 11, //
    };
    const enTimes = {
      '': null, 'at 3 pm': (15, 0), 'at 10 am': (10, 0), 'at 7:30 pm': (19, 30),
      'at 12:15': (12, 15), 'at half past two': (14, 30), 'at noon': (12, 0), //
    };
    const enWhat = {
      'call Anna': 'anna', 'meeting with Tom': 'tom', 'pick up Kate': 'kate',
      'lunch with Sam': 'sam', 'pay Bob': 'bob', //
    };
    check('ru', [
      for (final d in ruDays.entries)
        for (final t in ruTimes.entries)
          for (final w in ruWhat.entries)
            for (final text in [
              '${d.key} ${t.key} ${w.key}',
              '${w.key} ${d.key} ${t.key}',
              'надо ${d.key} ${t.key} ${w.key}',
            ])
              (
                text.replaceAll(RegExp(r'\s+'), ' ').trim(),
                (List<GeminiParsedItem> r) =>
                    r.length == 1 &&
                    item(r[0], w.value, d.value, t.value?.$1, t.value?.$2 ?? 0),
              ),
    ]);
    check('en', [
      for (final d in enDays.entries)
        for (final t in enTimes.entries)
          for (final w in enWhat.entries)
            for (final text in [
              '${w.key} ${d.key} ${t.key}',
              '${w.key} ${t.key} ${d.key}',
              'I need to ${w.key} ${d.key} ${t.key}',
              'remind me about ${w.key} ${d.key} ${t.key}',
            ])
              (
                text.replaceAll(RegExp(r'\s+'), ' ').trim(),
                (List<GeminiParsedItem> r) =>
                    r.length == 1 &&
                    item(r[0], w.value, d.value, t.value?.$1, t.value?.$2 ?? 0),
              ),
    ]);
  });

  test('habits in Russian and English', () {
    const all = [1, 2, 3, 4, 5, 6, 7];
    const ru = {
      'каждый день': all, 'ежедневно': all, 'каждое утро': all,
      'каждый вечер': all, 'каждый понедельник': [1], 'каждый вторник': [2],
      'каждую среду': [3], 'каждый четверг': [4], 'каждую пятницу': [5],
      'каждую субботу': [6], 'каждое воскресенье': [7], 'по средам': [3],
      'по понедельникам и четвергам': [1, 4], 'по будням': [1, 2, 3, 4, 5],
      'по выходным': [6, 7], //
    };
    const ruCount = {
      'раз в неделю': 1, 'два раза в неделю': 2, 'три раза в неделю': 3,
      'дважды в неделю': 2, 'трижды в неделю': 3, 'каждую неделю': 1,
      'пять раз в неделю': 5, //
    };
    const ruWhat = {
      'пить воду': 'вод', 'бассейн': 'бассейн', 'звонить бабушке': 'бабуш',
      'делать зарядку': 'заряд', //
    };
    const en = {
      'every day': all, 'daily': all, 'every morning': all,
      'every night': all, 'every Monday': [1], 'every Tuesday': [2],
      'on Wednesdays': [3], 'every Friday': [5], 'on weekdays': [1, 2, 3, 4, 5],
      'on Mondays and Thursdays': [1, 4], 'every weekend': [6, 7], //
    };
    const enCount = {
      'once a week': 1, 'twice a week': 2, 'three times a week': 3,
      '4 times a week': 4, 'every week': 1, //
    };
    const enWhat = {'call Anna': 'anna', 'pay Bob': 'bob', 'meet Tom': 'tom'};
    Iterable<(String, bool Function(List<GeminiParsedItem>))> of(
      Map<String, List<int>> often,
      Map<String, int> count,
      Map<String, String> what,
      List<String> at,
    ) sync* {
      for (final w in what.entries) {
        for (final a in at) {
          for (final o in often.entries) {
            for (final text in ['${o.key} ${w.key}$a', '${w.key} ${o.key}$a']) {
              yield (
                text,
                (r) => r.length == 1 && habit(r[0], w.value, o.value),
              );
            }
          }
          for (final c in count.entries) {
            for (final text in ['${c.key} ${w.key}$a', '${w.key} ${c.key}$a']) {
              yield (
                text,
                (r) =>
                    r.length == 1 &&
                    r[0].type == 'habit' &&
                    r[0].timesPerWeek == c.value &&
                    r[0].title.toLowerCase().contains(w.value),
              );
            }
          }
        }
      }
    }

    check('ru habits', of(ru, ruCount, ruWhat, ['', ' в 19:00', ' в семь утра']));
    check('en habits', of(en, enCount, enWhat, ['', ' at 7 pm']));
  });

  test('long speech: every mark starts an item', () {
    final said = <(String, bool Function(GeminiParsedItem))>[
      ("до п'ятниці здати звіт", (i) => due(i, 'звіт', 4)),
      ('до неділі прибрати гараж', (i) => due(i, 'гараж', 6)),
      ('щодня пити воду', (i) => habit(i, 'вод', [1, 2, 3, 4, 5, 6, 7])),
      ('кожен вівторок басейн', (i) => habit(i, 'басейн', [2])),
      ('по суботах прибирання', (i) => habit(i, 'прибиран', [6])),
      ('завтра о 15 зустріч з Олею', (i) => item(i, 'зустріч', 1, 15)),
      ('завтра купити квиток', (i) => item(i, 'квит', 1)),
      ('в суботу о 10 ранку манікюр', (i) => item(i, 'манікюр', 5, 10)),
      ('в середу купити корм', (i) => item(i, 'корм', 2)),
      ('через годину вимкнути піч', (i) => item(i, 'піч', 0, 6, 10)),
      ('через дві години забрати дитину', (i) => item(i, 'дитин', 0, 7, 10)),
      ('15 січня поїхати до бабусі', (i) => item(i, 'бабус', 11)),
    ];
    final dated = said.skip(5).toList();
    check('long', [
      // An evening habit must not move the next time to the evening.
      for (final e in ['щовечора', 'кожного вечора', 'щоранку', 'щодня'])
        for (final j in [' ', ' і ', ', ', ' а '])
          for (final h in [9, 10, 11])
            (
              '$e йога$jзавтра о $h масаж',
              (List<GeminiParsedItem> r) =>
                  r.length == 2 &&
                  r[0].type == 'habit' &&
                  item(r[1], 'масаж', 1, h),
            ),
      // A thing with no date first, then dated ones.
      for (var a = 0; a < dated.length; a++)
        for (var b = 0; b < dated.length; b++)
          if (a != b)
            (
              'помити посуд ${dated[a].$1} ${dated[b].$1}',
              (List<GeminiParsedItem> r) =>
                  r.length == 3 &&
                  item(r[0], 'посуд', 0) &&
                  dated[a].$2(r[1]) &&
                  dated[b].$2(r[2]),
            ),
      // The date closes each item.
      for (final (d1, n1) in [('завтра', 1), ('в суботу', 5), ('в середу', 2)])
        for (final (d2, n2) in [('у четвер', 3), ('15 січня', 11), ('післязавтра', 2)])
          (
            'помити посуд $d1 забрати посилку $d2',
            (List<GeminiParsedItem> r) =>
                r.length == 2 &&
                item(r[0], 'посуд', n1) &&
                item(r[1], 'посилк', n2),
          ),
      for (var a = 0; a < said.length; a++)
        for (var b = 0; b < said.length; b++)
          for (final step in [1, 4])
            if (a != b && (b + step) % said.length != a)
              for (final (s1, s2) in [(' ', ' '), (' ', ' і '), (', ', ' '), (' а ', ' а потім ')])
                (
                  '${said[a].$1}$s1${said[b].$1}$s2${said[(b + step) % said.length].$1}',
                  (List<GeminiParsedItem> r) =>
                      r.length == 3 &&
                      said[a].$2(r[0]) &&
                      said[b].$2(r[1]) &&
                      said[(b + step) % said.length].$2(r[2]),
                ),
    ]);
  });

  test('any mix of words is parsed without an error', () {
    final words = <String>[
      for (final f in Directory('test/voice_eval').listSync())
        if (f.path.endsWith('.json'))
          for (final c in loadCases(f.path).cases) ...c.text.split(' '),
    ];
    final rnd = Random(7);
    for (var i = 0; i < 4000; i++) {
      final text = [
        for (var n = rnd.nextInt(14) + 1; n > 0; n--)
          words[rnd.nextInt(words.length)],
      ].join(' ');
      expect(
        () => GeminiVoiceService.parseOfflineUkrainian(text, targetUiLang: 'uk'),
        returnsNormally,
        reason: text,
      );
    }
  });

  test('random chains of three to five things', () {
    // Phrase -> a part of the title; verbs with an object, then events.
    const verbs = {
      'купити хліб': 'хліб', 'помити посуд': 'посуд', 'забрати посилку': 'посилк',
      'подзвонити мамі': 'мам', 'здати звіт': 'звіт', 'полити квіти': 'квіт',
      'випрати штори': 'штор', 'погодувати кота': 'кот', 'оплатити рахунок': 'рахун',
      'викликати майстра': 'майстр', 'приготувати вечерю': 'вечер',
      'відвезти документи': 'докум', 'зібрати валізу': 'валіз',
      'прибрати кухню': 'кухн', 'купити молоко і сир': 'молок',
      'привітати Лесю': 'лес', 'вигуляти собаку': 'собак', //
    };
    const events = {
      'обід з Юлею': 'обід', 'масаж': 'масаж', 'стоматолог': 'стоматолог',
      'нарада': 'нарад', 'спортзал': 'зал', 'дзвінок з клієнтом': 'дзвін',
      'манікюр': 'манікюр', 'басейн': 'басейн', 'концерт': 'концерт',
      'репетитор': 'репетитор', 'зустріч з Олегом': 'зустріч',
      'кіно': 'кіно', 'прогулянка': 'прогулян', 'тренування': 'трен',
      'гості': 'гост', 'ринок': 'рин', 'хор': 'хор', 'шахи': 'шах',
      'аптека': 'аптек', 'баня': 'бан', 'суд': 'суд', 'танці': 'танц',
      'кава з Лідою': 'кав', 'прибирання': 'прибиран', //
    };
    const starts = {
      'завтра ': 1, 'в суботу ': 5, 'сьогодні ': 0, 'слухай завтра ': 1,
      'так у вівторок ': 1, 'ну коротше завтра ': 1, 'завтра в мене ': 1,
      'післязавтра ': 2, //
    };
    const spoken = {
      9: 'о дев\'ятій', 10: 'о десятій', 11: 'об одинадцятій',
      12: 'о дванадцятій', 13: 'о першій', 14: 'о другій', 15: 'о третій',
      16: 'о четвертій', 17: 'о п\'ятій', 18: 'о шостій', 19: 'о сьомій',
      20: 'о восьмій', 21: 'о двадцять першій', //
    };
    final rnd = Random(11);
    T pick<T>(List<T> l) => l[rnd.nextInt(l.length)];
    final cases = <(String, bool Function(List<GeminiParsedItem>))>[];
    for (var n = 0; n < 3000; n++) {
      final start = pick(starts.entries.toList());
      final count = 3 + rnd.nextInt(3);
      final text = StringBuffer(start.key);
      final want = <(String, int?)>[];
      final used = <String>{};
      var hour = 8;
      var evening = false;
      var lastVerb = false;
      for (var k = 0; k < count; k++) {
        final verb = rnd.nextBool();
        final pool = (verb ? verbs : events).entries
            .where((e) => !used.contains(e.value))
            .toList();
        final e = pick(pool);
        used.add(e.value);
        final timed = hour < 19 && !evening && rnd.nextInt(3) > 0;
        if (timed) {
          hour += 1 + rnd.nextInt(2);
          // "купити хліб о 18 забрати сина", "концерт о 14 купити хліб":
          // two meanings, so a joint.
          final joints = want.isNotEmpty &&
                  want.last.$2 == null &&
                  (lastVerb || verb)
              ? [', ', ' а ', ' потім ', '. ']
              : [' ', ', ', ' і ', ' а ', ' потім ', '. '];
          if (k > 0) text.write(pick(joints));
          text.write('${rnd.nextInt(3) == 0 ? spoken[hour] : 'о $hour'} ${e.key}');
          want.add((e.value, hour));
        } else {
          final late = !evening && k == count - 1 && rnd.nextBool();
          if (late) {
            evening = true;
            if (k > 0) text.write(pick([' і ', ', ', ' а ', ' ']));
            text.write('ввечері ');
          } else if (k > 0) {
            text.write(verb
                ? pick([', ', ' і ', ' потім ', ' а потім '])
                : pick([' потім ', ' а потім ', ', потім ']));
          }
          text.write(e.key);
          want.add((e.value, null));
        }
        lastVerb = verb;
      }
      cases.add((
        text.toString(),
        (r) =>
            r.length == want.length &&
            [
              for (var i = 0; i < r.length; i++)
                item(r[i], want[i].$1, start.value, want[i].$2),
            ].every((x) => x),
      ));
    }
    check('random chains', cases);
  });
}
