@Timeout(Duration(minutes: 3))
library;

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';
import 'package:daily_tracker_app/data/services/voice_rules.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Many everyday actions in every joint: a word must not break the split,
/// the date or the time.
void main() {
  // Monday, 04 January 2027, 05:10.
  final now = DateTime(2027, 1, 4, 5, 10);

  // Verb phrases. `*` marks the word the title must hold.
  const verbs = [
    'купити *хліб', 'подзвонити *мамі', 'помити *посуд', 'винести *сміття',
    'забрати *посилку', 'відправити *лист', 'написати *звіт',
    'оплатити *рахунок', 'полити *квіти', 'погодувати *кота',
    'вигуляти *собаку', 'приготувати *вечерю', 'зварити *суп',
    'спекти *пиріг', 'випрати *сорочки', 'попрасувати *штани',
    'пропилососити *килим', 'протерти *пил', 'витерти *дзеркало',
    'помити *вікна', 'прибрати *кімнату', 'скласти *речі',
    'розібрати *шафу', 'викинути *коробки', 'полагодити *кран',
    'замінити *лампочку', 'повісити *картину', 'зібрати *валізу',
    'купити *квитки', 'замовити *піцу', 'забронювати *готель',
    'записатися до *лікаря', 'здати *кров', 'випити *ліки',
    'зробити *зарядку', 'пробігти *кілометр', 'сходити в *магазин',
    'піти в *банк', 'поїхати на *дачу', 'заїхати на *заправку',
    'відвезти *документи', 'привезти *дрова', 'зустріти *сестру',
    'провести *співбесіду', 'підготувати *презентацію',
    'прочитати *книгу', 'подивитися *фільм', 'послухати *подкаст',
    'вивчити *вірш', 'повторити *слова', 'перекласти *текст',
    'надіслати *фото', 'роздрукувати *договір', 'підписати *акт',
    'скинути *гроші', 'повернути *борг', 'поміняти *валюту',
    'поповнити *рахунок', 'передати *показники', 'подати *заяву',
    'отримати *довідку', 'продовжити *страховку', 'оновити *паспорт',
    'перевірити *пошту', 'відповісти *клієнту', 'зателефонувати *бабусі',
    'привітати *друга', 'обрати *подарунок', 'знайти *ключі',
    'купити *зошити', 'взяти *квитки', 'підстригти *газон',
    'посадити *дерево', 'зібрати *яблука', 'нарубати *дрова',
    'помити *машину', 'поставити *чайник', 'зарядити *телефон',
    'налаштувати *роутер', 'встановити *програму', 'зробити *копію',
    'віднести *взуття', 'пришити *ґудзик', 'почистити *рибу',
    'засолити *огірки', 'розморозити *курку', 'накрити на *стіл',
    'застелити *ліжко', 'погуляти в *парку', 'пограти в *шахи',
    'потренувати *удар', 'поговорити з *директором',
    'домовитися з *майстром', 'обговорити *бюджет',
    'скасувати *підписку', 'перенести *візит', 'викликати *майстра',
    'здати *проєкт', 'завершити *роботу', 'відсвяткувати *річницю', //
  ];
  const events = [
    '*зустріч з Олею', '*нарада', '*тренування', '*йога', '*масаж',
    '*стоматолог', '*обід з мамою', '*вечеря', '*концерт', '*кіно',
    '*футбол', '*басейн', '*манікюр', '*стрижка', '*співбесіда',
    '*дзвінок з клієнтом', '*вебінар', '*репетиція', '*прогулянка',
    '*день народження Олега', '*весілля', '*екскурсія', '*урок гітари',
    '*консультація', '*прибирання', '*виставка', '*батьківські збори',
    '*пробіжка', '*спортзал', '*побачення', //
  ];
  final all = [...verbs, ...events];
  String say(String a) => a.replaceAll('*', '');
  String key(String a) {
    final w = a.split('*')[1].split(' ').first.toLowerCase();
    return w.length > 4 ? w.substring(0, 4) : w;
  }

  String dayKey(int d) =>
      LogicalDateHelper.formatKey(DateTime(2027, 1, 4 + d));
  bool onDay(GeminiParsedItem i, int d) =>
      i.logicalDate == dayKey(d) ||
      (i.deadline != null && LogicalDateHelper.formatKey(i.deadline!) == dayKey(d));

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
    print('[voice words] $name ${total - fails.length}/$total');
    // ignore: avoid_print
    fails.take(25).forEach((f) => print('WORD $f'));
    expect(fails, isEmpty);
  }

  bool has(GeminiParsedItem i, String a) =>
      i.title.toLowerCase().contains(key(a));

  test('one action', () {
    check('one', [
      for (final a in all) ...[
        for (final (pre, d) in [
          ('завтра ', 1), ('в суботу ', 5), ('треба завтра ', 1),
          ('слухай нагадай мені завтра ', 1), ('15 січня ', 11), //
        ])
          (
            '$pre${say(a)}',
            (List<GeminiParsedItem> r) =>
                r.length == 1 &&
                r[0].type == 'task' &&
                onDay(r[0], d) &&
                has(r[0], a),
          ),
        (
          '${say(a)} післязавтра',
          (List<GeminiParsedItem> r) =>
              r.length == 1 && r[0].type == 'task' && onDay(r[0], 2) && has(r[0], a),
        ),
        for (final t in ['о 15:30', 'о пів на четверту'])
          (
            '${say(a)} завтра $t',
            (List<GeminiParsedItem> r) =>
                r.length == 1 &&
                r[0].type == 'scheduled_event' &&
                r[0].scheduledTime == DateTime(2027, 1, 5, 15, 30) &&
                has(r[0], a),
          ),
        (
          'щодня ${say(a)}',
          (List<GeminiParsedItem> r) =>
              r.length == 1 && r[0].type == 'habit' && has(r[0], a),
        ),
      ],
      for (final a in verbs)
        (
          say(a),
          (List<GeminiParsedItem> r) =>
              r.length == 1 && r[0].type == 'task' && onDay(r[0], 0) && has(r[0], a),
        ),
    ]);
  });

  test('two actions in every joint', () {
    check('two', [
      for (var i = 0; i < all.length; i++)
        for (final step in [1, 7, 31, 58])
          for (final sep in [', ', ' і ', ' та ', ' потім ', ' а потім ', ' '])
            if (() {
              final a = all[i], b = all[(i + step) % all.length];
              // Two bare nouns in a row need a joint word.
              final nouns = events.contains(a) || events.contains(b);
              // "піти в банк забрати довідку": where and what for.
              final way =
                  sep == ' ' &&
                  RegExp('^(?:сходити|піти|поїхати|заїхати)').hasMatch(a) &&
                  RegExp('^(?:купити|забрати|взяти|здати|отримати|зустріти|'
                          'подивитися|привітати|відвезти|віднести|повернути|'
                          'випити|поговорити|пограти|погуляти|замовити|'
                          'оплатити|поміняти|привезти)')
                      .hasMatch(b);
              // "домовитися з майстром прибрати": what they agree on.
              final deal = sep == ' ' && a.startsWith('домовитися');
              return !way && !deal && (!nouns || sep.contains('потім'));
            }())
              (
                'завтра ${say(all[i])}$sep${say(all[(i + step) % all.length])}',
                (List<GeminiParsedItem> r) =>
                    r.length == 2 &&
                    r.every((x) => x.type == 'task' && onDay(x, 1)) &&
                    has(r[0], all[i]) &&
                    has(r[1], all[(i + step) % all.length]),
              ),
    ]);
  });

  test('each action has its own time', () {
    check('timed pairs', [
      for (var i = 0; i < all.length; i++)
        for (final step in [3, 41])
          for (final sep in [', ', ' і ', ' а ', ' ']) ...[
            (
              'завтра о 10 ${say(all[i])}$sepо 14 ${say(all[(i + step) % all.length])}',
              (List<GeminiParsedItem> r) =>
                  r.length == 2 &&
                  r[0].scheduledTime == DateTime(2027, 1, 5, 10) &&
                  r[1].scheduledTime == DateTime(2027, 1, 5, 14) &&
                  has(r[0], all[i]) &&
                  has(r[1], all[(i + step) % all.length]),
            ),
            (
              'завтра ${say(all[i])} о 10$sep${say(all[(i + step) % all.length])} о 14',
              (List<GeminiParsedItem> r) =>
                  r.length == 2 &&
                  r[0].scheduledTime == DateTime(2027, 1, 5, 10) &&
                  r[1].scheduledTime == DateTime(2027, 1, 5, 14) &&
                  has(r[0], all[i]) &&
                  has(r[1], all[(i + step) % all.length]),
            ),
          ],
    ]);
  });
}
