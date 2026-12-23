import 'dart:io';

import 'package:daily_tracker_app/data/services/obsidian_sync_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory vault;
  final svc = ObsidianSyncService();
  final day = DateTime(2026, 12, 18);

  setUp(() async {
    vault = await Directory.systemTemp.createTemp('fiveam_vault_');
  });
  tearDown(() => vault.delete(recursive: true));

  String report(String marker) => svc
      .generateDailyReportMarkdown(
        date: day,
        dayStartHour: 5,
        habits: const [],
        habitLogs: const [],
        deepWorkSessions: const [],
      )
      .replaceFirst('# 📅', '# 📅 $marker');

  Future<String> export(String text) async {
    final r = await svc.exportReport(
        customVaultPath: vault.path, markdownContent: text, date: day);
    expect(r.target, ReportTarget.file);
    return r.text;
  }

  test('a second export keeps the journal and updates the report', () async {
    final path = await export(report('old'));
    final f = File(path);
    await f.writeAsString('${await f.readAsString()}My thoughts\n## More\nend');

    expect(await export(report('new')), path);
    final text = await f.readAsString();
    expect(text, contains('My thoughts\n## More\nend'));
    expect(text, contains('# 📅 new'));
    expect(text, isNot(contains('# 📅 old')));
    expect('## 📝'.allMatches(text), hasLength(1));
  });

  test('a note without the journal heading is not written over', () async {
    final path = await export(report('old'));
    const mine = 'day_start_boundary: "05:00"\nall mine';
    await File(path).writeAsString(mine);

    final second = await export(report('new'));
    expect(second, isNot(path));
    expect(await File(path).readAsString(), mine);
    // The next export goes into the same second file.
    expect(await export(report('newer')), second);
  });

  test("two notes of the user's own stay", () async {
    await File('${vault.path}/2026-12-18.md').writeAsString('a');
    await File('${vault.path}/2026-12-18 (Fiveam).md').writeAsString('b');
    expect(await export(report('x')), endsWith('2026-12-18 (Fiveam 2).md'));
    expect(await File('${vault.path}/2026-12-18 (Fiveam).md').readAsString(),
        'b');
  });
}
