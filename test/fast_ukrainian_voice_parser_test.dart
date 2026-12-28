import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:daily_tracker_app/data/services/fast_ukrainian_voice_parser.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Parses user complex compound voice utterance into individual items',
      () {
    const text =
        "Дивись, додай, щоб було... В плані на день Мені вже потрібно Завтра сходити до магазину сьогодні З мамою прогулятись Потім В плані на день до магазину мені потрібно сходити о восьмій, з мамою прогулятись о сьомій. В задачах мені потрібно доробити табличку дерев'яну, а на сьогодні завтра мені потрібно полагодити ліхтарик, а на цей тиждень мені потрібно доробити програму.";

    LogicalDateHelper.clock = () => DateTime(2026, 11, 11, 12);
    addTearDown(() => LogicalDateHelper.clock = DateTime.now);
    final items = FastUkrainianVoiceParser.parse(text);

    expect(items.length, equals(5));

    expect(items[0].title.toLowerCase(), contains('магазин'));
    expect(items[0].type, equals('scheduled_event'));
    expect(items[0].scheduledTime, isNotNull);

    expect(items[1].title.toLowerCase(), contains('мамо'));
    expect(items[1].type, equals('scheduled_event'));
    expect(items[1].scheduledTime, isNotNull);

    expect(items[2].title.toLowerCase(), contains('табличк'));
    expect(items[2].type, equals('task'));

    expect(items[3].title.toLowerCase(), contains('ліхтарик'));
    expect(items[3].type, equals('task'));

    expect(items[4].title.toLowerCase(), contains('програм'));
    expect(items[4].type, equals('task'));
    expect(items[4].isWeekly, isTrue);
  });
}
