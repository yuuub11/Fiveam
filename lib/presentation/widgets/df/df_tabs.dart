import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import 'df_controls.dart';
import 'df_core.dart';

/// Underlined tabs with chips on the same line. Not Flutter's TabBar: it
/// takes the whole line, and here the day chips stand next to the tabs.
class DfTabs<T> extends StatelessWidget {
  final List<DfSeg<T>> items;
  final T value;
  final ValueChanged<T> onChanged;

  /// Chips on the right (days, weeks).
  final List<Widget> chips;
  final bool showChips;

  /// Tabs share the whole width.
  final bool fill;

  const DfTabs({
    super.key,
    required this.items,
    required this.value,
    required this.onChanged,
    this.chips = const [],
    this.showChips = true,
    this.fill = false,
  });

  Widget _tab(BuildContext context, DfSeg<T> it) {
    final on = it.value == value;
    return Semantics(
      button: true,
      selected: on,
      child: DfPressable(
        onTap: () => onChanged(it.value),
        child: AnimatedContainer(
          duration: AppMotion.of(context, AppMotion.fast),
          height: 48,
          constraints: const BoxConstraints(minWidth: 48),
          padding: const EdgeInsets.symmetric(horizontal: 2),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                width: 2,
                color: on ? AppTheme.primaryAccent : Colors.transparent,
              ),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: AnimatedDefaultTextStyle(
                  duration: AppMotion.of(context, AppMotion.fast),
                  style: TextStyle(
                    fontFamily: AppTheme.uiFontFamily,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: on ? AppTheme.text : AppTheme.text2,
                  ),
                  child: Text(
                    it.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              if (it.count != null) ...[
                const SizedBox(width: 7),
                AnimatedContainer(
                  duration: AppMotion.of(context, AppMotion.fast),
                  constraints:
                      const BoxConstraints(minWidth: 22, minHeight: 22),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  decoration: BoxDecoration(
                    color: on ? AppTheme.accentFill : AppTheme.surface2,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Center(
                    widthFactor: 1,
                    heightFactor: 1,
                    child: Text(
                      '${it.count}',
                      style: dfNum(
                        size: 13,
                        color: on ? AppTheme.accentFg : AppTheme.text,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tabs = [for (final it in items) _tab(context, it)];
    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: AppTheme.line)),
      ),
      child: fill
          ? Row(children: [for (final t in tabs) Expanded(child: t)])
          // A narrow screen or a large font moves the chips to a new line.
          : LayoutBuilder(
              builder: (context, box) => Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.end,
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: box.maxWidth),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var i = 0; i < tabs.length; i++) ...[
                          if (i > 0) const SizedBox(width: 18),
                          Flexible(child: tabs[i]),
                        ],
                      ],
                    ),
                  ),
                  if (chips.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Visibility(
                        visible: showChips,
                        maintainSize: true,
                        maintainAnimation: true,
                        maintainState: true,
                        child: DfChipRow(chips: chips),
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}

/// Day or week chips in one line.
class DfChipRow extends StatelessWidget {
  final List<Widget> chips;
  const DfChipRow({super.key, required this.chips});

  @override
  Widget build(BuildContext context) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < chips.length; i++) ...[
              if (i > 0) const SizedBox(width: 3),
              chips[i],
            ],
          ],
        ),
      );
}

class DfColumnHead extends StatelessWidget {
  final String text;
  final int? count;
  final List<Widget> chips;
  const DfColumnHead(this.text, {super.key, this.count, this.chips = const []});

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: BoxConstraints(minHeight: dfScaled(context, 55)),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: AppTheme.line)),
      ),
      padding: const EdgeInsets.only(bottom: 6),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          Text.rich(
              TextSpan(
                text: text,
                children: [
                  if (count != null)
                    TextSpan(
                      text: '  $count',
                      style: dfNum(size: 14, color: AppTheme.text2),
                    ),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.3,
                color: AppTheme.text,
              ),
          ),
          if (chips.isNotEmpty) DfChipRow(chips: chips),
        ],
      ),
    );
  }
}

/// Two-line chip: a small word over a number ("пн / 21"). The chosen one is
/// filled with the accent.
class DfDayChip extends StatelessWidget {
  final String top;
  final String? main;
  final bool selected;
  final VoidCallback onTap;

  /// Dots under the number: how many items the day has. Null = no dot line.
  final int? dots;
  final double height;

  /// [top] alone, as a large number.
  final bool big;

  /// What a screen reader says ("Понеділок, 21 грудня").
  final String? semantic;

  const DfDayChip({
    super.key,
    required this.top,
    this.main,
    required this.selected,
    required this.onTap,
    this.dots,
    this.height = 48,
    this.big = false,
    this.semantic,
  });

  @override
  Widget build(BuildContext context) {
    final fg = selected ? AppTheme.accentFg : AppTheme.text2;
    return Semantics(
      button: true,
      selected: selected,
      label: semantic,
      onTap: semantic != null ? onTap : null,
      excludeSemantics: semantic != null,
      child: DfPressable(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        hover: !selected,
        child: AnimatedContainer(
          duration: AppMotion.of(context, AppMotion.fast),
          constraints: BoxConstraints(minWidth: 46, minHeight: height),
          padding: const EdgeInsets.symmetric(horizontal: 5),
          decoration: BoxDecoration(
            color: selected
                ? AppTheme.accentFill
                : AppTheme.accentFill.withValues(alpha: 0),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  top,
                  maxLines: 1,
                  style: big
                      ? dfNum(size: 17, color: fg)
                      : TextStyle(
                          fontSize: 12,
                          height: 1.15,
                          fontWeight: FontWeight.w500,
                          color: fg,
                        ),
                ),
                if (main != null)
                  Text(
                    main!,
                    maxLines: 1,
                    style: dfNum(size: 16, height: 1.15, color: fg),
                  ),
                if (dots != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: SizedBox(
                      height: 4,
                      // Seven dots are wider than a chip on a small phone.
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // Seven class slots a day at most.
                            for (var i = 0; i < dots!.clamp(0, 7); i++)
                              Container(
                                width: 4,
                                height: 4,
                                margin: EdgeInsets.only(left: i == 0 ? 0 : 2),
                                decoration: BoxDecoration(
                                  color: fg,
                                  shape: BoxShape.circle,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
