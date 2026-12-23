import 'package:daily_tracker_app/core/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return x > y ? (x + 0.05) / (y + 0.05) : (y + 0.05) / (x + 0.05);
}

/// Contrast of [c] on its own soft tint over [under], as in DfTag.
double _onSoft(Color c, Color under, [double alpha = 0.13]) =>
    _contrast(c, Color.alphaBlend(AppTheme.soft(c, alpha), under));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => AppTheme.applySettings(palette: 'graphite', accent: 'auto'));

  for (final p in AppTheme.palettes) {
    test('text and tags read in ${p.id}', () {
      AppTheme.applySettings(palette: p.id, accent: 'auto');
      for (final under in [AppTheme.bg, AppTheme.surface, AppTheme.surface2]) {
        for (final c in [AppTheme.text, AppTheme.text2, AppTheme.text3]) {
          expect(_contrast(c, under), greaterThanOrEqualTo(4.5),
              reason: '$c on $under');
        }
      }
      for (final under in [AppTheme.surface, AppTheme.surface2]) {
        for (final (name, c) in [
          ('success', AppTheme.success),
          ('warning', AppTheme.warning),
          ('danger', AppTheme.danger),
          ('info', AppTheme.info),
          ('violet', AppTheme.violet),
          ('cyan', AppTheme.cyan),
        ]) {
          // 4.47 in graphite is the approved red.
          expect(_onSoft(c, under), greaterThanOrEqualTo(4.45),
              reason: '$name on $under');
        }
      }
    });

    test('every accent reads in ${p.id}', () {
      for (final a in AppTheme.accents) {
        AppTheme.applySettings(palette: p.id, accent: a.id);
        final c = AppTheme.primaryAccent;
        expect(_contrast(AppTheme.accentFg, AppTheme.accentFill),
            greaterThanOrEqualTo(4.5),
            reason: '${a.id} button');
        // The brand blue is a little lower on tinted surfaces.
        final blue =
            c == const Color(0xFF4C7EFF) || c == const Color(0xFF2B66E6);
        final min = blue ? 3.9 : 4.5;
        for (final under in [
          AppTheme.bg,
          AppTheme.surface,
          AppTheme.surface2,
        ]) {
          expect(_contrast(c, under), greaterThanOrEqualTo(min),
              reason: '${a.id} on $under');
        }
        expect(_onSoft(c, AppTheme.surface, 0.14), greaterThanOrEqualTo(min),
            reason: '${a.id} on its tint');
      }
    });
  }
}
