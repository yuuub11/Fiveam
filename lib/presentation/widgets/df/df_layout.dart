// DayForge UI kit, part: Layout: cards, groups, rows, headers, folds, empty states, pages.
// Shared by every screen through df_ui.dart.
import 'package:material_ui/material_ui.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/localization/app_strings.dart';
import '../study_os_svg_icons.dart';
import 'df_core.dart';
import 'df_data.dart';
import 'df_controls.dart';
import 'df_motion.dart';

/// Card surface: 1px hairline, 16 radius, no shadow.
class DfCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry? padding;
  final Color? color;
  final Color? borderColor;
  final double radius;

  const DfCard({
    super.key,
    required this.child,
    this.padding,
    this.color,
    this.borderColor,
    this.radius = AppTheme.rCard,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: AppMotion.of(context, AppMotion.fast),
      padding: padding,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: color ?? AppTheme.surface,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: borderColor ?? AppTheme.line),
      ),
      child: child,
    );
  }
}

/// A card that holds rows separated by inset hairlines.
class DfGroup extends StatelessWidget {
  final List<Widget> children;
  final double dividerIndent;
  final Color? color;

  const DfGroup({
    super.key,
    required this.children,
    this.dividerIndent = 0,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    return DfCard(
      color: color,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              Padding(
                padding: EdgeInsets.only(left: dividerIndent),
                child: Container(height: 1, color: AppTheme.line),
              ),
            children[i],
          ],
        ],
      ),
    );
  }
}

/// Standard list row: optional leading and trailing widgets around a body.
class DfRow extends StatelessWidget {
  final Widget? leading;
  final Widget body;
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool live;
  final bool top;
  final EdgeInsetsGeometry padding;
  final Color? color;

  const DfRow({
    super.key,
    this.leading,
    required this.body,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.live = false,
    this.top = false,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    Widget row = Container(
      constraints: const BoxConstraints(minHeight: 58),
      padding: padding,
      child: Row(
        crossAxisAlignment:
            top ? CrossAxisAlignment.start : CrossAxisAlignment.center,
        children: [
          // A checkbox already carries 8px of invisible tap area on each side.
          if (leading != null) ...[
            leading!,
            SizedBox(width: leading is DfCheckbox ? 4 : 12)
          ],
          Expanded(child: body),
          if (trailing != null) ...[const SizedBox(width: 10), trailing!],
        ],
      ),
    );
    row = AnimatedContainer(
      duration: AppMotion.of(context, AppMotion.base),
      color: live ? AppTheme.accentSoft : (color ?? Colors.transparent),
      child: live
          ? Stack(
              children: [
                row,
                Positioned(
                  left: 0,
                  top: 10,
                  bottom: 10,
                  child: Container(
                    width: 3,
                    decoration: BoxDecoration(
                      color: AppTheme.primaryAccent,
                      borderRadius: const BorderRadius.horizontal(
                          right: Radius.circular(3)),
                    ),
                  ),
                ),
              ],
            )
          : row,
    );
    if (onTap != null || onLongPress != null) {
      row = DfPressable(
        onTap: onTap,
        onLongPress: onLongPress,
        scale: 0.99,
        hover: true,
        child: row,
      );
    }
    // A screen reader says the row's name with the state of its switch.
    return trailing is DfSwitch ? MergeSemantics(child: row) : row;
  }
}

/// Title + optional secondary line. Strikes through and dims when [done].
class DfRowText extends StatelessWidget {
  /// Small colored line above the title.
  final String? overline;
  final Color? overlineColor;
  final String title;
  final String? subtitle;
  final Widget? subtitleWidget;
  final bool done;
  final int titleLines;
  final int subtitleLines;
  final double titleSize;
  final FontWeight titleWeight;

  const DfRowText({
    super.key,
    this.overline,
    this.overlineColor,
    required this.title,
    this.subtitle,
    this.subtitleWidget,
    this.done = false,
    this.titleLines = 3,
    this.subtitleLines = 2,
    this.titleSize = 16,
    this.titleWeight = FontWeight.w600,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (overline != null && overline!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text(
              overline!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color:
                    done ? AppTheme.text3 : (overlineColor ?? AppTheme.text2),
              ),
            ),
          ),
        AnimatedDefaultTextStyle(
          duration: AppMotion.of(context, AppMotion.base),
          style: TextStyle(
            fontFamily: AppTheme.uiFontFamily,
            fontSize: titleSize,
            height: 1.3,
            fontWeight: titleWeight,
            letterSpacing: -0.15,
            color: done ? AppTheme.text3 : AppTheme.text,
            decoration: done ? TextDecoration.lineThrough : TextDecoration.none,
            decorationColor: AppTheme.text3,
          ),
          child: Text(title,
              maxLines: titleLines, overflow: TextOverflow.ellipsis),
        ),
        if (subtitleWidget != null)
          Padding(padding: const EdgeInsets.only(top: 2), child: subtitleWidget)
        else if (subtitle != null && subtitle!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              subtitle!,
              maxLines: subtitleLines,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                height: 1.35,
                color: done ? AppTheme.text3 : AppTheme.text2,
              ),
            ),
          ),
      ],
    );
  }
}

class DfFitText extends StatelessWidget {
  final String text;
  final TextStyle style;
  const DfFitText(this.text, {super.key, required this.style});

  @override
  Widget build(BuildContext context) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(text, maxLines: 1, softWrap: false, style: style),
      );
}

/// Start / end time column of a schedule row.
class DfTimeCol extends StatelessWidget {
  final String start;
  final String end;
  final bool done;
  const DfTimeCol(
      {super.key, required this.start, required this.end, this.done = false});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: dfScaled(context, 46),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(start,
              maxLines: 1,
              softWrap: false,
              style: dfNum(
                  size: 15,
                  height: 1.35,
                  color: done ? AppTheme.text3 : AppTheme.text)),
          Text(end,
              maxLines: 1,
              softWrap: false,
              style: dfNum(
                  size: 13,
                  height: 1.35,
                  weight: FontWeight.w400,
                  color: AppTheme.text2)),
        ],
      ),
    );
  }
}

/// "Now" marker: pulsing dot + accent text.
class DfNow extends StatefulWidget {
  final String label;
  const DfNow(this.label, {super.key});

  @override
  State<DfNow> createState() => _DfNowState();
}

class _DfNowState extends State<DfNow> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 900));
  // Built once, not on every rebuild.
  late final Animation<double> _pulse =
      Tween<double>(begin: 1, end: 0.35).animate(_c);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // "Reduce motion": a still dot. Off screen the ticker is muted anyway
    // (TickerMode), so the pulse costs nothing on hidden tabs.
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.value = 0;
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // The pulse runs all the time while visible: keep it in its own
        // layer so it does not repaint the list around it.
        RepaintBoundary(
          child: FadeTransition(
            opacity: _pulse,
            child: Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                  color: AppTheme.primaryAccent, shape: BoxShape.circle),
            ),
          ),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            widget.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: AppTheme.primaryAccent,
              fontFeatures: AppTheme.tabular,
            ),
          ),
        ),
      ],
    );
  }
}

/// Card with a title, a short summary and a body that opens on tap.
class DfFoldCard extends StatelessWidget {
  final String title;
  final String? subtitle;
  final bool open;
  final VoidCallback onToggle;
  final Widget child;
  const DfFoldCard({
    super.key,
    required this.title,
    this.subtitle,
    required this.open,
    required this.onToggle,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return DfCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            expanded: open,
            child: DfRow(
              onTap: onToggle,
              padding: const EdgeInsets.fromLTRB(16, 11, 16, 11),
              body: DfRowText(title: title, subtitle: subtitle, titleLines: 1),
              trailing: AnimatedRotation(
                turns: open ? 0.5 : 0,
                duration: AppMotion.of(context, AppMotion.base),
                curve: AppMotion.easeOut,
                child: StudyOsSvgIcons.icon(StudyOsSvgIcons.chevronDownSvg,
                    color: AppTheme.text2, size: 20),
              ),
            ),
          ),
          DfFold(
            title: '',
            showHeader: false,
            open: open,
            onToggle: onToggle,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [Container(height: 1, color: AppTheme.line), child],
            ),
          ),
        ],
      ),
    );
  }
}

/// Progress of the item that goes on now: a thin bar and the time left.
class DfLiveLine extends StatelessWidget {
  final double value;
  final String left;
  const DfLiveLine({super.key, required this.value, required this.left});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: DfBar(value: value, height: 4, color: AppTheme.success),
        ),
        const SizedBox(width: 12),
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: left,
                style: dfNum(size: 16, color: AppTheme.success),
              ),
              TextSpan(text: ' ${tr('до кінця', 'left')}'),
            ],
          ),
          style: TextStyle(fontSize: 14, height: 1.4, color: AppTheme.text2),
        ),
      ],
    );
  }
}

/// Collapsible "Done" block: header with count + chevron, animated body.
class DfFold extends StatelessWidget {
  final String title;
  final int? count;
  final bool open;
  final VoidCallback onToggle;
  final Widget child;
  final bool showHeader;

  const DfFold({
    super.key,
    required this.title,
    this.count,
    required this.open,
    required this.onToggle,
    required this.child,
    this.showHeader = true,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showHeader)
          DfPressable(
            onTap: onToggle,
            scale: 0.99,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 15),
              child: Row(
                children: [
                  Text(title,
                      style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          color: AppTheme.text2)),
                  if (count != null) ...[
                    const SizedBox(width: 6),
                    Text('$count',
                        style: dfNum(
                            size: 14,
                            weight: FontWeight.w500,
                            color: AppTheme.text2)),
                  ],
                  const Spacer(),
                  AnimatedRotation(
                    turns: open ? 0.5 : 0,
                    duration: AppMotion.of(context, AppMotion.base),
                    curve: AppMotion.easeOut,
                    child: StudyOsSvgIcons.icon(StudyOsSvgIcons.chevronDownSvg,
                        color: AppTheme.text2, size: 19),
                  ),
                ],
              ),
            ),
          ),
        ClipRect(
          child: AnimatedSize(
            duration: AppMotion.of(context, AppMotion.slow),
            curve: AppMotion.easeOut,
            alignment: Alignment.topCenter,
            child: AnimatedOpacity(
              duration: AppMotion.of(context, AppMotion.base),
              opacity: open ? 1 : 0,
              child: open
                  ? Padding(
                      padding: EdgeInsets.only(top: showHeader ? 6 : 0),
                      child: child)
                  : const SizedBox(width: double.infinity, height: 0),
            ),
          ),
        ),
      ],
    );
  }
}

/// Empty state: an icon (or [art]), a title and a hint, with no frame.
class DfEmpty extends StatelessWidget {
  final String svg;
  final String title;
  final String? text;

  /// Drawn instead of the icon.
  final Widget? art;
  const DfEmpty({
    super.key,
    this.svg = '',
    required this.title,
    this.text,
    this.art,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 34, 20, 26),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 300),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              art ?? StudyOsSvgIcons.icon(svg, color: AppTheme.text3, size: 30),
              SizedBox(height: art == null ? 10 : 18),
              Text(title,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 18,
                      height: 1.35,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.text)),
              if (text != null) ...[
                const SizedBox(height: 6),
                Text(text!,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 15, height: 1.35, color: AppTheme.text2)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Screen header: large title, optional subtitle, actions on the right.
class DfHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final VoidCallback? onBack;

  /// Shown right after the title on the same line (e.g. a month picker).
  final Widget? titleTrailing;

  /// Drawn instead of [title] (the plan's big day number).
  final Widget? titleWidget;

  const DfHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const [],
    this.onBack,
    this.titleTrailing,
    this.titleWidget,
  });

  /// A tab name shrinks on a narrow phone: "Deep Work" was cut there.
  Widget _title(bool sub) {
    final text = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: sub ? 27 : 34,
        height: 1.15,
        fontWeight: FontWeight.w600,
        letterSpacing: sub ? -0.8 : -1.1,
        color: AppTheme.text,
      ),
    );
    return sub
        ? text
        : FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: text,
          );
  }

  @override
  Widget build(BuildContext context) {
    final sub = onBack != null;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 60),
      child: Row(
        children: [
          if (sub) ...[
            Transform.translate(
              offset: const Offset(-8, 0),
              child: DfIconButton(
                  svg: StudyOsSvgIcons.backSvg,
                  tooltip: tr('Назад', 'Back'),
                  onTap: onBack),
            ),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    titleWidget ?? _title(sub),
                    ?titleTrailing,
                  ],
                ),
                if (subtitle != null && subtitle!.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 13.5,
                          color: AppTheme.text2,
                          fontFeatures: AppTheme.tabular),
                    ),
                  ),
              ],
            ),
          ),
          ...actions,
        ],
      ),
    );
  }
}

/// Inline banner (warning or info).
class DfBanner extends StatelessWidget {
  final String text;
  final Color? color;
  final String svg;
  final Widget? action;
  const DfBanner({
    super.key,
    required this.text,
    this.color,
    this.svg = StudyOsSvgIcons.alertTriangleSvg,
    this.action,
  });

  @override
  Widget build(BuildContext context) {
    final c = color ?? AppTheme.warning;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
          color: AppTheme.soft(c, 0.11),
          borderRadius: BorderRadius.circular(13)),
      child: Row(
        children: [
          StudyOsSvgIcons.icon(svg, color: c, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(text,
                style: TextStyle(
                    fontSize: 13, height: 1.35, color: AppTheme.text)),
          ),
          if (action != null) ...[const SizedBox(width: 10), action!],
        ],
      ),
    );
  }
}

/// Icon tile used at the start of settings rows.
class DfIconTile extends StatelessWidget {
  final String svg;
  final Color? color;
  final bool active;
  const DfIconTile(this.svg, {super.key, this.color, this.active = false});

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: AppMotion.of(context, AppMotion.fast),
      width: 32,
      height: 32,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: active ? AppTheme.accentFill : AppTheme.surface2,
        borderRadius: BorderRadius.circular(9),
      ),
      child: StudyOsSvgIcons.icon(svg,
          color: active ? AppTheme.accentFg : (color ?? AppTheme.text2),
          size: 18),
    );
  }
}

/// Wraps page content: phone padding or centered desktop column.
class DfPage extends StatefulWidget {
  final List<Widget> children;
  final double maxWidth;
  final ScrollController? controller;
  final double bottomSpace;

  const DfPage({
    super.key,
    required this.children,
    this.maxWidth = 720,
    this.controller,
    this.bottomSpace = 120,
  });

  @override
  State<DfPage> createState() => _DfPageState();
}

class _DfPageState extends State<DfPage> with DfReplayListener {
  late final ScrollController _own = ScrollController();
  ScrollController get _ctrl => widget.controller ?? _own;

  /// A tab that is shown again starts from the top (prototype behaviour).
  @override
  void onReplay() {
    if (_ctrl.hasClients) _ctrl.jumpTo(0);
  }

  @override
  void dispose() {
    _own.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final desk = dfIsDesktop(context);
    return SafeArea(
      bottom: false,
      child: SingleChildScrollView(
        controller: _ctrl,
        padding: EdgeInsets.fromLTRB(desk ? 32 : 16, desk ? 22 : 4,
            desk ? 32 : 16, desk ? 48 : widget.bottomSpace),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
                maxWidth: desk ? widget.maxWidth : double.infinity),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < widget.children.length; i++) ...[
                  if (i > 0) const SizedBox(height: 14),
                  DfEnter(index: i, child: widget.children[i]),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
