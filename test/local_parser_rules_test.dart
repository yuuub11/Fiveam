import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/fast_ukrainian_voice_parser.dart';
import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';
import 'package:daily_tracker_app/data/services/voice_rules.dart';
import 'package:flutter_test/flutter_test.dart';

// Rules agreed with the user on 2026-12-21. Now: Monday 2026-12-21 10:00.
void main() {
  setUp(() => LogicalDateHelper.clock = () => DateTime(2026, 12, 21, 10));
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  List<GeminiParsedItem> parse(String s) => FastUkrainianVoiceParser.parse(s);

  test('each timed action is its own piece', () {
    expect(
      FastUkrainianVoiceParser.splitByTimes(
        'о 16:30 англійська, о 18 тренування',
      ),
      ['о 16:30 англійська', 'о 18 тренування'],
    );
    expect(
      FastUkrainianVoiceParser.splitByTimes('зустріч з Іваном і Петром о 9:30'),
      ['зустріч з Іваном і Петром о 9:30'],
    );
  });

  test('a list without a time stays one task', () {
    expect(parse('купити сир, масло і каву').single.type, 'task');
  });

  test('a date at the start applies to every item', () {
    expect(
      FastUkrainianVoiceParser.leadingDate('Добавь завтра в зал'),
      'завтра',
    );
    expect(FastUkrainianVoiceParser.leadingDate('в зал завтра'), isNull);
    final items = parse('завтра в зал о 15:00 і почитати книгу о 18:00');
    expect(items.map((i) => i.logicalDate), ['2026-12-22', '2026-12-22']);
  });

  test('a date next to an item applies to it only', () {
    final items = parse('сьогодні о 19 тренування, завтра о 19 тренування');
    expect(items.map((i) => i.logicalDate), ['2026-12-21', '2026-12-22']);
  });

  test('deadlines', () {
    final today = DateTime(2026, 12, 21);
    DateTime? due(String s) =>
        FastUkrainianVoiceParser.deadlineIn(s, today)?.due;
    expect(due('до пʼятниці'), DateTime(2026, 12, 25, 23, 59));
    expect(due('до понеділка'), DateTime(2026, 12, 28, 23, 59));
    expect(due('до 25-го'), DateTime(2026, 12, 25, 23, 59));
    expect(due('до 5-го'), DateTime(2027, 1, 5, 23, 59));
    expect(due('до кінця тижня'), DateTime(2026, 12, 27, 23, 59));
    expect(due('до кінця місяця'), DateTime(2026, 12, 31, 23, 59));
    expect(due('by Friday'), DateTime(2026, 12, 25, 23, 59));
    expect(due('до 18:00'), isNull);
    final i = parse('здати ДЗ з математики до пʼятниці').single;
    expect(i.type, 'kpi_task');
    expect(i.title.toLowerCase(), isNot(contains('пʼятниці')));
  });

  test('repetition makes a habit without the word "звичка"', () {
    for (final s in [
      'щодня пити воду',
      'кожен понеділок прибирання',
      'по буднях зарядка о 7',
    ]) {
      expect(parse(s).single.type, 'habit', reason: s);
    }
    expect(parse('кожен понеділок прибирання').single.title, 'Прибирання');
    expect(VoiceRules.habitSchedule('двічі на тиждень йога').timesPerWeek, 2);
  });

  test('today\'s weekday: today until its time passes (AI path too)', () {
    expect(parse('в понеділок о 11 нарада').single.logicalDate, '2026-12-21');
    expect(
      parse('в понеділок о 9 ранку нарада').single.logicalDate,
      '2026-12-28',
    );
    final ai = GeminiParsedItem(
      type: 'scheduled_event',
      title: 'Нарада',
      logicalDate: '2026-12-21',
      scheduledTime: DateTime(2026, 12, 21, 9),
    );
    final out = VoiceRules.normalize(
      ai,
      transcript: 'в понеділок о 9 ранку нарада',
    );
    expect(out.scheduledTime, DateTime(2026, 12, 28, 9));
  });

  test('a habit keeps its days, times a week and time', () {
    final sat = parse('кожну суботу о 10 футбол').single;
    expect(sat.repeatDays, [6]);
    expect(sat.scheduledTime?.hour, 10);
    final yoga = parse('двічі на тиждень йога').single;
    expect(yoga.type, 'habit');
    expect(yoga.timesPerWeek, 2);
  });

  test('exact dates', () {
    expect(parse('25 грудня о 17:00 корпоратив').single.logicalDate,
        '2026-12-25');
    expect(parse('5 січня о 10 візит').single.logicalDate, '2027-01-05');
    expect(parse('наступної пʼятниці о 10 візит').single.logicalDate,
        '2027-01-01');
  });

  test('"о 9 пара" is 09:00; "на 2 пару" is class 2', () {
    expect(parse('о 9 пара').single.scheduledTime?.hour, 9);
    expect(parse('на 2 пару лаба').single.pairNumber, 2);
  });

  group('a time the AI made up from "ввечері"', () {
    List<GeminiParsedItem> guard(String text, String title, DateTime at) =>
        GeminiVoiceService.enforceRoutingGuard([
          GeminiParsedItem(
            type: 'scheduled_event',
            title: title,
            logicalDate: LogicalDateHelper.formatKey(at),
            scheduledTime: at,
          ),
        ], text);

    test('is dropped, the day stays', () {
      for (final (text, title, at) in [
        ('в середу ввечері приготувати вечерю', 'Приготувати вечерю',
            DateTime(2026, 12, 23, 18)),
        ('завтра зранку купити каву, а ввечері сходити в кіно', 'Купити каву',
            DateTime(2026, 12, 22, 8)),
        ('завтра о 9 пара, о 13 обід з Олею, ввечері почитати', 'Почитати',
            DateTime(2026, 12, 22, 19)),
      ]) {
        final out = guard(text, title, at).single;
        expect(out.type, 'task', reason: text);
        expect(out.scheduledTime, isNull, reason: text);
        expect(out.logicalDate, LogicalDateHelper.formatKey(at), reason: text);
      }
    });

    test('a said time stays', () {
      for (final (text, title, at) in [
        ('завтра о 7 вечора вечеря', 'Вечеря', DateTime(2026, 12, 22, 19)),
        ('завтра о сьомій вечора вечеря', 'Вечеря', DateTime(2026, 12, 22, 19)),
        ('завтра ввечері о пів на восьму вечеря', 'Вечеря',
            DateTime(2026, 12, 22, 19, 30)),
        ('завтра о 9 пара, о 13 обід з Олею, ввечері почитати', 'Пара',
            DateTime(2026, 12, 22, 9)),
      ]) {
        expect(guard(text, title, at).single.scheduledTime, at, reason: text);
      }
    });
  });

  test('real speech of the user: no "там", "у мене", "я буду" in titles', () {
    LogicalDateHelper.clock = () => DateTime(2026, 12, 22, 12);
    addTearDown(() => LogicalDateHelper.clock = DateTime.now);
    final items = GeminiVoiceService.parseOfflineUkrainian(
      'ну там в 6 я буду грати в баскетбол потім там на 10 у мене зустріч '
      'потім я хочу бігати кожен день наприклад там з математики в мене треба '
      'зробити практичну номер 2 по фізиці треба буде захиститися в понеділок '
      'на 5-й парі також мені потрібно пройти курс в GitHub',
      targetUiLang: 'uk',
    );
    expect(
      [for (final i in items) '${i.type}: ${i.title}'],
      [
        'scheduled_event: Грати в баскетбол',
        'scheduled_event: Зустріч',
        'habit: Бігати',
        'kpi_task: З математики зробити практичну номер 2',
        'kpi_task: По фізиці захиститися',
        'task: Пройти курс в GitHub',
      ],
    );
    expect(items[0].scheduledTime, DateTime(2026, 12, 22, 18));
    expect(items[4].logicalDate, '2026-12-28');
    expect(items[4].scheduledTime, DateTime(2026, 12, 28, 16, 10));
  });
}
