import 'package:flutter/widgets.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/color_hex.dart';
import '../../data/services/habits_storage_service.dart';

/// What a habit looks like on screen, read from the stored habit itself.
/// (A separate screen model used to copy the stored fields and lost the
/// ones it did not carry at every save.)
extension HabitLook on StoredHabit {
  Color get accentColor => habitColor(id, colorHex);
  IconData get icon => HabitsStorageService.resolveIcon(iconCodePoint, category);
}

/// Old default colours (the old accent), not in the palette: habits made
/// with them looked uncoloured. Shown as a palette colour instead.
const legacyHabitColors = {0xFF4F6BFF, 0xFF4F46E5};

/// The colour of habit [id]: its own, or a stable palette one for a missing
/// or old default colour (the same on every device).
Color habitColor(String id, String colorHex) {
  final c = colorFromHex(colorHex);
  if (c != null && !legacyHabitColors.contains(c.toARGB32())) return c;
  // FNV-1a over the id: String.hashCode may change between versions.
  var h = 0x811c9dc5;
  for (final u in id.codeUnits) {
    h = ((h ^ u) * 0x01000193) & 0x7fffffff;
  }
  const p = AppTheme.habitPalette;
  return p[h % p.length];
}
