import 'dart:convert';
import 'dart:io';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

List<GeminiParsedItem> run(String text, {DateTime? at, String lang = 'uk'}) {
  if (at != null) LogicalDateHelper.clock = () => at;
  return GeminiVoiceService.parseOfflineUkrainian(text, targetUiLang: lang);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => LogicalDateHelper.clock = () => DateTime(2026, 11, 4, 15, 18));
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  const list = '1. Оформити протокол ЛР_Гальванічний елемент, Схема досліду\n'
      '2 Підготувати ЛР-16_Визначення ЕРС\n'
      '3.Виконати ДЗ тема 2.10 Електроліз дві задачі (Зразок 11.4 та 8.4 або 7.1)';
  const titles = [
    'Оформити протокол ЛР Гальванічний елемент, Схема досліду',
    'Підготувати ЛР-16 Визначення ЕРС',
    'Виконати ДЗ тема 2.10 Електроліз дві задачі (Зразок 11.4 та 8.4 або 7.1)',
  ];

  test('a list with broken numbers keeps every task and its text', () {
    for (final text in [
      list,
      list.replaceAll('\n', ' '),
      'НОВЕ ЗАВДАННЯ!!!\n$list',
      'НОВЕ ЗАВДАНННЯ\n\n$list',
    ]) {
      final items = run(text);
      expect(items.map((i) => i.title), titles, reason: text);
      expect(items.map((i) => i.subjectName).toSet(), {'Хімія'}, reason: text);
      expect(items.every((i) => i.scheduledTime == null), isTrue, reason: text);
    }
    expect(run('1. оформити протокол ЛР17-Корозія\n2. ДЗ 2.11').map((i) => i.type).toSet(), {'kpi_task'});
    expect(run('1️⃣ Оформити ЛР 6\n2️⃣ Виконати ДЗ 2.12\nФізика').map((i) => (i.title, i.subjectName)),
        [('Оформити ЛР 6', 'Загальна фізика'), ('Виконати ДЗ 2.12', 'Загальна фізика')]);
  });

  test('a deadline line belongs to the work before it', () {
    final friday = DateTime(2026, 11, 6, 8);
    expect(run("$list\nдедлайн п'ятниця 8-00").map((i) => i.deadline).toSet(), {friday});
    final file = run("Файл: Тест_по_лекції_корозія.doc\n\nдедлайн п'ятниця 8-00").single;
    expect((file.title, file.deadline), ('Тест по лекції корозія', friday));
  });

  test('a short message gives one task with its day and hour', () {
    for (final (text, at, title, due) in [
      ("дедлайн п'ятниця 8-00", DateTime(2026, 11, 4, 10), 'Дедлайн', DateTime(2026, 11, 6, 8)),
      ('дедлайн  тесту четвер 23-00', DateTime(2026, 11, 18, 10), 'Дедлайн тесту', DateTime(2026, 11, 19, 23)),
      ('Завдання для мкр2 розіслала. Делайн середа 23-00', DateTime(2026, 11, 23, 17), 'Завдання для МКР2',
        DateTime(2026, 11, 25, 23)),
      ('Захист4 розіслала. Працюйте дедлайн вівторок 23-00', DateTime(2026, 12, 7, 11), 'Захист4',
        DateTime(2026, 12, 8, 23)),
      ('Вітаю групи середи , Підготуйте на завтра ЛР 9 Розчини!!!', DateTime(2026, 11, 16, 12),
        'Підготуйте ЛР 9 Розчини', DateTime(2026, 11, 17, 23, 59)),
      ('Нагадую, що для всіх бригад кінцевий термін здачі двох розділів РГР  \n14 грудня.', DateTime(2026, 12, 1, 15),
        'Для всіх бригад кінцевий термін здачі двох розділів РГР', DateTime(2026, 12, 14, 23, 59)),
      ('Третій тест відкритий до 23.59', DateTime(2026, 11, 5, 21), 'Третій тест відкритий',
        DateTime(2026, 11, 5, 23, 59)),
      ('Четвер 5.10 о 18:00 до 23:00 будуть відкриті три тести', DateTime(2026, 11, 2, 9),
        'Будуть відкриті три тести', DateTime(2026, 11, 5, 23)),
      ('Відповіді в теку в Класрум (уже є, закриється о 15.55). Щасти!', DateTime(2026, 12, 7, 14),
        'Відповіді в теку в Класрум', DateTime(2026, 12, 7, 15, 55)),
      ('Добрий день.\n\nСкоро кінець модуля.\nРоботи приймаються до 12:00 у п’ятницю, 27 листопада.',
        DateTime(2026, 11, 23, 10), 'Роботи приймаються', DateTime(2026, 11, 27, 12)),
      ('Добрий день!\nДедлайн відпрацювань поки 30.11.2026 23:59*\nГарного вечора!', DateTime(2026, 11, 25, 20),
        'Дедлайн відпрацювань', DateTime(2026, 11, 30, 23, 59)),
      ('Доброго ранку! Нагадую, що з 5 грудня на сайті буде відкрита МКР3 (до кінця доби 6 грудня). Щасти!',
        DateTime(2026, 12, 4, 11), 'З 5 грудня на сайті буде відкрита МКР3', DateTime(2026, 12, 6, 23, 59)),
      ('Добрий день.\nЩодо РГР 2 частини.\nЇї здавати перед сесією (мабуть, 14 грудня), деталі згодом.\n'
            'Всім гарного дня!',
        DateTime(2026, 11, 19, 14), 'РГР 2 частини', DateTime(2026, 12, 14, 23, 59)),
      ('Будь ласка прочитаєте конспект переглянете відео і пройдете тест', DateTime(2026, 11, 11, 9),
        'Прочитаєте конспект переглянете відео і пройдете тест', null),
      ('Добридень, шановні. Тому поки перша підгрупа, підвантажуйте звіт у класрум', DateTime(2026, 11, 3, 13),
        'Поки перша підгрупа, підвантажуйте звіт у класрум', null),
    ]) {
      final items = run(text, at: at);
      expect(items.map((i) => (i.type, i.title, i.deadline)), [('kpi_task', title, due)], reason: text);
    }
  });

  test('the numbers and files of homework go into the description', () {
    final rgr = run('РГР 2 частина. Виконуєте задачі під номерами:   N1.3, 2.10, 2.11, 3.1  (пункт за варіантом)\n\n'
        'Файл: Ряди.pdf').single;
    expect(rgr.title, 'РГР 2 частина');
    expect(rgr.description, allOf(contains('2.10, 2.11, 3.1'), contains('Ряди.pdf')));
    expect((rgr.deadline, rgr.scheduledTime), (null, null));

    final physics = run('#дз Електрика і магнетизм 2\n4.15, 4.17').single;
    expect((physics.title, physics.description, physics.subjectName),
        ('ДЗ Електрика і магнетизм 2', '4.15, 4.17', 'Загальна фізика'));
  });

  test('classes and tests with an hour go into the plan', () {
    final items = run(
        'Добрий день.\nНагадую: завтра 2 пара за розкладом (ряди). А на 4 парі пишете КР.',
        at: DateTime(2026, 12, 6, 14, 24));
    expect(items.map((i) => (i.type, i.scheduledTime)), [
      ('scheduled_event', DateTime(2026, 12, 7, 10, 25)),
      ('scheduled_event', DateTime(2026, 12, 7, 14, 15)),
    ]);
  });

  test('each dated row is its own deadline', () {
    final items = run('Дивитимусь завдання за таким графіком.\n1 Завдання - 10.11\n2 Завдання - 17.11\n\nРешта згодом',
        at: DateTime(2026, 11, 6, 9));
    expect(items.map((i) => (i.title, i.deadline)), [
      ('1 Завдання', DateTime(2026, 11, 10, 23, 59)),
      ('2 Завдання', DateTime(2026, 11, 17, 23, 59)),
    ]);
  });

  const exam = 'Шановні студенти груп ТТ-11 і ТТ-12!\nЕкзамен з дисципліни «Загальна фізика» проходить на вебплатформі.\n'
      'ТТ-11\n•       Ср, 23.12, 10:00 — консультація в Google Meet\n'
      '•       Чт, 24.12: почати — не пізніше 11:00; закриття — 12:00; о 13:00 запитання (13:00–17:00)\n'
      'ТТ-12\n•       Нд, 27.12, 10:00 — консультація в Google Meet\n'
      '•       Пн, 28.12: почати — не пізніше 11:00; закриття — 12:00; о 13:00 запитання (13:00–17:00)\n'
      '1.      Консультація — за звичним посиланням.\n2.      Екзамен: білет із двох питань.';

  test('an exam schedule shows the group of the user, or all groups', () async {
    SharedPreferences.setMockInitialValues({});
    final old = SettingsService().cachedSettings;
    addTearDown(() => SettingsService().saveSettings(old));
    final at = DateTime(2026, 12, 13, 15);
    await SettingsService().saveSettings(old.copyWith(groupCode: ''));
    expect(run(exam, at: at), hasLength(4));
    expect(run(exam, at: at).first.title, 'Консультація в Google Meet (ТТ-11)');
    await SettingsService().saveSettings(old.copyWith(groupCode: 'ТТ-12', groupId: '8007', groupExplicitlySelected: true));
    expect(run(exam, at: at).map((i) => (i.type, i.title, i.deadline)), [
      ('scheduled_event', 'Консультація в Google Meet', DateTime(2026, 12, 27, 10)),
      ('kpi_task', 'Екзамен: почати — не пізніше 11:00', DateTime(2026, 12, 28, 11)),
    ]);
  });

  test('talk, rules and lists of names give nothing', () {
    for (final text in [
      'НОВЕ ЗАВДАННЯ!!!',
      'В зкр буде 4 задачі на час виконання 3 години',
      'МКР не написали\nТТ-11\nПетренко -2\nІваненко - другу\nТТ-12\nШевченко - перша\nБойко - друга',
      'Шановні студенти!\nВимоги до протоколів:\n1. Протоколи лабораторних робіт виконуються власноруч.\n'
          '2. Фотографії повинні бути чіткими.\n3. Забороняється використання редакторів.',
      'Добрий день.\nЗавдання 2 та РГР перевірено.\nЗвіти перегляну згодом.\n'
          'Якщо звіту немає - балів не буде.',
      'Пояснюю помилки за дві теми домашньої:\nТак додати величини не можна. Якщо хочете здати на мінімум, '
          "то розв'язок має бути правильним. Я вам вказую пропущені кроки.",
    ]) {
      expect(run(text).map((i) => i.title), isEmpty, reason: text);
    }
  });

  test('copied chat messages count days from the day they were sent', () {
    final items = run('Викладач, [04.11.2026 10:31]\nФайл: Тест_корозія.doc\n\n'
        "Викладач, [04.11.2026 10:31]\nдедлайн п'ятниця 8-00\n\n"
        'Викладач, [16.11.2026 11:55]\nПідготуйте на завтра ЛР 18',
        at: DateTime(2026, 12, 1, 12));
    expect(items.map((i) => (i.title, i.deadline)), [
      ('Тест корозія', DateTime(2026, 11, 6, 8)),
      ('Підготуйте ЛР 18', DateTime(2026, 11, 17, 23, 59)),
    ]);
  });

  test('the AI cannot move the deadline or add talk', () {
    const text = "Захист4 розіслала. Працюйте дедлайн п'ятниця 23-00";
    GeminiParsedItem ai(String title) =>
        GeminiParsedItem(type: 'task', title: title, logicalDate: '2026-11-04');
    for (final answer in [
      [ai('Здати захист4')],
      [ai('Захист4'), ai('Працюйте')],
    ]) {
      final item = GeminiVoiceService.enforceRoutingGuard(answer, text, targetUiLang: 'uk').single;
      expect((item.type, item.deadline), ('kpi_task', DateTime(2026, 11, 6, 23)));
    }
  });

  test('the words of the user stay with the old parser', () {
    for (final (text, type, title) in [
      ('дедлайн проєкту 30 листопада', 'task', 'Дедлайн проєкту'),
      ('тест з 15:00 до 16:30', 'scheduled_event', 'Тест'),
      ('друзі кличуть у суботу о 17 на барбекю', 'scheduled_event', 'Друзі кличуть на барбекю'),
      ('доброго ранку запиши на завтра о 14 зустріч з Мартою', 'scheduled_event', 'Зустріч з Мартою'),
    ]) {
      final item = run(text).single;
      expect((item.type, item.title), (type, title), reason: text);
    }
  });

  test('English output has the English name of the general subject', () {
    expect(run('1. оформити ЛР17\n2. здати ЛР18', lang: 'en').map((i) => i.subjectName).toSet(), {'General (KPI)'});
  });

  for (final file in ['teacher_phrases', 'teacher_chats', 'teacher_chats_generated']) {
    test('$file: every message gives the right work and dates', () {
      final cases = jsonDecode(File('test/$file.json').readAsStringSync()) as List;
      final cutTitle = RegExp(r'(?:^|\s)(?:по|до|о|об|на|з|у|в|через|і|та)$| ,', unicode: true);
      final wrong = <String>[];
      for (final c in cases.cast<Map<String, dynamic>>()) {
        final at = DateTime.parse(c['at'] as String);
        final text = c['text'] as String;
        final left = run(text, at: at).toList();
        wrong.addAll(left.where((i) => cutTitle.hasMatch(i.title)).map((i) => '$text -> cut title ${i.title}'));
        final today = DateTime(at.year, at.month, at.day, 23, 59);
        for (final want in (c['items'] as List).cast<Map<String, dynamic>>()) {
          final has = RegExp(want['has'] as String, caseSensitive: false, dotAll: true, multiLine: true);
          final due = want['due'] == null ? null : DateTime.parse(want['due'] as String);
          final found = left.indexWhere((i) =>
              has.hasMatch('${i.title}\n${i.description ?? ''}') &&
              (i.deadline == due || due == null && i.deadline == today) &&
              (i.type == 'scheduled_event') == (want['event'] == true));
          found < 0 ? wrong.add('$text -> no ${want['has']}') : left.removeAt(found);
        }
        if (left.length > ((c['maybe'] as int?) ?? 0)) {
          wrong.add('$text -> extra ${left.map((i) => i.title)}');
        }
      }
      expect(wrong, isEmpty);
    });
  }

  test('a homework number with parts in brackets is not a date', () {
    for (final text in ['виконати ДЗ 1.10(1, 2)', '1. Оформити ЛР 4\n2. виконати ДЗ 1.10(1, 2)']) {
      final item = run(text, at: DateTime(2027, 2, 9, 10)).last;
      expect((item.title, item.deadline), ('Виконати ДЗ 1.10(1, 2)', DateTime(2027, 2, 9, 23, 59)), reason: text);
    }
  });

  test('a day, a date and an hour in one line do not break the title', () {
    final item = run('Четвер 29.04 о 10:25 тест з теми 7', at: DateTime(2027, 4, 27, 8)).single;
    expect((item.title, item.scheduledTime), ('Тест з теми 7', DateTime(2027, 4, 29, 10, 25)));
  });
}
