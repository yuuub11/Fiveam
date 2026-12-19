import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:daily_tracker_app/data/services/fast_ukrainian_voice_parser.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Parses user complex compound voice utterance into individual items',
      () {
    const text =
        "Дивись, додай, щоб було... В плані на день Мені вже потрібно Завтра сходити до магазину сьогодні З мамою прогулятись Потім В плані на день до магазину мені потрібно сходити о восьмій, з мамою прогулятись о сьомій. В задачах мені потрібно доробити табличку дерев'яну, а на сьогодні завтра мені потрібно полагодити ліхтарик, а на цей тиждень мені потрібно доробити програму.";

    // Pin "today" to a Wednesday: on Sundays "tomorrow" is next week and
    // the parser drops such tasks on purpose.
    LogicalDateHelper.clock = () => DateTime(2026, 11, 11, 12);
    addTearDown(() => LogicalDateHelper.clock = DateTime.now);
    final items = FastUkrainianVoiceParser.parse(text);

    expect(items.length, equals(5));

    // Item 0: магазин
    expect(items[0].title.toLowerCase(), contains('магазин'));
    expect(items[0].type, equals('scheduled_event'));
    expect(items[0].scheduledTime, isNotNull);

    // Item 1: з мамою прогулятись
    expect(items[1].title.toLowerCase(), contains('мамо'));
    expect(items[1].type, equals('scheduled_event'));
    expect(items[1].scheduledTime, isNotNull);

    // Item 2: табличку дерев'яну
    expect(items[2].title.toLowerCase(), contains('табличк'));
    expect(items[2].type, equals('task'));

    // Item 3: ліхтарик
    expect(items[3].title.toLowerCase(), contains('ліхтарик'));
    expect(items[3].type, equals('task'));

    // Item 4: доробити програму
    expect(items[4].title.toLowerCase(), contains('програм'));
    expect(items[4].type, equals('task'));
    expect(items[4].isWeekly, isTrue);
  });
}
