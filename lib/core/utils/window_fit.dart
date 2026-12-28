import 'dart:math' as math;
import 'dart:ui' show Size;

Size fitWindowSize(Size want, Size screen, {double chrome = 100}) {
  if (screen.width <= 0 || screen.height <= 0) return want;
  return Size(
    math.min(want.width, screen.width * 0.94),
    math.min(want.height, math.max(320, screen.height - chrome)),
  );
}

Size fitMinimumSize(Size min, Size start) => Size(
      math.min(min.width, start.width),
      math.min(min.height, start.height),
    );
