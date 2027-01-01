import '../../../core/utils/error_log.dart';
import '../../../data/services/done_feedback.dart';
import 'dart:ui' as ui;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import '../../../core/theme/app_theme.dart';
import '../study_os_svg_icons.dart';
import 'df_layout.dart';

class DfAnimatedColumn<T> extends StatefulWidget {
  final List<T> items;
  final Object Function(T) idOf;
  final Widget Function(BuildContext, T) itemBuilder;
  final bool dividers;

  final bool separate;

  final bool wrapInCard;

  const DfAnimatedColumn({
    super.key,
    required this.items,
    required this.idOf,
    required this.itemBuilder,
    this.dividers = true,
    this.separate = false,
    this.wrapInCard = true,
  });

  @override
  State<DfAnimatedColumn<T>> createState() => _DfAnimatedColumnState<T>();
}

class _DfRowEntry<T> {
  final Object id;
  T item;
  bool leaving = false;
  _DfRowEntry(this.id, this.item);
}

class _DfAnimatedColumnState<T> extends State<DfAnimatedColumn<T>> {
  late List<_DfRowEntry<T>> _rows = [
    for (final it in widget.items) _DfRowEntry<T>(widget.idOf(it), it),
  ];
  final Set<Object> _initial = {};

  @override
  void initState() {
    super.initState();
    _initial.addAll(_rows.map((r) => r.id));
  }

  @override
  void didUpdateWidget(DfAnimatedColumn<T> old) {
    super.didUpdateWidget(old);
    final next = <_DfRowEntry<T>>[];
    final byId = {for (final r in _rows) r.id: r};
    final newIds = <Object>{};
    for (final it in widget.items) {
      final id = widget.idOf(it);
      newIds.add(id);
      final r = byId[id] ?? _DfRowEntry<T>(id, it);
      r.item = it;
      r.leaving = false;
      next.add(r);
    }
    for (var i = 0; i < _rows.length; i++) {
      final r = _rows[i];
      if (newIds.contains(r.id)) continue;
      r.leaving = true;
      next.insert(i.clamp(0, next.length), r);
    }
    _rows = next;
  }

  void _remove(Object id) {
    if (!mounted) return;
    setState(() => _rows.removeWhere((r) => r.id == id && r.leaving));
  }

  @override
  Widget build(BuildContext context) {
    var visibleIndex = 0;
    final column = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final r in _rows)
          _DfAppear(
            key: ValueKey(r.id),
            leaving: r.leaving,
            animateIn: !_initial.contains(r.id),
            onGone: () => _remove(r.id),
            child: widget.separate
                ? Padding(
                    padding: EdgeInsets.only(top: visibleIndex++ > 0 ? 8 : 0),
                    child: Visibility(
                      visible: !r.leaving,
                      maintainSize: true,
                      maintainAnimation: true,
                      maintainState: true,
                      child: widget.wrapInCard
                          ? DfCard(child: widget.itemBuilder(context, r.item))
                          : widget.itemBuilder(context, r.item),
                    ),
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.dividers && visibleIndex++ > 0)
                        Padding(
                          padding: EdgeInsets.zero,
                          child: Container(height: 1, color: AppTheme.line),
                        ),
                      widget.itemBuilder(context, r.item),
                    ],
                  ),
          ),
      ],
    );
    return column;
  }
}

class _DfAppear extends StatefulWidget {
  final Widget child;
  final bool leaving;
  final bool animateIn;
  final VoidCallback onGone;
  const _DfAppear({
    super.key,
    required this.child,
    required this.leaving,
    required this.animateIn,
    required this.onGone,
  });

  @override
  State<_DfAppear> createState() => _DfAppearState();
}

class _DfAppearState extends State<_DfAppear>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: AppMotion.slow,
    reverseDuration: AppMotion.slow,
    value: widget.animateIn ? 0 : 1,
  );
  late final CurvedAnimation _a = CurvedAnimation(
    parent: _c,
    curve: AppMotion.easeOut,
  );

  @override
  void initState() {
    super.initState();
    if (widget.animateIn) _c.forward();
    if (widget.leaving) _leave();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final d = AppMotion.of(context, AppMotion.slow);
    _c.duration = d;
    _c.reverseDuration = d;
  }

  @override
  void didUpdateWidget(_DfAppear old) {
    super.didUpdateWidget(old);
    if (widget.leaving && !old.leaving) _leave();
    if (!widget.leaving && old.leaving) _c.forward();
  }

  void _leave() {
    _c.reverse().whenComplete(() {
      if (mounted && widget.leaving) widget.onGone();
    });
  }

  @override
  void dispose() {
    _a.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: widget.leaving,
      child: SizeTransition(
        sizeFactor: _a,
        alignment: Alignment.topCenter,
        child: FadeTransition(opacity: _a, child: widget.child),
      ),
    );
  }
}

class DfReplayRebuild extends StatelessWidget {
  final Widget child;
  const DfReplayRebuild({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final r = DfReplayScope.of(context);
    if (r == null) return child;
    return KeyedSubtree(key: ValueKey('replay_${r.value}'), child: child);
  }
}

class DfReplayScope extends InheritedNotifier<ValueNotifier<int>> {
  const DfReplayScope({
    super.key,
    required ValueNotifier<int> notifier,
    required super.child,
  }) : super(notifier: notifier);

  static ValueNotifier<int>? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DfReplayScope>()?.notifier;
}

class DfSwipeDone extends StatefulWidget {
  final Key itemKey;
  final bool enabled;
  final Color? color;
  final VoidCallback onDone;
  final Widget child;

  final double radius;
  final int resetToken;
  const DfSwipeDone({
    super.key,
    required this.itemKey,
    required this.enabled,
    required this.onDone,
    required this.child,
    this.color,
    this.radius = AppTheme.rCard,
    this.resetToken = 0,
  });

  @override
  State<DfSwipeDone> createState() => _DfSwipeDoneState();
}

class _DfSwipeDoneState extends State<DfSwipeDone> {
  bool _dismissed = false;
  final _moved = ValueNotifier(false);

  @override
  void dispose() {
    _moved.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    if (_dismissed) {
      return Visibility(
        visible: false,
        maintainSize: true,
        maintainAnimation: true,
        maintainState: true,
        child: w.child,
      );
    }
    if (!w.enabled) return w.child;
    final c = w.color ?? AppTheme.success;
    return ValueListenableBuilder<bool>(
      valueListenable: _moved,
      builder: (_, moved, row) => ClipRRect(
        clipBehavior: moved ? Clip.antiAlias : Clip.none,
        borderRadius: BorderRadius.circular(w.radius),
        child: row,
      ),
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          Positioned.fill(
            child: ValueListenableBuilder<bool>(
              valueListenable: _moved,
              builder: (_, moved, _) => moved
                  ? Container(
                      alignment: Alignment.centerLeft,
                      padding: const EdgeInsets.only(left: 20),
                      color: c.withValues(alpha: 0.22),
                      child: StudyOsSvgIcons.icon(
                        StudyOsSvgIcons.checkSvg,
                        size: 20,
                        color: c,
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ),
          Dismissible(
            key: w.itemKey,
            direction: DismissDirection.startToEnd,
            dismissThresholds: const {DismissDirection.startToEnd: 0.35},
            movementDuration: AppMotion.of(context, AppMotion.base),
            resizeDuration: null,
            onUpdate: (d) => _moved.value = d.progress > 0,
            onDismissed: (_) {
              DoneFeedback.swipe();
              DoneFeedback.done();
              setState(() => _dismissed = true);
              w.onDone();
            },
            child: w.child,
          ),
        ],
      ),
    );
  }

  @override
  void didUpdateWidget(DfSwipeDone old) {
    super.didUpdateWidget(old);
    if (_dismissed &&
        ((!old.enabled && widget.enabled) ||
            widget.resetToken != old.resetToken)) {
      _dismissed = false;
      _moved.value = false;
    }
  }
}

mixin DfReplayListener<T extends StatefulWidget> on State<T> {
  ValueNotifier<int>? _dfReplay;

  void onReplay();

  void _handleDfReplay() {
    if (mounted) onReplay();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final r = DfReplayScope.of(context);
    if (r != _dfReplay) {
      _dfReplay?.removeListener(_handleDfReplay);
      _dfReplay = r;
      _dfReplay?.addListener(_handleDfReplay);
    }
  }

  @override
  void dispose() {
    _dfReplay?.removeListener(_handleDfReplay);
    super.dispose();
  }
}

mixin DfShownOnly<T extends StatefulWidget> on State<T> {
  bool _dfShown = true;
  final Map<Object, VoidCallback> _dfPending = {};

  bool get isShown => _dfShown;

  void trackShown() {
    _dfShown = TickerMode.valuesOf(context).enabled;
    if (!_dfShown || _dfPending.isEmpty) return;
    final jobs = _dfPending.values.toList();
    _dfPending.clear();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      for (final job in jobs) {
        job();
      }
    });
  }

  void whenShown(VoidCallback job) {
    if (!mounted) return;
    if (_dfShown) {
      job();
    } else {
      _dfPending[job] = job;
    }
  }
}

class DfThemeFade extends StatefulWidget {
  final Widget child;
  const DfThemeFade({super.key, required this.child});

  static DfThemeFadeState? of(BuildContext context) =>
      context.findAncestorStateOfType<DfThemeFadeState>();

  @override
  State<DfThemeFade> createState() => DfThemeFadeState();
}

class DfThemeFadeState extends State<DfThemeFade>
    with SingleTickerProviderStateMixin {
  final GlobalKey _boundary = GlobalKey();
  ui.Image? _snapshot;
  late final AnimationController _c =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 260),
      )..addStatusListener((s) {
        if (s == AnimationStatus.completed && mounted) {
          setState(() {
            _snapshot?.dispose();
            _snapshot = null;
          });
        }
      });
  late final Animation<double> _fadeOut = Tween<double>(
    begin: 1,
    end: 0,
  ).animate(_c);

  void capture() {
    if (AppMotion.reduced(context)) return;
    try {
      final ro = _boundary.currentContext?.findRenderObject();
      if (ro is! RenderRepaintBoundary || ro.debugNeedsPaint) return;
      final img = ro.toImageSync(
        pixelRatio: MediaQuery.devicePixelRatioOf(context),
      );
      setState(() {
        _snapshot?.dispose();
        _snapshot = img;
      });
      _c.forward(from: 0);
    } catch (e, st) {
      ErrorLog.note('THEME SNAPSHOT', e, st);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    _snapshot?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      textDirection: TextDirection.ltr,
      fit: StackFit.expand,
      children: [
        RepaintBoundary(key: _boundary, child: widget.child),
        if (_snapshot != null)
          IgnorePointer(
            child: FadeTransition(
              opacity: _fadeOut,
              child: RawImage(image: _snapshot, fit: BoxFit.fill),
            ),
          ),
      ],
    );
  }
}
