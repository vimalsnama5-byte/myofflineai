import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../services/app_settings.dart';

/// One clock for every page: each route paints its own copy of the
/// backdrop, and because they all read the same time the animation looks
/// continuous through page transitions.
final Stopwatch _clock = Stopwatch()..start();

/// Animated vector (SVG-style) background — drifting soft blobs, flowing
/// wave lines and slowly floating rings — painted behind a page.
/// Repaints at ~30 fps inside its own [RepaintBoundary], so the page
/// content above it is never rebuilt. Static when the setting is off.
class AnimatedBackdrop extends StatefulWidget {
  final Widget child;
  const AnimatedBackdrop({super.key, required this.child});

  @override
  State<AnimatedBackdrop> createState() => _AnimatedBackdropState();
}

class _AnimatedBackdropState extends State<AnimatedBackdrop>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _time = ValueNotifier<double>(_clock.elapsedMilliseconds / 1000);
  int _lastMs = 0;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((_) {
      final ms = _clock.elapsedMilliseconds;
      if (ms - _lastMs < 33) return; // ~30 fps is plenty for slow drift
      _lastMs = ms;
      _time.value = ms / 1000;
    });
    AppSettings.instance.addListener(_sync);
    _sync();
  }

  void _sync() {
    final on = AppSettings.instance.animatedBackground;
    if (on && !_ticker.isActive) _ticker.start();
    if (!on && _ticker.isActive) _ticker.stop();
  }

  @override
  void dispose() {
    AppSettings.instance.removeListener(_sync);
    _ticker.dispose();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final scheme = theme.colorScheme;
    final base = dark ? scheme.surface : const Color(0xFFFDFBF2);
    return Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: RepaintBoundary(
            child: CustomPaint(
              painter: _BackdropPainter(
                time: _time,
                base: base,
                blobs: [
                  scheme.primaryContainer,
                  scheme.tertiaryContainer,
                  scheme.secondaryContainer,
                  scheme.primary,
                ],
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

class _BackdropPainter extends CustomPainter {
  final ValueNotifier<double> time;
  final Color base;
  final List<Color> blobs;
  final Color line;
  final bool dark;

  _BackdropPainter({
    required this.time,
    required this.base,
    required this.blobs,
    required this.line,
    required this.dark,
  }) : super(repaint: time);

  @override
  void paint(Canvas canvas, Size size) {
    final t = time.value;
    final w = size.width, h = size.height;
    canvas.drawRect(Offset.zero & size, Paint()..color = base);

    // Soft blobs on slow Lissajous paths (radial gradients — no blur
    // filter, which would be expensive every frame).
    final blobAlpha = dark ? 0.22 : 0.45;
    const paths = [
      // (cx, cy, ax, ay, fx, fy, phase, radius as fraction of width)
      (0.15, 0.18, 0.18, 0.10, 0.050, 0.070, 0.0, 0.75),
      (0.90, 0.40, 0.14, 0.16, 0.040, 0.055, 1.7, 0.65),
      (0.30, 0.85, 0.20, 0.08, 0.060, 0.045, 3.1, 0.70),
      (0.75, 0.95, 0.10, 0.12, 0.035, 0.065, 4.4, 0.45),
    ];
    for (var i = 0; i < paths.length; i++) {
      final (cx, cy, ax, ay, fx, fy, ph, r) = paths[i];
      final c = Offset(
        w * (cx + ax * sin(t * fx * 2 * pi + ph)),
        h * (cy + ay * cos(t * fy * 2 * pi + ph * 0.7)),
      );
      final radius = w * r * (1 + 0.08 * sin(t * 0.3 + ph));
      final color = blobs[i % blobs.length]
          .withValues(alpha: i == 3 ? blobAlpha * 0.35 : blobAlpha);
      canvas.drawCircle(
        c,
        radius,
        Paint()
          ..shader = RadialGradient(
            colors: [color, color.withValues(alpha: 0)],
          ).createShader(Rect.fromCircle(center: c, radius: radius)),
      );
    }

    // Flowing wave lines across the lower part of the screen.
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (var k = 0; k < 3; k++) {
      final y0 = h * (0.72 + k * 0.07);
      final amp = h * (0.018 + k * 0.006);
      final path = Path()..moveTo(0, y0);
      for (var x = 0.0; x <= w + 8; x += 8) {
        final y = y0 +
            amp * sin(x / w * 2 * pi * (1.2 + k * 0.3) + t * (0.5 + k * 0.17)) +
            amp * 0.5 * sin(x / w * 2 * pi * 3.1 - t * 0.35 + k);
        path.lineTo(x, y);
      }
      stroke
        ..strokeWidth = 1.4 - k * 0.3
        ..color = line.withValues(alpha: (dark ? 0.16 : 0.12) - k * 0.03);
      canvas.drawPath(path, stroke);
    }

    // Small rings drifting upward and fading in/out.
    final ring = Paint()..style = PaintingStyle.stroke;
    for (var i = 0; i < 9; i++) {
      final seed = i * 97.31;
      final speed = 0.012 + (i % 4) * 0.004;
      final p = (t * speed + (seed % 1.0) + i / 9) % 1.0; // 0..1 lifetime
      final x = w * ((sin(seed) * 0.5 + 0.5) * 0.9 + 0.05) +
          12 * sin(t * 0.4 + seed);
      final y = h * (1.05 - p * 1.15);
      final r = 4.0 + (i % 3) * 3.0;
      final fade = sin(p * pi); // 0 at the ends of its path
      ring
        ..strokeWidth = 1.2
        ..color = line.withValues(alpha: (dark ? 0.22 : 0.18) * fade);
      canvas.drawCircle(Offset(x, y), r, ring);
    }
  }

  @override
  bool shouldRepaint(_BackdropPainter old) =>
      old.base != base ||
      old.line != line ||
      old.dark != dark ||
      old.time != time ||
      !listEquals(old.blobs, blobs);

  static bool listEquals(List<Color> a, List<Color> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// Wraps every pushed page in an [AnimatedBackdrop] so all screens share
/// the animated background (scaffolds are transparent in the theme).
class BackdropPageTransitionsBuilder extends PageTransitionsBuilder {
  final PageTransitionsBuilder inner;
  const BackdropPageTransitionsBuilder(
      {this.inner = const ZoomPageTransitionsBuilder()});

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) =>
      inner.buildTransitions(route, context, animation, secondaryAnimation,
          AnimatedBackdrop(child: child));
}
