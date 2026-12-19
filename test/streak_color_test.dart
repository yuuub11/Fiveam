import 'package:flutter_test/flutter_test.dart';
import 'package:daily_tracker_app/core/theme/app_theme.dart';

void main() {
  group('AppTheme.streakLevel', () {
    test('returns 0 for no streak and for negative input', () {
      expect(AppTheme.streakLevel(0), 0);
      expect(AppTheme.streakLevel(-3), 0);
    });

    test('changes level at 1, 7, 30 and 100 days', () {
      expect(AppTheme.streakLevel(1), 1);
      expect(AppTheme.streakLevel(6), 1);
      expect(AppTheme.streakLevel(7), 2);
      expect(AppTheme.streakLevel(29), 2);
      expect(AppTheme.streakLevel(30), 3);
      expect(AppTheme.streakLevel(99), 3);
      expect(AppTheme.streakLevel(100), 4);
      expect(AppTheme.streakLevel(5000), 4);
    });
  });

  group('AppTheme.streakColor', () {
    test('maps each level to its color', () {
      expect(AppTheme.streakColor(0), AppTheme.text3);
      expect(AppTheme.streakColor(3), AppTheme.warning);
      expect(AppTheme.streakColor(10), AppTheme.streakOrange);
      expect(AppTheme.streakColor(45), AppTheme.violet);
      expect(AppTheme.streakColor(120), AppTheme.cyan);
    });

    test('gives each level a different color', () {
      final colors =
          [0, 1, 7, 30, 100].map(AppTheme.streakColor).toSet();
      expect(colors.length, 5);
    });
  });
}
