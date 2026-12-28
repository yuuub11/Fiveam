import 'package:flutter_test/flutter_test.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/fast_ukrainian_voice_parser.dart';
import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';

const chemistry = '1. Оформити ЛР 14\n'
    '2. Піготувати протокол ЛР 12 дослід 3, ЛР 13 таблиця останні дві строчки  для солі (NH4)2CO3 та солі по варіанту\n'
    '3. виконати ДЗ 2.7(1), 2.8 та 2.12(3)\n'
    '4. Захистити ЛР 6 та 10 (захист3)\n'
    'хімія';

List<GeminiParsedItem> run(String text) =>
    GeminiVoiceService.parseOfflineUkrainian(text, targetUiLang: 'uk');

void main() {
  setUp(() => LogicalDateHelper.clock = () => DateTime(2026, 12, 28, 11));
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  void expectChemistry(List<GeminiParsedItem> items, String reason) {
    expect(items.map((i) => i.title), [
      'Оформити ЛР 14',
      'Піготувати протокол ЛР 12 дослід 3, ЛР 13 таблиця останні дві строчки для солі (NH4)2CO3 та солі по варіанту',
      'Виконати ДЗ 2.7(1), 2.8 та 2.12(3)',
      'Захистити ЛР 6 та 10 (захист3)',
    ], reason: reason);
    expect(items.map((i) => i.type).toSet(), {'kpi_task'}, reason: reason);
    expect(items.map((i) => i.subjectName).toSet(), {'Хімія'}, reason: reason);
    expect(items.map((i) => i.logicalDate).toSet(), {'2026-12-28'},
        reason: reason);
  }

  test('the chemistry list gives four tasks in every form', () {
    final body = chemistry.replaceAll('\nхімія', '');
    for (final text in [
      chemistry,
      chemistry.replaceAll('\n', ' '),
      chemistry.replaceAll('\n', '\r\n'),
      chemistry.replaceAll('\n', '\n\n'),
      'хімія\n$body',
      'Хімія:\n$body',
      'хімія: ${body.replaceAll('\n', ' ')}',
      chemistry.replaceAllMapped(RegExp(r'^(\d)\.', multiLine: true), (m) => '${m[1]})'),
      chemistry.replaceAll(RegExp(r'^\d\.', multiLine: true), '-'),
    ]) {
      expectChemistry(run(text), text);
    }
  });

  test('an AI answer cannot break the list', () {
    GeminiParsedItem ai(String title, {String type = 'kpi_task', DateTime? due}) =>
        GeminiParsedItem(type: type, title: title, logicalDate: '2027-12-02', deadline: due);
    final wrong = [
      ai('Оформити ЛР 14'),
      ai('Підготувати протокол ЛР 12'),
      ai('ЛР 13 таблиця'),
      ai('Виконати ДЗ 2.7(1), 2.8'),
      ai('(3)', type: 'task', due: DateTime(2027, 12, 2)),
      ai('Захистити ЛР 6 та 10'),
      ai('Хімія'),
    ];
    expectChemistry(
        GeminiVoiceService.enforceRoutingGuard(wrong, chemistry, targetUiLang: 'uk'), 'seven');

    final better = GeminiVoiceService.enforceRoutingGuard([
      ai('Оформити ЛР 14'),
      ai('Підготувати протокол ЛР 12 дослід 3, ЛР 13 таблиця для солі (NH4)2CO3'),
      ai('Виконати ДЗ 2.7(1), 2.8'),
      ai('Захистити ЛР 6 та 10 (захист 3)'),
    ], chemistry, targetUiLang: 'uk');
    expect(better[1].title, startsWith('Підготувати'));
    expect(better[2].title, 'Виконати ДЗ 2.7(1), 2.8 та 2.12(3)');
    expect(better.map((i) => i.logicalDate).toSet(), {'2026-12-28'});
    expect(better.map((i) => i.subjectName).toSet(), {'Хімія'});
  });

  test('other student lists', () {
    for (final (text, count, subject, titles) in [
      ('фізика\n1. ДЗ 3.4, 3.5\n2. лаба 2', 2, 'Загальна фізика', ['ДЗ 3.4, 3.5', 'Лаба 2']),
      ('1. вправи 5.1, 5.2 і 5.3\n2. прочитати розділ 2.10\nматан', 2, 'Вища математика. Частина 1',
        ['Вправи 5.1, 5.2 і 5.3', 'Прочитати розділ 2.10']),
      ('1) РГР 1.12\n2) МКР повторити тему 3\nфізика', 2, 'Загальна фізика',
        ['РГР 1.12', 'МКР повторити тему 3']),
      ('1. конспект лекції 4\n2. задачі 1.11, 1.12\nісторія', 2, 'Історія',
        ['Конспект лекції 4', 'Задачі 1.11, 1.12']),
      ('- лр 3 оформити\n- лр 4 захистити\nінформатика', 2, null, ['Лр 3 оформити', 'Лр 4 захистити']),
      ('* здати дз 1.10(2)\n* реферат\nфілософія', 2, 'Філософія', ['Здати дз 1.10(2)', 'Реферат']),
      ('1. ЛР 1\n2. ЛР 2\n3. ЛР 3\n4. ЛР 4\n5. ЛР 5\nхімія', 5, 'Хімія',
        ['ЛР 1', 'ЛР 2', 'ЛР 3', 'ЛР 4', 'ЛР 5']),
      ('хімія: 1. ЛР 6 та 10 2. ДЗ 2.12(3)', 2, 'Хімія', ['ЛР 6 та 10', 'ДЗ 2.12(3)']),
      ('1. задача 4.11 а, б\n2. задача 4.12\nфізика', 2, 'Загальна фізика',
        ['Задача 4.11 а, б', 'Задача 4.12']),
      ('1. №2.11, 2.12\n2. №3.10\nматан', 2, 'Вища математика. Частина 1', null),
      ('креслення\n1. формат А3\n2. домашнє завдання 2.11', 2, null, null),
      ('1. Оформити ЛР 14\n2. Здати ДЗ', 2, 'Загальне (КПІ)', ['Оформити ЛР 14', 'Здати ДЗ']),
      ('1. вивчити формули\n2. розв\'язати 7.11(2)\nхімія', 2, 'Хімія',
        ['Вивчити формули', 'Розв\'язати 7.11(2)']),
      ('1. протокол\n2. таблиця\n3. висновок\nхімія', 3, 'Хімія',
        ['Протокол', 'Таблиця', 'Висновок']),
      ('1. лаба 1 до\nкінця оформити\n2. лаба 2\nхімія', 2, 'Хімія', null),
      ('physics\n1. homework 2.11\n2. lab 3', 2, 'Загальна фізика', null),
    ]) {
      final items = run(text);
      expect(items, hasLength(count), reason: '$text -> ${items.map((i) => i.title)}');
      expect(items.map((i) => i.type).toSet(), {'kpi_task'}, reason: text);
      expect(items.map((i) => i.logicalDate).toSet(), {'2026-12-28'}, reason: text);
      if (subject != null) {
        expect(items.map((i) => i.subjectName).toSet(), {subject}, reason: text);
      }
      if (titles != null) expect(items.map((i) => i.title), titles, reason: text);
    }
  });

  test('two subjects, each with its own list', () {
    final items = run('хімія\n1. ЛР 6\n2. ДЗ 2.12\nфізика\n1. ЛР 1\n2. ДЗ 3.11');
    expect(items.map((i) => i.subjectName),
        ['Хімія', 'Хімія', 'Загальна фізика', 'Загальна фізика']);
  });

  test('a list of other things keeps its types, dates and times', () {
    final shop = run('покупки:\n1. купити молоко\n2. купити хліб, сир і масло');
    expect(shop.map((i) => (i.type, i.title)),
        [('task', 'Купити молоко'), ('task', 'Купити хліб, сир і масло')]);

    final day = run('на завтра:\n1. о 10 зустріч\n2. здати звіт\n3. о 18:30 тренування');
    expect(day.map((i) => i.type), ['scheduled_event', 'task', 'scheduled_event']);
    expect(day.map((i) => i.deadline!.day).toSet(), {29});
    expect(day.first.scheduledTime, DateTime(2026, 12, 29, 10));

    final due = run('1. здати ДЗ до 15.01\n2. ЛР 5\nхімія');
    expect(due.first.deadline, DateTime(2027, 1, 15, 23, 59));
    expect(due.last.deadline, DateTime(2026, 12, 28, 23, 59));
  });

  test('ordinary text is no list', () {
    for (final text in [
      'зустріч 25.12 о 9',
      'здати лабу 1. потім купити хліб',
      'о 1. обід',
      'купити 2 пачки чаю',
      'зустріч о 10\nобід о 13',
    ]) {
      expect(GeminiVoiceService.parseOfflineUkrainian(text, targetUiLang: 'uk').length,
          lessThanOrEqualTo(2), reason: text);
    }
    expect(run('зустріч 15.01 о 10').single.logicalDate, '2027-01-15');
    expect(run('здати задачі до 15.01').single.deadline, DateTime(2027, 1, 15, 23, 59));
    expect(run('здати ДЗ до 15.01').single.deadline, DateTime(2027, 1, 15, 23, 59));
  });

  test('the number of one task goes into the description', () {
    for (final (text, title, note) in [
      ('розвʼязати задачу 5.12', 'Розвʼязати задачу', '5.12'),
      ("розв'язати задачі 5.12, 5.13 та 5.14", "Розв'язати задачі", '5.12, 5.13 та 5.14'),
      ('зробити вправу 3.4', 'Зробити вправу', '3.4'),
      ('прочитати розділ 2.10', 'Прочитати розділ', '2.10'),
      ('виконати ДЗ 2.7(1), 2.8 та 2.12(3)', 'Виконати ДЗ 2.7(1), 2.8 та 2.12(3)', null),
      ('задача 5.12', 'Задача 5.12', null),
      ('задача 5.12 з фізики', 'Задача 5.12 з фізики', null),
      ('виконати домашнє завдання 2.11', 'Виконати домашнє завдання 2.11', null),
      ('встановити Python 3.12', 'Встановити Python 3.12', null),
    ]) {
      final item = run(text).single;
      expect(item.title, title, reason: text);
      expect(item.description, note, reason: text);
      expect(item.logicalDate, '2026-12-28', reason: text);
    }
    final ai = GeminiVoiceService.enforceRoutingGuard([
      GeminiParsedItem(type: 'task', title: 'Розвʼязати задачу 5.12', logicalDate: '2026-12-28'),
    ], 'розвʼязати задачу 5.12', targetUiLang: 'uk').single;
    expect((ai.title, ai.description), ('Розвʼязати задачу', '5.12'));
  });

  test('a phrase with a number and a time keeps both', () {
    final item = run('завтра о 15 розібрати задачі 5.12 та 5.13').single;
    expect(item.scheduledTime, DateTime(2026, 12, 29, 15));
    expect(item.description, '5.12 та 5.13');
    expect(FastUkrainianVoiceParser.parse('лаба 5 о 10 завтра').single.scheduledTime,
        DateTime(2026, 12, 29, 10));
  });

  test('nothing around the list is lost', () {
    expect(run('купити хліб\n1. ЛР 6\n2. ЛР 7').map((i) => i.title),
        ['Купити хліб', 'ЛР 6', 'ЛР 7']);
    expect(run('1. ЛР 6\n2. ЛР 7\n3.\nхімія').map((i) => (i.title, i.subjectName)),
        [('ЛР 6', 'Хімія'), ('ЛР 7', 'Хімія')]);
    expect(run('завдання: 1. ЛР 5 2. ЛР 6 фізика').map((i) => (i.title, i.subjectName)),
        [('ЛР 5', 'Загальна фізика'), ('ЛР 6', 'Загальна фізика')]);
    expect(run('на завтра: 1. ЛР 5 2. ЛР 6 фізика').map((i) => (i.deadline!.day, i.subjectName)),
        [(29, 'Загальна фізика'), (29, 'Загальна фізика')]);
  });

  test('a task that is only a number keeps its name', () {
    final item = run('завтра задача 5.12').single;
    expect((item.title, item.description), ('Задача 5.12', null));
    expect(item.deadline!.day, 29);
  });

  test('an AI title in another language stays', () {
    final item = GeminiVoiceService.enforceRoutingGuard([
      GeminiParsedItem(type: 'task', title: 'Solve problem 5.12 (розвʼязати)', logicalDate: '2026-12-28'),
    ], 'розвʼязати задачу 5.12', targetUiLang: 'en').single;
    expect(item.title, contains('Solve problem'));
    expect(item.description, '5.12');
  });
}
