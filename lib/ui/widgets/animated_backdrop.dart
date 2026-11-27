import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// App-wide animated vector background, drawn behind every page.
///
/// Soft colour glows drift slowly while a faint "neural network" of nodes
/// and links moves across the screen — a nod to the on-device AI. Kept
/// low-contrast so text on top stays readable; frozen when the system's
/// reduce-animations setting is on.
class AnimatedBackdrop extends StatefulWidget {
  final Widget child;
  const AnimatedBackdrop({super.key, required this.child});

  @override
  State<AnimatedBackdrop> createState() => _AnimatedBackdropState();
}

class _AnimatedBackdropState extends State<AnimatedBackdrop>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _time = ValueNotifier<double>(0);
  late final List<_Node> _nodes;

  @override
  void initState() {
    super.initState();
    final rng = Random(7);
    _nodes = List.generate(
      22,
      (_) => _Node(
        x: rng.nextDouble(),
        y: rng.nextDouble(),
        // Very slow drift: about one screen width per 2–4 minutes.
        vx: (rng.nextDouble() - 0.5) * 0.010,
        vy: (rng.nextDouble() - 0.5) * 0.010,
        r: 1.6 + rng.nextDouble() * 2.2,
        phase: rng.nextDouble() * pi * 2,
      ),
    );
    _ticker = createTicker((elapsed) {
      // ~30 fps is plenty for a slow background and halves battery use.
      final t = elapsed.inMicroseconds / 1e6;
      if (t - _time.value >= 1 / 30) _time.value = t;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduce && _ticker.isActive) _ticker.stop();
    if (!reduce && !_ticker.isActive) _ticker.start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Stack(
      children: [
        Positioned.fill(
          child: RepaintBoundary(
            child: CustomPaint(
              painter: _BackdropPainter(
                time: _time,
                nodes: _nodes,
                base: dark ? scheme.surface : const Color(0xFFFDFBF2),
                glowA: scheme.primaryContainer,
                glowB: scheme.tertiaryContainer,
                line: scheme.primary,
                dark: dark,
              ),
            ),
          ),
        ),
        widget.child,
      ],
    );
  }
}

class _Node {
  final double x, y, vx, vy, r, phase;
  const _Node({
    required this.x,
    required this.y,
    required this.vx,
    required this.vy,
    required this.r,
    required this.phase,
  });

  /// Position at time [t], wrapping around the edges.
  Offset at(double t, Size s) {
    double wrap(double v) => v - v.floorToDouble();
    final px = wrap(x + vx * t + 0.012 * sin(t * 0.3 + phase));
    final py = wrap(y + vy * t + 0.012 * cos(t * 0.27 + phase));
    return Offset(px * s.width, py * s.height);
  }
}

class _BackdropPainter extends CustomPainter {
  final ValueNotifier<double> time;
  final List<_Node> nodes;
  final Color base, glowA, glowB, line;
  final bool dark;

  _BackdropPainter({
    required this.time,
    required this.nodes,
    required this.base,
    required this.glowA,
    required this.glowB,
    required this.line,
    required this.dark,
  }) : super(repaint: time);

  @override
  void paint(Canvas canvas, Size size) {
    final t = time.value;
    canvas.drawRect(Offset.zero & size, Paint()..color = base);

    // Two large soft glows wandering slowly.
    final shortest = size.shortestSide;
    void glow(Color c, double cx, double cy, double radius) {
      final center = Offset(cx * size.width, cy * size.height);
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..shader = RadialGradient(
            colors: [
              c.withValues(alpha: dark ? 0.22 : 0.45),
              c.withValues(alpha: 0),
            ],
          ).createShader(Rect.fromCircle(center: center, radius: radius)),
      );
    }

    glow(
      glowA,
      0.2 + 0.12 * sin(t * 0.07),
      0.18 + 0.08 * cos(t * 0.05),
      shortest * 0.9,
    );
    glow(
      glowB,
      0.85 + 0.1 * cos(t * 0.06),
      0.8 + 0.1 * sin(t * 0.045),
      shortest * 0.85,
    );

    // Neural network: nodes linked when close, links fade with distance.
    final pts = [for (final n in nodes) n.at(t, size)];
    final maxDist = shortest * 0.32;
    final linkPaint = Paint()
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    for (var i = 0; i < pts.length; i++) {
      for (var j = i + 1; j < pts.length; j++) {
        final d = (pts[i] - pts[j]).distance;
        if (d > maxDist) continue;
        final a = (1 - d / maxDist) * (dark ? 0.16 : 0.13);
        linkPaint.color = line.withValues(alpha: a);
        canvas.drawLine(pts[i], pts[j], linkPaint);
      }
    }
    final nodePaint = Paint();
    for (var i = 0; i < pts.length; i++) {
      // Gentle pulse, like signals moving through the network.
      final pulse = 0.5 + 0.5 * sin(t * 0.8 + nodes[i].phase);
      nodePaint.color = line.withValues(
        alpha: (dark ? 0.18 : 0.14) + 0.12 * pulse,
      );
      canvas.drawCircle(pts[i], nodes[i].r * (0.85 + 0.3 * pulse), nodePaint);
    }
  }

  @override
  bool shouldRepaint(_BackdropPainter old) =>
      old.base != base || old.glowA != glowA || old.line != line;
}
