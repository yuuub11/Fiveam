import 'package:flutter/widgets.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/color_hex.dart';
import '../../data/services/habits_storage_service.dart';

/// What a habit looks like on screen, read from the stored habit itself.
/// (A separate screen model used to copy the stored fields and lost the
/// ones it did not carry at every save.)
extension HabitLook on StoredHabit {
  Color get accentColor => colorFromHex(colorHex) ?? AppTheme.primaryAccent;
  IconData get icon => HabitsStorageService.resolveIcon(iconCodePoint, category);
}
