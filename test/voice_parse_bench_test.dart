import 'dart:io';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/fast_ukrainian_voice_parser.dart';
import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Throwaway benchmark for the offline voice parser. Skipped unless
/// VOICE_BENCH_OUT is set to a file path: it then writes the timing and a
/// full dump of every parse result, so a before/after diff proves the output
/// did not change.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final outPath = Platform.environment['VOICE_BENCH_OUT'];

  test('voice parser benchmark and output dump', () {
    LogicalDateHelper.clock = () => DateTime(2026, 12, 3, 12);
    addTearDown(() => LogicalDateHelper.clock = DateTime.now);

    const corpus = [
      'купити молоко',
      'подзвонити мамі о 18:30',
      'зустріч з командою завтра о 10',
      'здати звіт через 3 дні',
      'тренування в понеділок о 7 вечора',
      'прочитати книгу до 5 грудня',
      'нагадай випити воду через 2 години',
      'лабораторна з фізики післязавтра',
      'прибрати кімнату, потім помити посуд о 9',
      'записатися до лікаря на 4 число',
      'buy milk',
      'call mom at 6:15 pm',
      'team meeting tomorrow at 10',
      'finish the report in 4 days',
      'gym on monday at 7 pm',
      'звичка пити воду щодня',
      'пара з алгоритмів о 10:25',
      'ДЗ з математики до п ятниці',
      'Дивись, додай, щоб було... В плані на день Мені вже потрібно Завтра сходити до магазину сьогодні З мамою прогулятись Потім В плані на день до магазину мені потрібно сходити о восьмій, з мамою прогулятись о сьомій.',
      'в задачах мені потрібно доробити табличку дерев\'яну, а на сьогодні завтра мені потрібно полагодити ліхтарик, а на цей тиждень мені потрібно доробити програму.',
      'I need to finish the lab report by Friday, and call the dentist at 3 pm',
      'Прочитати розділ 3 з книги',
      'кожен день о 8 ранку випити склянку води',
      'something completely unrelated to any category xyz qwerty',
      '',
      '   ',
      'о 8 вечора купити хліб',
      'з 3 до 5 робота',
      'з 10:00 до 11:30 лекція з фізики',
      'з 10 по 20 сторінку читати',
      '10-11 зустріч',
      'at 8 pm call mom',
      'at 8 call mom',
      'о восьмій вечора зустріч',
      'о восьмій дзвонити',
      'пів на восьму тренування',
      'пів восьмої випити кави',
      'без чверті вісім потяг',
      'чверть на дев\'яту ранок',
      'на першу пару алгоритми',
      '2 пара фізика',
      '3-я пара лабораторна',
      'купити 2 пари шкарпеток',
      'через 3 години дзвінок',
      'через пів години чай',
      'через 20 хвилин душ',
      'через годину пошта',
      'in 2 hours water',
      'о 14.30 обід',
      'до 15.11 здати звіт',
      '12.05 нарада',
      'о 9 ранку бігти',
      'у вівторок о 16:45 біжу',
      'в середу о 9 тренування',
      'в п\'ятницю звичка читати',
      'на два дні поїздка',
      'у першу чергу пошта',
      'о 25:99 тест',
      'ДЗ 3 лаба з фізики о 10:25',
      'лаба з хімії до п ятниці',
      'Завтра о 10 ранку, післязавтра о 18 вечора, потім через тиждень',
      'нагадай мені о 8 годині випити ліки',
      'кожен день о 6:30 зарядка',
      'todo: call dentist at 3 pm tomorrow',
      'ЗУСТРІЧ З КОМАНДОЮ О ВОСЬМІЙ',
    ];

    const reps = 400;

    // Warm up: compiles lazy top-level regexes before timing.
    for (final p in corpus) {
      FastUkrainianVoiceParser.parse(p);
    }

    final samples = <double>[];
    for (var pass = 0; pass < 5; pass++) {
      final sw = Stopwatch()..start();
      for (var r = 0; r < reps; r++) {
        for (final p in corpus) {
          FastUkrainianVoiceParser.parse(p);
        }
      }
      sw.stop();
      samples.add(sw.elapsedMicroseconds / (reps * corpus.length));
    }
    samples.sort();
    // ignore: avoid_print
    print('BENCH us_per_parse best=${samples.first.toStringAsFixed(1)} '
        'median=${samples[2].toStringAsFixed(1)} '
        'all=${samples.map((e) => e.toStringAsFixed(0)).join(',')}');

    double timeIt(void Function(String) f) {
      final s = <double>[];
      for (var pass = 0; pass < 5; pass++) {
        final sw = Stopwatch()..start();
        for (var r = 0; r < reps; r++) {
          for (final p in corpus) {
            f(p);
          }
        }
        sw.stop();
        s.add(sw.elapsedMicroseconds / (reps * corpus.length));
      }
      s.sort();
      return s.first;
    }

    // ignore: avoid_print
    print('BENCH split_only best=${timeIt(FastUkrainianVoiceParser.splitCompoundText).toStringAsFixed(1)} '
        'localize_uk=${timeIt((p) => FastUkrainianVoiceParser.localizeTitleForUi(p, 'uk')).toStringAsFixed(1)} '
        'localize_en=${timeIt((p) => FastUkrainianVoiceParser.localizeTitleForUi(p, 'en')).toStringAsFixed(1)}');

    if (outPath != null) {
      final buf = StringBuffer();
      final templates = [
        'купити молоко', 'подзвонити мамі о {h}:{m}', 'зустріч з командою завтра о {h}',
        'здати звіт через {n} дні', 'тренування в понеділок о {h}:{m}',
        'прочитати книгу до {n} грудня', 'нагадай випити воду через {n} годин',
        'лабораторна з фізики післязавтра', 'прибрати кімнату, потім помити посуд о {h}',
        'записатися до лікаря на {n} число', 'buy milk', 'call mom at {h}:{m}',
        'team meeting tomorrow at {h}', 'finish the report in {n} days',
        'gym on monday at {h}:{m} pm',
        'пара {n} лабораторна о {h}', 'з {h} до {n} зустріч', 'пів на {h} чай',
        'чверть на {h} дзвінок', 'без чверті {h} бус', 'у {h} годин {n} хвилин спати',
        'at {h}:{m} am standup', 'через {n} дня, о {h} годині',
      ];
      final generated = <String>[];
      var gi = 0;
      while (generated.length < 1500) {
        for (final t in templates) {
          final h = 1 + gi % 12;
          final m = (gi * 13 % 60).toString().padLeft(2, '0');
          final n = 1 + gi % 9;
          generated.add(t
              .replaceAll('{h}', '$h')
              .replaceAll('{m}', m)
              .replaceAll('{n}', '$n'));
          gi++;
        }
      }
      for (final p in [...corpus, ...generated]) {
        buf.writeln('## $p');
        final items = FastUkrainianVoiceParser.parse(p);
        buf.writeln('skipped=${FastUkrainianVoiceParser.skippedBeyondWindow}');
        for (final GeminiParsedItem it in items) {
          buf.writeln([
            it.type,
            it.title,
            it.scheduledTime?.toIso8601String(),
            it.deadline?.toIso8601String(),
            it.durationMinutes,
            it.alarmRequired,
            it.category,
            it.logicalDate,
            it.priority,
            it.subjectName,
            it.lessonType,
            it.dayOfWeek,
            it.weekNumber,
            it.endTimeStr,
            it.pairNumber,
            it.isWeekly,
          ].join(' | '));
        }
      }
      File(outPath).writeAsStringSync(buf.toString());
    }
  }, skip: outPath == null ? 'benchmark: set VOICE_BENCH_OUT' : false);
}
