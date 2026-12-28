// DayForge UI kit, part: Base of the UI kit: desktop check, number style, the pressable wrapper, entry and swap motion, scrolling.
// Shared by every screen through df_ui.dart.
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:material_ui/material_ui.dart';
import '../../../core/theme/app_theme.dart';
import 'df_motion.dart';

/// True when the layout must use the desktop shell (side navigation, columns).
/// A tab that the shell "+" button can ask to open its create form.
abstract interface class DfCreatesItems {
  void openCreate();
}

/// A tab that can jump to its main view (home-screen widget tap).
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
  final scaled = MediaQuery.textScalerOf(context).scale(size);
  return scaled < size ? size : scaled;
}

/// Text style for numbers and times: UI font with tabular figures.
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

/// Scales its child down while pressed. Use it for every tappable control.
class DfPressable extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double scale;
  final BorderRadius? borderRadius;
  final bool hover;
  final String? tooltip;

  /// On a touch screen the tap area is at least this big (48 dp: Material
  /// and Android rules) around the same look; 0 = the child's own size.
  /// With a mouse the area stays the child's size.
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
    this.minTouch = 0,
  });

  static bool get _touch =>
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

  // Made at the first press or hover, not for every row of a long list: a
  // row nobody touched has no ticker (implicit animations made two each).
  AnimationController? _pressC, _hoverC;

  bool get _enabled => widget.onTap != null || widget.onLongPress != null;

  void _drive(AnimationController? c, bool on, Duration d,
      AnimationController Function() make) {
    if (!on && c == null) return; // never on: nothing to undo
    final ctl = c ?? make();
    ctl.animateTo(on ? 1 : 0, duration: d, curve: AppMotion.easeOut);
  }

  void _sync() {
    if (!mounted) return;
    final hadPress = _pressC != null, hadHover = _hoverC != null;
    _drive(_pressC, _down && _enabled, AppMotion.press,
        () => _pressC = AnimationController(vsync: this));
    _drive(_hoverC, (widget.hover && _hover || _focused) && _enabled,
        AppMotion.fast, () => _hoverC = AnimationController(vsync: this));
    // A new controller: the transitions below must listen to it.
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
    // The box is always there (no tree change when [hover] flips) and the
    // pointer is always tracked, so a stale hover never stays painted.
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
    // Keyboard focus: a 2 px accent ring (the 6 % hover tint alone was
    // almost invisible, 1.1:1). The box is always there, so the child keeps
    // its state when the focus comes and goes.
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
    if (widget.minTouch > 0 && DfPressable._touch) {
      // The look stays centred; the empty edge around it takes taps too
      // (the GestureDetector below is opaque).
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
    // Keyboard (Windows, web): Tab reaches it, Enter or Space activates it.
    // The focus is shown only in keyboard mode (no ring after a tap).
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
    return Semantics(button: true, enabled: enabled, child: child);
  }
}

/// Plays a short rise + fade once, when the widget is first built.
/// [index] delays the start so that blocks of a new screen appear in order.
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
  // A Timer, not Future.delayed: it is cancelled on dispose and replay.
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
  void onReplay() {
    _c.value = 0;
    _startAfter(Duration(milliseconds: 32 * math.min(widget.index, 6)));
  }

  @override
  void dispose() {
    _delayTimer?.cancel();
    _a.dispose(); // listens to _c: before it
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = AppMotion.reduced(context);
    // FadeTransition changes only the layer alpha (no rebuild per frame);
    // the slide is a cheap transform of the same child.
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

/// Cross-fades to a new child (fade + small rise). Give each state a ValueKey.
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

/// Swaps an icon with a short fade and blur: the old icon blurs out while
/// the new one comes in sharp (DESIGN.md, UI rules). With reduced motion
/// the icon changes at once.
class DfIconSwap extends StatelessWidget {
  /// A new value starts the swap (usually the icon itself).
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
            // Always in the tree (enabled, not added): adding the filter
            // mid-swap would rebuild the icon.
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

/// Paragraph of secondary text.
class DfText extends StatelessWidget {
  final String text;
  const DfText(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Text(text,
      style: TextStyle(fontSize: 13.5, height: 1.45, color: AppTheme.text2));
}

/// Shakes its child when [shake] is called through the key. Used for invalid input.
/// Shakes [child] on [shake] and shows a grey [hint] under it: a gentle
/// "fill this in" for an empty required field. The hint goes when
/// [controller] gets text.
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

  /// True while the hint shows.
  bool get hintShown => _hint;

  void shake() {
    _c.forward(from: 0);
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

/// An e-mail address (guests of a calendar event). Compiled once.
final RegExp emailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

/// Scrolling for every input: mouse and trackpad can drag lists too (on
/// Windows and in the browser Flutter allows only touch by default).
class DfScrollBehavior extends MaterialScrollBehavior {
  const DfScrollBehavior();

  // One set for every scrollable (the getter is read often).
  static final Set<ui.PointerDeviceKind> _devices =
      ui.PointerDeviceKind.values.toSet();

  @override
  Set<ui.PointerDeviceKind> get dragDevices => _devices;
}

/// A horizontal list that also scrolls with a plain mouse wheel (the wheel
/// gives only vertical steps). [builder] gets the controller for the list.
/// An edge fades out when more items are past it (DESIGN.md, UI rules).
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

  /// More content past the left / right edge (on screen, not in scroll
  /// order: a reversed list starts at the right).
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

  /// Keeps the list (and its scroll position) when the mask comes and goes.
  final GlobalKey _listKey = GlobalKey();

  // The mask is an offscreen layer drawn again on every frame (also while
  // the page scrolls): it is there only while an edge fades. The list
  // keeps its state through the GlobalKey when the mask is added.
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
      // Read when the event is resolved: the list may be gone by then.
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
    // A size change (first layout, window resize, new items) moves the
    // edges without a scroll.
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (_) {
        _updateEdges();
        return false;
      },
      child: _faded(list),
    );
  }
}
