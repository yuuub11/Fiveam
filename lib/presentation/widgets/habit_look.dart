import 'package:flutter/widgets.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/color_hex.dart';
import '../../data/services/habits_storage_service.dart';

extension HabitLook on StoredHabit {
  Color get accentColor => habitColor(id, colorHex);
  IconData get icon => HabitsStorageService.resolveIcon(iconCodePoint, category);
}

const legacyHabitColors = {0xFF4F6BFF, 0xFF4F46E5};

Color habitColor(String id, String colorHex) {
  final c = colorFromHex(colorHex);
  if (c != null && !legacyHabitColors.contains(c.toARGB32())) return c;
  var h = 0x811c9dc5;
  for (final u in id.codeUnits) {
    h = ((h ^ u) * 0x01000193) & 0x7fffffff;
  }
  const p = AppTheme.habitPalette;
  return p[h % p.length];
}
