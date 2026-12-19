import 'package:flutter_test/flutter_test.dart';
import 'package:daily_tracker_app/data/services/deep_work_service.dart';

typedef App = ({String package, String label});

List<String> _order(List<App> apps, Set<String> allowed) =>
    DeepWorkService.orderAllowedFirst<App>(apps, allowed,
            packageOf: (a) => a.package, labelOf: (a) => a.label)
        .map((a) => a.label)
        .toList();

void main() {
  const apps = <App>[
    (package: 'c', label: 'Chrome'),
    (package: 'a', label: 'aloha'),
    (package: 't', label: 'Telegram'),
    (package: 'b', label: 'BandLab'),
  ];

  test('no allowed apps: sorted by name, case-insensitive', () {
    expect(_order(apps, {}), ['aloha', 'BandLab', 'Chrome', 'Telegram']);
  });

  test('allowed apps go on top, each part sorted by name', () {
    expect(_order(apps, {'t', 'c'}), ['Chrome', 'Telegram', 'aloha', 'BandLab']);
  });

  test('unknown allowed package is ignored; input list is not changed', () {
    final input = [...apps];
    expect(_order(input, {'zzz'}), ['aloha', 'BandLab', 'Chrome', 'Telegram']);
    expect(input.first.label, 'Chrome');
  });
}
