import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:material_ui/material_ui.dart';
import '../../../core/theme/app_theme.dart';
import 'df_motion.dart';

abstract interface class DfCreatesItems {
  void openCreate();
}

abstract interface class DfShowsMainView {
  void showMainView();
}

bool dfIsDesktop(BuildContext context) {
  final width = MediaQuery.sizeOf(context).width;
  return width >= 900 && width >= dfScaled(context, 640);
}

bool dfLargeText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(10) > 14;

double dfScaled(BuildContext context, double size) {
  final factor = MediaQuery.textScalerOf(context).scale(14) / 14;
  return factor < 1 ? size : size * factor;
}

TextStyle dfNum({
  double size = 14,
  FontWeight weight = FontWeight.w600,
  Color? color,
  double? height,
  double letterSpacing = -0.2,
}) =>
    TextStyle(
      fontSize: size,
      fontWeight: weight,
      color: color ?? AppTheme.text,
      height: height,
      letterSpacing: letterSpacing,
      fontFeatures: AppTheme.tabular,
    );

class DfPressable extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double scale;
  final BorderRadius? borderRadius;
  final bool hover;
  final String? tooltip;
  final bool? selected;

  final double minTouch;

  const DfPressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.scale = 0.97,
    this.borderRadius,
    this.hover = false,
    this.tooltip,
    this.selected,
    this.minTouch = 0,
  });

  static bool get touch =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  @override
  State<DfPressable> createState() => _DfPressableState();
}

class _DfPressableState extends State<DfPressable>
    with TickerProviderStateMixin {
  bool _down = false;
  bool _hover = false;
  bool _focused = false;

  AnimationController? _pressC, _hoverC;

  bool get _enabled => widget.onTap != null || widget.onLongPress != null;

  void _drive(AnimationController? c, bool on, Duration d,
      AnimationController Function() make) {
    if (!on && c == null) return;
    final ctl = c ?? make();
    ctl.animateTo(on ? 1 : 0,
        duration: AppMotion.of(context, d), curve: AppMotion.easeOut);
  }

  void _sync() {
    if (!mounted) return;
    final hadPress = _pressC != null, hadHover = _hoverC != null;
    _drive(_pressC, _down && _enabled, AppMotion.press,
        () => _pressC = AnimationController(vsync: this));
    _drive(_hoverC, (widget.hover && _hover || _focused) && _enabled,
        Duration.zero, () => _hoverC = AnimationController(vsync: this));
    if (hadPress != (_pressC != null) || hadHover != (_hoverC != null)) {
      setState(() {});
    }
  }

  void _set(bool v) {
    if (_down == v) return;
    _down = v;
    _sync();
  }

  @override
  void didUpdateWidget(DfPressable old) {
    super.didUpdateWidget(old);
    if (old.hover != widget.hover ||
        (old.onTap != null || old.onLongPress != null) != _enabled) {
      _sync();
    }
  }

  @override
  void dispose() {
    _pressC?.dispose();
    _hoverC?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = _enabled;
    final hoverA = _hoverC ?? kAlwaysDismissedAnimation;
    Widget child = AnimatedBuilder(
      animation: hoverA,
      builder: (_, c) => DecoratedBox(
        decoration: BoxDecoration(
          color: Color.lerp(
              AppTheme.hover.withValues(alpha: 0), AppTheme.hover, hoverA.value),
          borderRadius: widget.borderRadius,
        ),
        child: c,
      ),
      child: widget.child,
    );
    child = DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: _focused && enabled
          ? BoxDecoration(
              border: Border.all(color: AppTheme.primaryAccent, width: 2),
              borderRadius: widget.borderRadius,
            )
          : const BoxDecoration(),
      child: child,
    );
    child = ScaleTransition(
      scale: (_pressC ?? kAlwaysDismissedAnimation)
          .drive(Tween<double>(begin: 1, end: widget.scale)),
      child: child,
    );
    if (!DfPressable.touch) child = RepaintBoundary(child: child);
    if (widget.minTouch > 0 && DfPressable.touch) {
      child = ConstrainedBox(
        constraints: BoxConstraints(
            minWidth: widget.minTouch, minHeight: widget.minTouch),
        child: Center(widthFactor: 1, heightFactor: 1, child: child),
      );
    }
    child = MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) {
        if (_hover) return;
        _hover = true;
        _sync();
      },
      onExit: (_) {
        if (!_hover) return;
        _hover = false;
        _sync();
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: enabled ? (_) => _set(true) : null,
        onTapUp: enabled ? (_) => _set(false) : null,
        onTapCancel: enabled ? () => _set(false) : null,
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: child,
      ),
    );
    if (widget.tooltip != null) {
      child = Tooltip(message: widget.tooltip!, child: child);
    }
    child = FocusableActionDetector(
      enabled: enabled && widget.onTap != null,
      mouseCursor: MouseCursor.defer,
      onShowFocusHighlight: (v) {
        if (_focused == v) return;
        setState(() => _focused = v);
        _sync();
      },
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) => widget.onTap?.call()),
      },
      child: child,
    );
    return Semantics(
        button: true,
        enabled: enabled,
        selected: widget.selected,
        child: child);
  }
}

class DfEnter extends StatefulWidget {
  final Widget child;
  final int index;
  final Offset offset;
  final Duration duration;

  const DfEnter({
    super.key,
    required this.child,
    this.index = 0,
    this.offset = const Offset(0, 8),
    this.duration = AppMotion.slow,
  });

  @override
  State<DfEnter> createState() => _DfEnterState();
}

class _DfEnterState extends State<DfEnter>
    with SingleTickerProviderStateMixin, DfReplayListener {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: widget.duration);
  late final CurvedAnimation _a =
      CurvedAnimation(parent: _c, curve: AppMotion.easeOut);
  Timer? _delayTimer;

  void _startAfter(Duration delay) {
    _delayTimer?.cancel();
    if (delay == Duration.zero) {
      _c.forward();
      return;
    }
    _delayTimer = Timer(delay, () {
      if (mounted) _c.forward();
    });
  }

  @override
  void initState() {
    super.initState();
    _startAfter(Duration(milliseconds: 32 * math.min(widget.index, 6)));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppMotion.reduced(context)) _showAtOnce();
  }

  void _showAtOnce() {
    _delayTimer?.cancel();
    _c.value = 1;
  }

  @override
  void onReplay() {
    if (AppMotion.reduced(context)) return _showAtOnce();
    _c.value = 0;
    _startAfter(Duration(milliseconds: 32 * math.min(widget.index, 6)));
  }

  @override
  void dispose() {
    _delayTimer?.cancel();
    _a.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = AppMotion.reduced(context);
    return FadeTransition(
      opacity: _a,
      child: reduced
          ? widget.child
          : AnimatedBuilder(
              animation: _a,
              child: widget.child,
              builder: (_, child) => Transform.translate(
                offset: widget.offset * (1 - _a.value),
                child: child,
              ),
            ),
    );
  }
}

class DfSwitcher extends StatelessWidget {
  final Widget child;
  final Duration duration;
  final Offset offset;

  const DfSwitcher({
    super.key,
    required this.child,
    this.duration = AppMotion.slide,
    this.offset = const Offset(0, 8),
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: AppMotion.of(context, duration),
      reverseDuration:
          AppMotion.of(context, const Duration(milliseconds: 90)),
      switchInCurve: AppMotion.easeOut,
      switchOutCurve: Curves.easeIn,
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.topCenter,
        children: [
          ...previous
              .map((w) => Positioned(left: 0, right: 0, top: 0, child: w)),
          ?current,
        ],
      ),
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: AnimatedBuilder(
          animation: anim,
          child: child,
          builder: (_, c) => Transform.translate(
            offset: offset * (1 - anim.value),
            child: c,
          ),
        ),
      ),
      child: child,
    );
  }
}

class DfIconSwap extends StatelessWidget {
  final Object swapKey;
  final Widget child;
  const DfIconSwap({super.key, required this.swapKey, required this.child});

  @override
  Widget build(BuildContext context) {
    if (AppMotion.reduced(context)) return child;
    return AnimatedSwitcher(
      duration: AppMotion.of(context, AppMotion.fast),
      switchInCurve: AppMotion.easeOut,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: AnimatedBuilder(
          animation: anim,
          child: child,
          builder: (_, c) {
            final sigma = (1 - anim.value) * AppMotion.swapBlur;
            return ImageFiltered(
              enabled: sigma > 0.05,
              imageFilter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
              child: c,
            );
          },
        ),
      ),
      child: KeyedSubtree(key: ValueKey(swapKey), child: child),
    );
  }
}

class DfText extends StatelessWidget {
  final String text;
  const DfText(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Text(text,
      style: TextStyle(fontSize: 13.5, height: 1.45, color: AppTheme.text2));
}

class DfShake extends StatefulWidget {
  final Widget child;
  final String? hint;
  final TextEditingController? controller;
  const DfShake({super.key, required this.child, this.hint, this.controller});

  @override
  State<DfShake> createState() => DfShakeState();
}

class DfShakeState extends State<DfShake> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 300));
  bool _hint = false;

  bool get hintShown => _hint;

  void shake() {
    if (!AppMotion.reduced(context)) _c.forward(from: 0);
    if (!_hint && mounted) setState(() => _hint = true);
  }

  void _onText() {
    if (_hint && widget.controller!.text.trim().isNotEmpty) {
      setState(() => _hint = false);
    }
  }

  @override
  void initState() {
    super.initState();
    widget.controller?.addListener(_onText);
  }

  @override
  void didUpdateWidget(DfShake oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.removeListener(_onText);
      widget.controller?.addListener(_onText);
    }
  }

  @override
  void dispose() {
    widget.controller?.removeListener(_onText);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final moving = AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (_, child) {
        final t = _c.value;
        final dx = math.sin(t * math.pi * 3) * 7 * (1 - t);
        return Transform.translate(offset: Offset(dx, 0), child: child);
      },
    );
    final hint = widget.hint;
    if (hint == null) return moving;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        moving,
        AnimatedSize(
          duration: AppMotion.of(context, AppMotion.fast),
          curve: AppMotion.easeOut,
          alignment: Alignment.topLeft,
          child: _hint
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
                  child: Text(
                    hint,
                    style: TextStyle(fontSize: 12.5, color: AppTheme.text3),
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}

final RegExp emailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

class DfScrollBehavior extends MaterialScrollBehavior {
  const DfScrollBehavior();

  static final Set<ui.PointerDeviceKind> _devices =
      ui.PointerDeviceKind.values.toSet();

  @override
  Set<ui.PointerDeviceKind> get dragDevices => _devices;
}

class DfWheelScroll extends StatefulWidget {
  final Widget Function(BuildContext context, ScrollController controller)
      builder;
  final bool fadeEdges;
  const DfWheelScroll(
      {super.key, required this.builder, this.fadeEdges = true});

  @override
  State<DfWheelScroll> createState() => _DfWheelScrollState();
}

class _DfWheelScrollState extends State<DfWheelScroll> {
  final ScrollController _c = ScrollController();

  bool _moreLeft = false, _moreRight = false;

  @override
  void initState() {
    super.initState();
    _c.addListener(_updateEdges);
  }

  @override
  void dispose() {
    _c.removeListener(_updateEdges);
    _c.dispose();
    super.dispose();
  }

  void _updateEdges() {
    if (!mounted || !_c.hasClients || !_c.position.hasContentDimensions) {
      return;
    }
    final p = _c.position;
    final before = p.extentBefore > 0.5, after = p.extentAfter > 0.5;
    final reversed = p.axisDirection == AxisDirection.left;
    final left = reversed ? after : before;
    final right = reversed ? before : after;
    if (left != _moreLeft || right != _moreRight) {
      setState(() {
        _moreLeft = left;
        _moreRight = right;
      });
    }
  }

  final GlobalKey _listKey = GlobalKey();

  Widget _faded(Widget list) {
    final child = KeyedSubtree(key: _listKey, child: list);
    if (!_moreLeft && !_moreRight) return child;
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (rect) {
        final f = rect.width <= 0
            ? 0.0
            : (AppTheme.fadeEdge / rect.width).clamp(0.0, 0.5);
        return LinearGradient(
          colors: [
            _moreLeft ? Colors.transparent : Colors.black,
            Colors.black,
            Colors.black,
            _moreRight ? Colors.transparent : Colors.black,
          ],
          stops: [0, f, 1 - f, 1],
        ).createShader(rect);
      },
      child: child,
    );
  }

  void _onSignal(PointerSignalEvent e) {
    if (e is! PointerScrollEvent || !_c.hasClients) return;
    final d = e.scrollDelta.dx != 0 ? e.scrollDelta.dx : e.scrollDelta.dy;
    if (d == 0) return;
    GestureBinding.instance.pointerSignalResolver.register(e, (_) {
      if (!mounted || !_c.hasClients) return;
      final p = _c.position;
      _c.jumpTo((p.pixels + d).clamp(p.minScrollExtent, p.maxScrollExtent));
    });
  }

  @override
  Widget build(BuildContext context) {
    final list = Listener(
      onPointerSignal: _onSignal,
      child: widget.builder(context, _c),
    );
    if (!widget.fadeEdges) return list;
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (_) {
        _updateEdges();
        return false;
      },
      child: _faded(list),
    );
  }
}
