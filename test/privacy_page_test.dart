import 'dart:io';

import 'package:daily_tracker_app/core/config/app_config.dart';
import 'package:flutter_test/flutter_test.dart';

/// web/privacy.html and web/delete-account.html are built from their
/// Markdown in docs/ by tool/make_privacy_page.py. A change of the text
/// without new pages would put an old text on Cloudflare and behind the
/// Play Console links.
void main() {
  const pages = {
    'docs/privacy.md': 'web/privacy.html',
    'docs/delete-account.md': 'web/delete-account.html',
  };

  String esc(String s) =>
      s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

  for (final entry in pages.entries) {
    final md = File(entry.key).readAsStringSync();
    final page = File(entry.value).readAsStringSync();

    test('${entry.value}: every heading of ${entry.key} is on the page', () {
      final headings = md
          .split('\n')
          .map((l) => l.trimRight())
          .where((l) => l.startsWith('#'))
          .map((l) => l.replaceFirst(RegExp(r'^#+\s*'), ''));
      expect(headings, isNotEmpty);
      for (final h in headings) {
        expect(page, contains(esc(h)),
            reason: 'run: python tool/make_privacy_page.py');
      }
    });

    test('${entry.value}: the contact email matches', () {
      final email =
          RegExp(r'[\w.+-]+@[\w-]+\.[\w.]*\w').firstMatch(md)!.group(0)!;
      expect(page, contains('mailto:$email'));
    });
  }

  test('the policy date on the page matches the source', () {
    final md = File('docs/privacy.md').readAsStringSync();
    final date = RegExp(r'\d{2}\.\d{2}\.\d{4}').firstMatch(md)!.group(0)!;
    expect(File('web/privacy.html').readAsStringSync(), contains(date));
  });

  test('the app links to the page served from web/privacy.html', () {
    expect(AppConfig.privacyPolicyUrl, startsWith('https://'));
    expect(AppConfig.privacyPolicyUrl, endsWith('/privacy'));
  });
}
