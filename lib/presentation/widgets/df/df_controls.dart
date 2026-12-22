// DayForge UI kit, part: Controls: buttons, segmented control, checkbox, switch, chips, tags, colour picker.
// Shared by every screen through df_ui.dart.
import '../../../data/services/done_feedback.dart';
import 'package:flutter/foundation.dart';
import '../../../data/services/ui_prefs_service.dart';
import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/localization/app_strings.dart';
import '../study_os_svg_icons.dart';
import '../../../core/utils/color_hex.dart';
import 'df_core.dart';
import 'df_overlays.dart';

/// One option of a [DfSegmented].
class DfSeg<T> {
  final T value;
  final String label;
  final int? count;
  final Widget? child;
  const DfSeg(this.value, this.label, {this.count, this.child});
}

/// Segmented control: recessed track with a thumb that slides to the selection.
class DfSegmented<T> extends StatelessWidget {
  final List<DfSeg<T>> items;
  final T? value;
  final ValueChanged<T> onChanged;
  final double height;
  final double fontSize;

  const DfSegmented({
    super.key,
    required this.items,
    required this.value,
    required this.onChanged,
    this.height = 44,
    this.fontSize = 15,
  });

  const DfSegmented.small({
    super.key,
    required this.items,
    required this.value,
    required this.onChanged,
  })  : height = 44,
        fontSize = 15;

  @override
  Widget build(BuildContext context) {
    // No items: nothing to show (1 / 0 would break the layout).
    if (items.isEmpty) return const SizedBox.shrink();
    final n = items.length;
    final idx = items.indexWhere((e) => e.value == value);
    final x = n <= 1 ? 0.0 : -1 + 2 * (math.max(idx, 0) / (n - 1));
    return Container(
      height: height,
      padding: const EdgeInsets.all(AppTheme.ctlInset),
      decoration: BoxDecoration(
        color: AppTheme.track,
        borderRadius: BorderRadius.circular(AppTheme.rCtl),
        border: Border.all(color: AppTheme.line),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            alignment: Alignment(x, 0),
            duration: AppMotion.of(context, AppMotion.slide),
            curve: AppMotion.easeOut,
            child: FractionallySizedBox(
              widthFactor: 1 / n,
              heightFactor: 1,
              child: AnimatedOpacity(
                opacity: idx < 0 ? 0 : 1,
                duration: AppMotion.of(context, AppMotion.fast),
                child: Container(
                  decoration: BoxDecoration(
                    color: AppTheme.thumb,
                    borderRadius: BorderRadius.circular(AppTheme.rCtlInner),
                    border: Border.all(color: AppTheme.line),
                    // Dark themes show depth with the lighter thumb
                    // surface; a shadow is lost on a dark track.
                    boxShadow: AppTheme.isDark
                        ? null
                        : const [
                            BoxShadow(
                                color: Color(0x29000000),
                                offset: Offset(0, 1),
                                blurRadius: 2),
                          ],
                  ),
                ),
              ),
            ),
          ),
          Row(
            children: [
              for (final it in items)
                Expanded(
                  child: DfPressable(
                    onTap: () => onChanged(it.value),
                    child: Center(
                      child: it.child ??
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: AnimatedDefaultTextStyle(
                                  duration: AppMotion.of(context, AppMotion.fast),
                                  style: TextStyle(
                                    fontFamily: AppTheme.uiFontFamily,
                                    fontSize: fontSize,
                                    fontWeight: FontWeight.w600,
                                    color: it.value == value
                                        ? AppTheme.text
                                        : AppTheme.text2,
                                  ),
                                  child: Text(it.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis),
                                ),
                              ),
                              if (it.count != null) ...[
                                const SizedBox(width: 6),
                                Text('${it.count}',
                                    style: dfNum(
                                        size: 12,
                                        weight: FontWeight.w500,
                                        color: AppTheme.text3)),
                              ],
                            ],
                          ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Checkbox: Flutter's [Checkbox] in the app's look (shape, colours and
/// border from here and from the theme). It brings focus, Space and Enter,
/// the screen-reader state and a 48 dp tap area, instead of a hand-made copy.
class DfCheckbox extends StatelessWidget {
  final bool value;
  final VoidCallback? onTap;
  final Color? color;
  final bool colorBorder;
  final double size;

  /// A circle: plan items and tasks.
  final bool round;

  const DfCheckbox({
    super.key,
    required this.value,
    this.onTap,
    this.color,
    this.colorBorder = false,
    this.size = 24,
    this.round = false,
  });

  @override
  Widget build(BuildContext context) {
    final c = color ?? AppTheme.accentFill;
    // On a habit's own colour the mark follows that colour's brightness
    // (a dark blue habit in the dark theme needs a white mark).
    final onColor = color == null
        ? AppTheme.accentFg
        : (c.computeLuminance() > 0.5
            ? const Color(0xFF0B0D10)
            : Colors.white);
    final box = Checkbox(
      value: value,
      onChanged: onTap == null
          ? null
          : (_) {
              if (!value) DoneFeedback.done();
              onTap!();
            },
      fillColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.selected) ? c : Colors.transparent),
      checkColor: onColor,
      side: BorderSide(
          color: colorBorder ? c : AppTheme.control, width: 1.75),
      shape: round
          ? const CircleBorder()
          : RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      materialTapTargetSize: MaterialTapTargetSize.padded,
    );
    // The Material box is 18 px: [size] scales the look; the layout and
    // the tap area stay 48 dp.
    return SizedBox.square(
      dimension: 48,
      child: size == 18
          ? box
          : Transform.scale(scale: size / 18, child: box),
    );
  }
}

enum DfButtonKind { primary, secondary, danger, ghost }

/// Button. Height 48 (or 34 when [small]). Shows a spinner while [busy].
class DfButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final String? svg;
  final IconData? icon;
  final DfButtonKind kind;
  final bool small;
  final bool expand;
  final bool busy;

  const DfButton({
    super.key,
    required this.label,
    this.onTap,
    this.svg,
    this.icon,
    this.kind = DfButtonKind.primary,
    this.small = false,
    this.expand = false,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    final (Color bg, Color fg, Color? bd) = switch (kind) {
      DfButtonKind.primary => (AppTheme.accentFill, AppTheme.accentFg, null),
      DfButtonKind.secondary => (
          AppTheme.surface2,
          AppTheme.text,
          AppTheme.line
        ),
      DfButtonKind.danger => (
          AppTheme.soft(AppTheme.danger),
          AppTheme.danger,
          null
        ),
      DfButtonKind.ghost => (Colors.transparent, AppTheme.primaryAccent, null),
    };
    final enabled = onTap != null && !busy;
    final iconSize = small ? 16.0 : 18.0;
    return DfPressable(
      // An action button closes the keyboard first (Save key, Save group,
      // Send…), so the result is not hidden behind it.
      onTap: enabled
          ? () {
              FocusManager.instance.primaryFocus?.unfocus();
              onTap!();
            }
          : null,
      child: AnimatedOpacity(
        duration: AppMotion.of(context, AppMotion.fast),
        opacity: enabled ? 1 : 0.6,
        child: AnimatedContainer(
          duration: AppMotion.of(context, AppMotion.fast),
          height: small ? 36 : 52,
          width: expand ? double.infinity : null,
          padding: EdgeInsets.symmetric(horizontal: small ? 12 : 18),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(small ? 10 : AppTheme.rBtn),
            border: bd == null ? null : Border.all(color: bd),
          ),
          child: Row(
            mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (busy) ...[
                SizedBox(
                  width: iconSize,
                  height: iconSize,
                  child: CircularProgressIndicator(strokeWidth: 2, color: fg),
                ),
                const SizedBox(width: 8),
              ] else if (svg != null) ...[
                StudyOsSvgIcons.icon(svg!, color: fg, size: iconSize),
                const SizedBox(width: 8),
              ] else if (icon != null) ...[
                Icon(icon, color: fg, size: iconSize),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: fg,
                    fontSize: small ? 13.5 : 15,
                    fontWeight: small ? FontWeight.w500 : FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Square icon button, 40x40 (32 when [small]).
class DfIconButton extends StatelessWidget {
  final String? svg;
  final IconData? icon;
  final VoidCallback? onTap;
  final String? tooltip;
  final bool small;
  final Color? color;
  final bool filled;

  const DfIconButton({
    super.key,
    this.svg,
    this.icon,
    this.onTap,
    this.tooltip,
    this.small = false,
    this.color,
    this.filled = false,
  });

  @override
  Widget build(BuildContext context) {
    final s = small ? 32.0 : 40.0;
    // A finger needs 48 dp (Material and Android rules): on a phone the
    // tap area is 48 around the same 40 / 32 look. With a mouse the look
    // and the area stay the same size.
    final touch = defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    final hit = touch ? 48.0 : s;
    final c = color ?? (small ? AppTheme.text3 : AppTheme.text2);
    final r = BorderRadius.circular(small ? 9 : 12);
    return DfPressable(
      onTap: onTap,
      // A close button without its own tooltip still says what it does
      // (screen readers read the tooltip).
      tooltip: tooltip ??
          (svg == StudyOsSvgIcons.closeSvg ? tr('Закрити', 'Close') : null),
      hover: !filled,
      borderRadius: r,
      child: SizedBox(
        width: hit,
        height: hit,
        child: Center(
          child: Container(
        width: s,
        height: s,
        alignment: Alignment.center,
        decoration: filled
            ? BoxDecoration(
                color: AppTheme.surface2,
                borderRadius: r,
                border: Border.all(color: AppTheme.line),
              )
            : null,
        // A new icon (play / pause, search / list) swaps with a blur.
        child: DfIconSwap(
          swapKey: svg ?? icon ?? '',
          child: svg != null
              ? StudyOsSvgIcons.icon(svg!, color: c, size: small ? 17 : 20)
              : Icon(icon, color: c, size: small ? 17 : 20),
        ),
          ),
        ),
      ),
    );
  }
}

/// Filter chip. The selected chip is filled with the accent.
class DfChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final Color? dot;
  final Widget? leading;

  const DfChip({
    super.key,
    required this.label,
    this.selected = false,
    this.onTap,
    this.dot,
    this.leading,
  });

  @override
  Widget build(BuildContext context) {
    return DfPressable(
      onTap: onTap,
      minTouch: 48,
      child: AnimatedContainer(
        duration: AppMotion.of(context, AppMotion.fast),
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          // A tint, not a surface: it shows on the page and in a sheet.
          color: selected ? AppTheme.accentFill : AppTheme.chip,
          borderRadius: BorderRadius.circular(11),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (leading != null) ...[leading!, const SizedBox(width: 7)],
            if (dot != null) ...[
              Container(
                  width: 8,
                  height: 8,
                  decoration:
                      BoxDecoration(color: dot, shape: BoxShape.circle)),
              const SizedBox(width: 7),
            ],
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: selected ? AppTheme.accentFg : AppTheme.text2,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Small colored label. Background is the same color at 13%.
class DfTag extends StatelessWidget {
  final String label;
  final Color? color;
  final String? svg;

  /// Solid fill (KPI pair types); default: a soft tint of [color].
  final Color? background;
  const DfTag(this.label, {super.key, this.color, this.svg, this.background});

  @override
  Widget build(BuildContext context) {
    final c = color ?? AppTheme.text2;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: background ?? AppTheme.soft(c),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (svg != null) ...[
            StudyOsSvgIcons.icon(svg!, color: c, size: 12),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                height: 1.1,
                fontWeight: FontWeight.w500,
                color: c,
                fontFeatures: AppTheme.tabular,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Status pill with an optional leading dot.
class DfPill extends StatelessWidget {
  final String label;
  final Color? color;
  final bool dot;
  const DfPill(this.label, {super.key, this.color, this.dot = false});

  @override
  Widget build(BuildContext context) {
    final c = color ?? AppTheme.text2;
    return Container(
      height: 24,
      padding: const EdgeInsets.symmetric(horizontal: 9),
      decoration: BoxDecoration(
          color: AppTheme.soft(c), borderRadius: BorderRadius.circular(999)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dot) ...[
            Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
            const SizedBox(width: 6),
          ],
          Text(label,
              style: TextStyle(
                  fontSize: 12, fontWeight: FontWeight.w500, color: c)),
        ],
      ),
    );
  }
}

/// Streak counter. The number bumps when it changes.
class DfStreak extends StatelessWidget {
  final int days;

  /// Show even when the user hides streaks (settings preview).
  final bool force;
  /// Color of the zero on a colored card.
  final Color? onCard;
  const DfStreak(
      {super.key, required this.days, this.force = false, this.onCard});

  @override
  Widget build(BuildContext context) {
    // Settings → Personalization → Habits: hide streaks or short ones.
    final ui = UiPrefsService();
    if (!force && (!ui.showStreaks || days < ui.streakMin)) {
      return const SizedBox.shrink();
    }
    // No streak: a quiet zero, not an empty flame.
    if (AppTheme.streakLevel(days) == 0) {
      return SizedBox(
        width: 24,
        child: Text(
          '0',
          textAlign: TextAlign.center,
          style: dfNum(size: 13, color: onCard ?? AppTheme.text2),
        ),
      );
    }
    final fg = AppTheme.streakFg;
    return AnimatedContainer(
      duration: AppMotion.of(context, AppMotion.base),
      constraints: const BoxConstraints(minHeight: 24),
      padding: const EdgeInsets.fromLTRB(7, 0, 9, 0),
      decoration: BoxDecoration(
        color: AppTheme.streakColor(days),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Semantics(
        label: tr('Серія $days дн', '$days-day streak'),
        excludeSemantics: true,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            StudyOsSvgIcons.icon(StudyOsSvgIcons.flameSvg, color: fg, size: 13),
            const SizedBox(width: 3),
            TweenAnimationBuilder<double>(
              key: ValueKey(days),
              tween: Tween(begin: 1.14, end: 1),
              duration: AppMotion.of(context, const Duration(milliseconds: 320)),
              curve: AppMotion.easeOut,
              builder: (_, s, child) => Transform.scale(scale: s, child: child),
              child: Text('$days', style: dfNum(size: 13, weight: FontWeight.w700, color: fg)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Switch: Flutter's [Switch] in the app's colours (theme switchTheme):
/// focus, keyboard and screen-reader state come with it.
class DfSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;
  const DfSwitch({super.key, required this.value, this.onChanged});

  @override
  Widget build(BuildContext context) =>
      Switch(value: value, onChanged: onChanged);
}

/// Radio mark: the inner dot scales in.
class DfRadio extends StatelessWidget {
  final bool selected;
  const DfRadio({super.key, required this.selected});

  @override
  Widget build(BuildContext context) => Semantics(
        selected: selected,
        inMutuallyExclusiveGroup: true,
        child: _mark(context),
      );

  Widget _mark(BuildContext context) {
    return AnimatedContainer(
      duration: AppMotion.of(context, AppMotion.fast),
      width: 20,
      height: 20,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: selected ? AppTheme.primaryAccent : AppTheme.control,
          width: 1.75,
        ),
      ),
      child: AnimatedScale(
        scale: selected ? 1 : 0.3,
        duration: AppMotion.of(context, AppMotion.base),
        curve: AppMotion.easeOut,
        child: AnimatedOpacity(
          opacity: selected ? 1 : 0,
          duration: AppMotion.of(context, AppMotion.fast),
          child: Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
                color: AppTheme.primaryAccent, shape: BoxShape.circle),
          ),
        ),
      ),
    );
  }
}

/// Section label with an optional count and a trailing action.
class DfLabel extends StatelessWidget {
  final String text;
  final int? count;
  final Widget? trailing;
  const DfLabel(this.text, {super.key, this.count, this.trailing});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 2, 2, 0),
      child: Row(
        children: [
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.text3),
                  ),
                ),
                if (count != null && trailing != null) ...[
                  const SizedBox(width: 6),
                  Text('$count',
                      style: dfNum(
                          size: 12,
                          weight: FontWeight.w500,
                          color: AppTheme.text3)),
                ],
              ],
            ),
          ),
          if (trailing != null)
            trailing!
          else if (count != null)
            Text('$count',
                style: dfNum(
                    size: 14, weight: FontWeight.w500, color: AppTheme.text2)),
        ],
      ),
    );
  }
}

/// Text-style action (accent color), used in labels and rows.
class DfLink extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final String? svg;
  final Color? color;
  const DfLink(this.label, {super.key, this.onTap, this.svg, this.color});

  @override
  Widget build(BuildContext context) {
    final c = color ?? AppTheme.primaryAccent;
    return DfPressable(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (svg != null) ...[
              StudyOsSvgIcons.icon(svg!, color: c, size: 14),
              const SizedBox(width: 5),
            ],
            Text(label,
                maxLines: 1,
                style: TextStyle(
                    fontSize: 13, fontWeight: FontWeight.w500, color: c)),
          ],
        ),
      ),
    );
  }
}

/// Floating action button, 54x54.
class DfFab extends StatelessWidget {
  final String svg;
  final VoidCallback onTap;
  final bool primary;
  final String? tooltip;
  const DfFab({
    super.key,
    required this.svg,
    required this.onTap,
    this.primary = true,
    this.tooltip,
  });

  @override
  Widget build(BuildContext context) {
    return DfPressable(
      onTap: onTap,
      scale: 0.93,
      tooltip: tooltip,
      child: Container(
        width: 54,
        height: 54,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: primary ? AppTheme.accentFill : AppTheme.elev,
          borderRadius: BorderRadius.circular(18),
          border: primary ? null : Border.all(color: AppTheme.line),
          boxShadow: AppTheme.fabShadow,
        ),
        child: StudyOsSvgIcons.icon(svg,
            color: primary ? AppTheme.accentFg : AppTheme.text,
            size: primary ? 24 : 22),
      ),
    );
  }
}

/// Free color picker: saturation/brightness square, hue slider, HEX field, preview.
class DfColorPickerSheet extends StatefulWidget {
  final Color initial;
  final ValueChanged<Color> onPicked;
  const DfColorPickerSheet(
      {super.key, required this.initial, required this.onPicked});

  @override
  State<DfColorPickerSheet> createState() => _DfColorPickerSheetState();
}

class _DfColorPickerSheetState extends State<DfColorPickerSheet> {
  // Compiled once, not on every typed character.
  static final RegExp _hexRe = RegExp(r'^[0-9a-fA-F]{6}$');
  late HSVColor _hsv = HSVColor.fromColor(widget.initial);
  late final TextEditingController _hex =
      TextEditingController(text: _hexOf(widget.initial));
  bool _hexError = false;

  static String _hexOf(Color c) => colorToHex(c).substring(1).toUpperCase();

  void _set(HSVColor v) {
    setState(() {
      _hsv = v;
      _hex.text = _hexOf(v.toColor());
      _hexError = false;
    });
  }

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = _hsv.toColor();
    return DfSheetBody(
      title: tr('Свій колір', 'Custom color'),
      children: [
        LayoutBuilder(builder: (_, box) {
          final w = box.maxWidth;
          const h = 170.0;
          // A zero width (first layout) would give NaN.
          void pickSv(Offset p) => w <= 0 ? null : _set(_hsv
              .withSaturation((p.dx / w).clamp(0.0, 1.0))
              .withValue(1 - (p.dy / h).clamp(0.0, 1.0)));
          return GestureDetector(
            onPanDown: (d) => pickSv(d.localPosition),
            onPanUpdate: (d) => pickSv(d.localPosition),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppTheme.rCtl),
              child: SizedBox(
                height: h,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(colors: [
                            Colors.white,
                            HSVColor.fromAHSV(1, _hsv.hue, 1, 1).toColor(),
                          ]),
                        ),
                      ),
                    ),
                    const Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Colors.transparent, Colors.black],
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: _hsv.saturation * w - 10,
                      top: (1 - _hsv.value) * h - 10,
                      child: Container(
                        width: 20,
                        height: 20,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2.5),
                          boxShadow: const [
                            BoxShadow(color: Color(0x55000000), blurRadius: 4)
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }),
        LayoutBuilder(builder: (_, box) {
          final w = box.maxWidth;
          void pickHue(double x) => w <= 0
              ? null
              : _set(_hsv.withHue((x / w).clamp(0.0, 1.0) * 360));
          return GestureDetector(
            onPanDown: (d) => pickHue(d.localPosition.dx),
            onPanUpdate: (d) => pickHue(d.localPosition.dx),
            child: SizedBox(
              height: 28,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.centerLeft,
                children: [
                  Container(
                    height: 14,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(7),
                      gradient: LinearGradient(colors: [
                        for (var i = 0; i <= 6; i++)
                          HSVColor.fromAHSV(1, i * 60.0, 1, 1).toColor(),
                      ]),
                    ),
                  ),
                  Positioned(
                    left: _hsv.hue / 360 * w - 12,
                    child: Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        color: HSVColor.fromAHSV(1, _hsv.hue, 1, 1).toColor(),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2.5),
                        boxShadow: const [
                          BoxShadow(color: Color(0x55000000), blurRadius: 4)
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        }),
        Row(
          children: [
            AnimatedContainer(
              duration: AppMotion.of(context, AppMotion.fast),
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(AppTheme.rCtl),
                border: Border.all(color: AppTheme.line),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _hex,
                maxLength: 6,
                style: TextStyle(
                    color: AppTheme.text,
                    fontSize: 15,
                    fontFeatures: AppTheme.tabular),
                decoration: InputDecoration(
                  counterText: '',
                  prefixText: '# ',
                  hintText: 'RRGGBB',
                  errorText: _hexError
                      ? tr('Формат: 6 символів 0-9 A-F', 'Format: 6 hex digits')
                      : null,
                ),
                onChanged: (v) {
                  final parsed = _hexRe.hasMatch(v) ? colorFromHex(v) : null;
                  setState(() {
                    _hexError = v.length == 6 && parsed == null;
                    if (parsed != null) _hsv = HSVColor.fromColor(parsed);
                  });
                },
              ),
            ),
          ],
        ),
        DfButton(
          label: tr('Обрати колір', 'Use color'),
          expand: true,
          onTap: () {
            widget.onPicked(color);
            Navigator.pop(context);
          },
        ),
      ],
    );
  }
}
