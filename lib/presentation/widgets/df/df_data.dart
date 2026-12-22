// DayForge UI kit, part: Data views: ring, bar, count-up number, voice wave.
// Shared by every screen through df_ui.dart.
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import '../../../core/theme/app_theme.dart';
import 'df_core.dart';
import 'df_motion.dart';

/// Ring progress with a label in the middle.
class DfRing extends StatelessWidget {
  final double value;
  final String label;
  final double size;
  final double stroke;
  final Color? color;
  final Widget? center;

  /// How a change of [value] animates (a live timer uses 1 s, linear).
  final Duration duration;
  final Curve curve;

  const DfRing({
    super.key,
    required this.value,
    this.label = '',
    this.size = 40,
    this.stroke = 3,
    this.color,
    this.center,
    this.duration = const Duration(milliseconds: 500),
    this.curve = AppMotion.easeOut,
  });

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: SizedBox(
        width: size,
        height: size,
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: value.clamp(0.0, 1.0)),
          duration: AppMotion.of(context, duration),
          curve: curve,
          builder: (_, v, child) => CustomPaint(
            painter: _RingPainter(
                v, stroke, AppTheme.surface3, color ?? AppTheme.primaryAccent),
            child: child,
          ),
          child: Center(
            child: center ??
                Text(label, style: dfNum(size: size >= 42 ? 12 : 10.5, color: AppTheme.text)),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double v;
  final double stroke;
  final Color track;
  final Color color;
  _RingPainter(this.v, this.stroke, this.track, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final r = (size.shortestSide - stroke) / 2;
    final c = size.center(Offset.zero);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(c, r, p..color = track);
    if (v > 0) {
      canvas.drawArc(Rect.fromCircle(center: c, radius: r), -math.pi / 2,
          2 * math.pi * v, false, p..color = color);
    }
  }

  @override
  bool shouldRepaint(_RingPainter o) =>
      o.v != v || o.color != color || o.track != track || o.stroke != stroke;
}

/// Horizontal progress bar. The fill animates to [value].
class DfBar extends StatelessWidget {
  final double value;
  final Color? color;
  final double height;

  /// Fills from empty when it is first shown.
  final bool fromZero;
  const DfBar({
    super.key,
    required this.value,
    this.color,
    this.height = 6,
    this.fromZero = false,
  });

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(height / 2),
        child: Container(
          height: height,
          color: AppTheme.surface3,
          child: TweenAnimationBuilder<double>(
            tween: Tween(
                begin: fromZero ? 0.0 : null, end: value.clamp(0.0, 1.0)),
            duration: AppMotion.of(
                context, Duration(milliseconds: fromZero ? 900 : 600)),
            curve: AppMotion.easeOut,
            builder: (_, v, _) => FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: v,
              child: Container(
                decoration: BoxDecoration(
                  color: color ?? AppTheme.primaryAccent,
                  borderRadius: BorderRadius.circular(height / 2),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Integer that counts up from 0 on first build, on change, and each time
/// its tab is opened again.
class DfCountUp extends StatefulWidget {
  final int value;
  final TextStyle style;
  final String suffix;
  const DfCountUp(
      {super.key, required this.value, required this.style, this.suffix = ''});

  @override
  State<DfCountUp> createState() => _DfCountUpState();
}

class _DfCountUpState extends State<DfCountUp> with DfReplayListener {
  int _run = 0;

  @override
  void onReplay() => setState(() => _run++);

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      key: ValueKey(_run),
      tween: Tween(begin: 0, end: widget.value.toDouble()),
      duration: AppMotion.of(context, const Duration(milliseconds: 900)),
      curve: AppMotion.easeOut,
      builder: (_, v, _) =>
          Text('${v.round()}${widget.suffix}', style: widget.style),
    );
  }
}

/// Voice waveform. With [level] (0..1, from the microphone) the bars scroll
/// from right to left: silence draws dots, a louder voice draws taller bars.
/// Without [level] the bars pulse on their own.
class DfWave extends StatefulWidget {
  final Color? color;
  final int bars;
  final double height;
  final ValueListenable<double>? level;
  const DfWave(
      {super.key, this.color, this.bars = 14, this.height = 36, this.level});

  @override
  State<DfWave> createState() => _DfWaveState();
}

class _DfWaveState extends State<DfWave> with SingleTickerProviderStateMixin {
  AnimationController? _c;
  late List<double> _history = List<double>.filled(widget.bars, 0);
  int _head = 0;
  Timer? _tick;
  final ValueNotifier<int> _paintTick = ValueNotifier(0);

  bool _reduced = false;

  @override
  void initState() {
    super.initState();
    _syncMode();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final r = AppMotion.reduced(context);
    if (r != _reduced) {
      _reduced = r;
      if (widget.level == null && _c != null) {
        if (_reduced) {
          _c!.stop();
        } else if (!_c!.isAnimating) {
          _c!.repeat();
        }
      }
    }
  }

  void _syncMode() {
    if (widget.level == null) {
      _tick?.cancel();
      _tick = null;
      _c ??= AnimationController(
          vsync: this, duration: const Duration(milliseconds: 900));
      if (!_reduced && !_c!.isAnimating) _c!.repeat();
    } else {
      _c?.stop();
      _c?.dispose();
      _c = null;
      // The line moves all the time, also in silence (then it shows dots).
      _tick ??= Timer.periodic(const Duration(milliseconds: 90), (_) => _step());
    }
  }

  @override
  void didUpdateWidget(DfWave old) {
    super.didUpdateWidget(old);
    if (old.bars != widget.bars) {
      _history = List<double>.filled(widget.bars, 0);
      _head = 0;
    }
    if ((old.level == null) != (widget.level == null)) {
      _syncMode();
    }
  }

  void _step() {
    if (!mounted || widget.level == null) return;
    _history[_head] = widget.level!.value.clamp(0.0, 1.0);
    _head = (_head + 1) % _history.length;
    _paintTick.value++;
  }

  @override
  void dispose() {
    _tick?.cancel();
    _c?.dispose();
    _paintTick.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? AppTheme.primaryAccent;
    final reduced = AppMotion.reduced(context);
    return SizedBox(
      height: widget.height,
      width: double.infinity,
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _WavePainter(
            repaint: widget.level != null ? _paintTick : _c!,
            color: color,
            bars: widget.bars,
            reduced: reduced,
            history: widget.level != null ? _history : null,
            head: () => _head,
            phase: _c,
          ),
        ),
      ),
    );
  }
}

class _WavePainter extends CustomPainter {
  final Color color;
  final int bars;
  final bool reduced;
  final List<double>? history;
  final int Function() head;
  final Animation<double>? phase;

  _WavePainter({
    required Listenable repaint,
    required this.color,
    required this.bars,
    required this.reduced,
    required this.history,
    required this.head,
    required this.phase,
  }) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    if (bars <= 0) return;
    const barW = 4.0;
    const pitch = 8.0; // 4px bar + 2px margin on each side
    final totalW = bars * pitch;
    final startX = (size.width - totalW) / 2 + 2.0;
    final cy = size.height / 2;
    final paint = Paint()..style = PaintingStyle.fill;

    if (history != null) {
      final hLen = history!.length;
      final hHead = head();
      final dimColor = color.withValues(alpha: 0.5);
      for (var i = 0; i < bars; i++) {
        final v = history![(hHead + i) % hLen];
        final isDot = v < 0.08;
        final barH = isDot ? 4.0 : math.max(6.0, size.height * v);
        paint.color = isDot ? dimColor : color;
        final x = startX + i * pitch;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, cy - barH / 2, barW, barH),
            const Radius.circular(2),
          ),
          paint,
        );
      }
      return;
    }

    paint.color = color;
    final p = phase?.value ?? 0.0;
    for (var i = 0; i < bars; i++) {
      final factor = reduced
          ? 0.5
          : 0.25 +
              0.75 * (0.5 + 0.5 * math.sin(2 * math.pi * (p + (i * 5 % 9) / 9)));
      final barH = size.height * factor;
      final x = startX + i * pitch;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, cy - barH / 2, barW, barH),
          const Radius.circular(2),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_WavePainter o) =>
      o.color != color ||
      o.bars != bars ||
      o.reduced != reduced ||
      o.history != history ||
      o.phase != phase;
}
