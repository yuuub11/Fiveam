import 'dart:async';
import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import '../../../core/localization/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../study_os_svg_icons.dart';
import 'df_core.dart';
import 'df_controls.dart';

class DfSheetBody extends StatelessWidget {
  final String? title;
  final String? subtitle;
  final List<Widget> children;
  final bool showClose;

  final Widget? trailing;
  final double gap;

  final Widget? footer;

  const DfSheetBody({
    super.key,
    this.title,
    this.subtitle,
    required this.children,
    this.showClose = false,
    this.trailing,
    this.gap = 14,
    this.footer,
  });

  @override
  Widget build(BuildContext context) {
    final desk = dfIsDesktop(context);
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!desk)
          Center(
            child: Container(
              width: 38,
              height: 4,
              margin: const EdgeInsets.only(top: 11, bottom: 11),
              decoration: BoxDecoration(
                  color: AppTheme.lineStrong,
                  borderRadius: BorderRadius.circular(2)),
            ),
          )
        else
          const SizedBox(height: 22),
        if (title != null)
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title!,
                        style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.4,
                            color: AppTheme.text)),
                    if (subtitle != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(subtitle!,
                            style:
                                TextStyle(fontSize: 13, color: AppTheme.text2)),
                      ),
                  ],
                ),
              ),
              ?trailing,
              if (showClose)
                DfIconButton(
                    svg: StudyOsSvgIcons.closeSvg,
                    tooltip: tr('Закрити', 'Close'),
                    onTap: () => Navigator.of(context).maybePop()),
            ],
          ),
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0 || title != null) SizedBox(height: gap),
          children[i],
        ],
      ],
    );
    return RepaintBoundary(
      child: Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.9,
        maxWidth: desk ? 460 : double.infinity,
      ),
      decoration: BoxDecoration(
        color: AppTheme.elev,
        borderRadius: desk
            ? BorderRadius.circular(20)
            : const BorderRadius.vertical(
                top: Radius.circular(AppTheme.rSheet)),
        border: desk
            ? Border.all(color: AppTheme.line)
            : Border(top: BorderSide(color: AppTheme.line)),
        boxShadow: AppTheme.floatShadow,
      ),
      child: SafeArea(
        top: false,
        child: footer == null
            ? SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 22),
                child: _AboveKeyboard(child: RepaintBoundary(child: body)),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: ShaderMask(
                      blendMode: BlendMode.dstIn,
                      shaderCallback: (r) => LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: const [Colors.black, Colors.transparent],
                        stops: [1 - 16 / math.max(r.height, 16), 1],
                      ).createShader(r),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
                        child: RepaintBoundary(child: body),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 0, 18, 22),
                    child: _AboveKeyboard(child: footer!),
                  ),
                ],
              ),
      ),
      ),
    );
  }
}

class _AboveKeyboard extends StatelessWidget {
  final Widget child;
  const _AboveKeyboard({required this.child});

  @override
  Widget build(BuildContext context) => Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: child,
      );
}

class DfStillUnderSheet extends StatelessWidget {
  final Widget child;
  const DfStillUnderSheet({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final data = MediaQuery.of(context);
    final onTop = ModalRoute.isCurrentOf(context) ?? true;
    return MediaQuery(
      data: onTop
          ? data
          : data.copyWith(
              viewInsets: EdgeInsets.zero, padding: data.viewPadding),
      child: child,
    );
  }
}

void disposeAfterClose(List<ChangeNotifier> controllers) {
  Future<void> run() async {
    await Future<void>.delayed(const Duration(milliseconds: 600));
    var foregroundWaits = 0;
    while (foregroundWaits < 18) {
      final state = WidgetsBinding.instance.lifecycleState;
      final inBackground =
          state != null && state != AppLifecycleState.resumed;
      if (!inBackground && !WidgetsBinding.instance.hasScheduledFrame) {
        break;
      }
      if (!inBackground) foregroundWaits++;
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    for (final c in controllers) {
      c.dispose();
    }
  }

  run();
}

class _NoSkipVsync implements TickerProvider {
  static const _longest = Duration(milliseconds: 34);
  static const _step = Duration(milliseconds: 16);

  const _NoSkipVsync();

  @override
  Ticker createTicker(TickerCallback onTick) {
    var last = Duration.zero;
    var lost = Duration.zero;
    return Ticker((elapsed) {
      if (elapsed < last) last = lost = Duration.zero;
      final passed = elapsed - last;
      if (passed > _longest * timeDilation) {
        lost += passed - _step * timeDilation;
      }
      last = elapsed;
      onTick(elapsed - lost);
    });
  }
}

class _SheetMotion extends StatefulWidget {
  final AnimationController controller;
  final Widget child;
  const _SheetMotion({required this.controller, required this.child});

  @override
  State<_SheetMotion> createState() => _SheetMotionState();
}

class _SheetMotionState extends State<_SheetMotion> {
  @override
  void dispose() {
    widget.controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

Future<T?> showDfSheet<T>(BuildContext context,
    {required WidgetBuilder builder}) {
  final content = Builder(builder: builder);
  if (dfIsDesktop(context)) {
    return showGeneralDialog<T>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: AppTheme.scrim,
      transitionDuration: AppMotion.of(context, AppMotion.base),
      pageBuilder: (_, _, _) => Center(
        child: Material(type: MaterialType.transparency, child: content),
      ),
      transitionBuilder: (_, anim, _, child) {
        final a = routeCurve(anim);
        return FadeTransition(
          opacity: a,
          child: ScaleTransition(
              scale: Tween<double>(begin: 0.96, end: 1).animate(a),
              child: child),
        );
      },
    );
  }
  final motion = AppMotion.styleOf(context, AppTheme.sheetAnimation);
  final controller = BottomSheet.createAnimationController(
    const _NoSkipVsync(),
    sheetAnimationStyle: motion,
  );
  final sheet = _SheetMotion(controller: controller, child: content);
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppTheme.scrim,
    sheetAnimationStyle: motion,
    transitionAnimationController: controller,
    builder: (_) => sheet,
  );
}

Future<T?> showDfPopover<T>(
  BuildContext context, {
  required BuildContext anchor,
  required String label,
  required WidgetBuilder builder,
  WidgetBuilder? lit,
}) {
  final overlay = Navigator.of(context, rootNavigator: true)
      .overlay!
      .context
      .findRenderObject()! as RenderBox;
  final box = anchor.findRenderObject()! as RenderBox;
  final rect = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
  final page = overlay.size;
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: AppTheme.scrim,
    transitionDuration: AppMotion.of(context, AppMotion.base),
    pageBuilder: (ctx, _, _) => Stack(
      children: [
        if (lit != null && MediaQuery.sizeOf(ctx) == page)
          Positioned.fromRect(
            rect: rect,
            child: ExcludeFocus(
              child: ExcludeSemantics(
                child: IgnorePointer(
                  child: Material(
                    type: MaterialType.transparency,
                    child: lit(ctx),
                  ),
                ),
              ),
            ),
          ),
        Positioned.fill(
          child: CustomSingleChildLayout(
            delegate: _PopoverLayout(rect, MediaQuery.paddingOf(ctx)),
            child: Semantics(
              scopesRoute: true,
              namesRoute: true,
              explicitChildNodes: true,
              label: label,
              child: Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: AppTheme.elev,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: AppTheme.floatShadow,
                ),
                foregroundDecoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppTheme.lineStrong),
                ),
                child: Material(
                  type: MaterialType.transparency,
                  child: SingleChildScrollView(child: builder(ctx)),
                ),
              ),
            ),
          ),
        ),
      ],
    ),
    transitionBuilder: (_, anim, _, child) =>
        FadeTransition(opacity: routeCurve(anim), child: child),
  );
}

class _PopoverLayout extends SingleChildLayoutDelegate {
  final Rect anchor;
  final EdgeInsets safe;
  const _PopoverLayout(this.anchor, this.safe);

  static const double _gap = 8, _edge = 12, _width = 300;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints c) {
    final w = math.min(_width, math.max(0.0, c.maxWidth - _edge * 2));
    return BoxConstraints(
      minWidth: w,
      maxWidth: w,
      maxHeight: math.max(0.0, c.maxHeight - safe.vertical - _edge * 2),
    );
  }

  @override
  Offset getPositionForChild(Size page, Size child) {
    final top = safe.top + _edge;
    final bottom = page.height - safe.bottom - _edge - child.height;
    var y = anchor.bottom + _gap;
    if (y > bottom && anchor.top - _gap - child.height >= top) {
      y = anchor.top - _gap - child.height;
    }
    final right = math.max(_edge, page.width - _edge - child.width);
    return Offset(
      (anchor.right - child.width).clamp(_edge, right),
      y.clamp(top, math.max(top, bottom)),
    );
  }

  @override
  bool shouldRelayout(_PopoverLayout old) =>
      old.anchor != anchor || old.safe != safe;
}

class DfDialog extends StatelessWidget {
  final String title;
  final Widget? leading;
  final List<Widget> children;
  final List<Widget> actions;

  const DfDialog({
    super.key,
    required this.title,
    this.leading,
    this.children = const [],
    this.actions = const [],
  });

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(20),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 380),
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(
          color: AppTheme.elev,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppTheme.line),
          boxShadow: AppTheme.floatShadow,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  if (leading != null) ...[leading!, const SizedBox(width: 9)],
                  Expanded(
                    child: Text(
                      title,
                      style: TextStyle(
                        fontSize: 18,
                        height: 1.3,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.3,
                        color: AppTheme.text,
                      ),
                    ),
                  ),
                ],
              ),
              for (final c in children) ...[const SizedBox(height: 12), c],
              if (actions.isNotEmpty) ...[
                const SizedBox(height: 20),
                if (actions.length > 1 &&
                    actions.any((a) =>
                        a is DfButton &&
                        MediaQuery.textScalerOf(context)
                                .scale(a.label.length.toDouble()) >
                            13))
                  for (final (i, a) in actions.reversed.indexed) ...[
                    if (i > 0) const SizedBox(height: 8),
                    a,
                  ]
                else
                  Row(
                    children: [
                      for (final (i, a) in actions.indexed) ...[
                        if (i > 0) const SizedBox(width: 10),
                        Expanded(child: a),
                      ],
                    ],
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

Future<T?> showAppSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = false,
  Color? backgroundColor,
  ShapeBorder? shape,
  Color? barrierColor,
  AnimationStyle? sheetAnimationStyle,
  bool? showDragHandle,
}) {
  if (!dfIsDesktop(context)) {
    return showModalBottomSheet<T>(
      context: context,
      builder: builder,
      isScrollControlled: isScrollControlled,
      backgroundColor: backgroundColor,
      shape: shape,
      barrierColor: barrierColor ?? AppTheme.scrim,
      sheetAnimationStyle: sheetAnimationStyle ??
          AppMotion.styleOf(context, AppTheme.sheetAnimation),
      showDragHandle: showDragHandle,
    );
  }
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: barrierColor ?? AppTheme.scrim,
    transitionDuration: AppMotion.of(context, AppMotion.base),
    pageBuilder: (ctx, _, _) {
      final bg =
          backgroundColor == null || backgroundColor == Colors.transparent
              ? Colors.transparent
              : backgroundColor;
      return SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 480,
                maxHeight: MediaQuery.sizeOf(ctx).height * 0.86,
              ),
              child: Material(
                color: bg,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                  side: bg == Colors.transparent
                      ? BorderSide.none
                      : BorderSide(color: AppTheme.line),
                ),
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding:
                      EdgeInsets.only(top: bg == Colors.transparent ? 0 : 14),
                  child: Builder(builder: builder),
                ),
              ),
            ),
          ),
        ),
      );
    },
    transitionBuilder: (_, anim, _, child) {
      final a = routeCurve(anim);
      return FadeTransition(
        opacity: a,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.96, end: 1).animate(a),
          child: child,
        ),
      );
    },
  );
}

final Expando<CurvedAnimation> _routeCurves = Expando();

Animation<double> routeCurve(Animation<double> anim) =>
    _routeCurves[anim] ??= CurvedAnimation(
        parent: anim, curve: AppMotion.easeOut, reverseCurve: Curves.easeIn);

Future<T?> showAppDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  Color? barrierColor,
  AnimationStyle? animationStyle,
  bool useRootNavigator = true,
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: barrierColor ?? AppTheme.scrim,
    useRootNavigator: useRootNavigator,
    transitionDuration: AppMotion.of(context, AppMotion.base),
    pageBuilder: (ctx, _, _) => Builder(builder: builder),
    transitionBuilder: (_, anim, _, child) {
      final a = routeCurve(anim);
      return FadeTransition(
        opacity: a,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.96, end: 1).animate(a),
          child: child,
        ),
      );
    },
  );
}

class DfToast {
  static OverlayEntry? _entry;
  static GlobalKey<_DfToastViewState>? _key;

  static void show(BuildContext context, String message,
      {Duration duration = const Duration(milliseconds: 2400),
      String? svg,
      Color? iconColor}) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    // region like a SnackBar).
    SemanticsService.sendAnnouncement(
        View.of(context), message, Directionality.maybeOf(context) ?? TextDirection.ltr);
    _key?.currentState?.dismiss(immediate: true);
    if (_entry?.mounted ?? false) _entry!.remove();
    _entry = null;
    final key = GlobalKey<_DfToastViewState>();
    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (ctx) => _DfToastView(
        key: key,
        message: message,
        svg: svg,
        iconColor: iconColor,
        duration: duration,
        onGone: () {
          if (_entry == entry) {
            if (entry.mounted) entry.remove();
            _entry = null;
          }
        },
      ),
    );
    _entry = entry;
    _key = key;
    overlay.insert(entry);
  }
}

class _DfToastView extends StatefulWidget {
  final String message;
  final String? svg;
  final Color? iconColor;
  final Duration duration;
  final VoidCallback onGone;
  const _DfToastView({
    super.key,
    required this.message,
    required this.duration,
    required this.onGone,
    this.svg,
    this.iconColor,
  });

  @override
  State<_DfToastView> createState() => _DfToastViewState();
}

class _DfToastViewState extends State<_DfToastView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
    reverseDuration: const Duration(milliseconds: 200),
  );
  bool _gone = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(widget.duration, () => dismiss());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c.status != AnimationStatus.dismissed || _gone) return;
    AppMotion.reduced(context) ? _c.value = 1 : _c.forward();
  }

  void dismiss({bool immediate = false}) {
    if (_gone || !mounted) return;
    _gone = true;
    _timer?.cancel();
    if (immediate || AppMotion.reduced(context)) {
      widget.onGone();
      return;
    }
    _c.reverse().whenComplete(widget.onGone);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _a.dispose();
    _c.dispose();
    super.dispose();
  }

  late final CurvedAnimation _a =
      CurvedAnimation(parent: _c, curve: AppMotion.easeOut);

  @override
  Widget build(BuildContext context) {
    final desk = dfIsDesktop(context);
    final a = _a;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final bottom = keyboard > 0
        ? keyboard + 16
        : MediaQuery.paddingOf(context).bottom + (desk ? 28 : 104);
    return Positioned(
      left: 16,
      right: 16,
      bottom: bottom,
      child: IgnorePointer(
        child: Center(
          child: FadeTransition(
            opacity: a,
            child: AnimatedBuilder(
              animation: a,
              builder: (_, child) => Transform.translate(
                offset: Offset(0, 14 * (1 - a.value)),
                child: child,
              ),
              child: Material(
              type: MaterialType.transparency,
              child: Container(
                constraints: const BoxConstraints(maxWidth: 440),
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: BoxDecoration(
                  color: AppTheme.text,
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: AppTheme.fabShadow,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.svg != null) ...[
                      StudyOsSvgIcons.icon(widget.svg!,
                          color: widget.iconColor ?? AppTheme.bg, size: 16),
                      const SizedBox(width: 8),
                    ],
                    Flexible(
                      child: Text(
                        widget.message,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: AppTheme.bg,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          fontFamily: AppTheme.uiFontFamily,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
