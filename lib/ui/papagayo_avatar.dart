import 'dart:math';
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../services/app_settings.dart';
import '../services/avatar_controller.dart';
import '../services/viseme_track.dart';

/// Packet, the green assistant: a 2D talking avatar with Papagayo /
/// Preston Blair lip sync.
///
/// Drawn entirely with Flutter (no 3D engine), so it always fits its box
/// exactly and looks identical on every phone. Every frame it reads the
/// current mouth shape from [AvatarController.mouthNow] and eases the
/// drawn mouth toward it, so shapes flow into each other the way a
/// hand-animated Papagayo mouth chart does. Blinks, floating and small
/// movements keep it alive between replies.
class PapagayoAvatar extends StatefulWidget {
  final AvatarController controller;

  /// Applies the Avatar view zoom / pan settings.
  final bool useViewSettings;

  const PapagayoAvatar({
    super.key,
    required this.controller,
    this.useViewSettings = true,
  });

  @override
  State<PapagayoAvatar> createState() => _PapagayoAvatarState();
}

class _PapagayoAvatarState extends State<PapagayoAvatar>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _frame = _FrameState();
  final _rng = Random();
  Duration _last = Duration.zero;
  double _nextBlink = 2.0;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick)..start();
  }

  void _tick(Duration elapsed) {
    final dt = ((elapsed - _last).inMicroseconds / 1e6).clamp(0.0, 0.1);
    _last = elapsed;
    final f = _frame;
    f.time += dt;

    // Mouth: ease toward the current Papagayo shape (~40 ms to settle) so
    // consecutive shapes blend instead of popping.
    final (shape, open) = widget.controller.mouthNow();
    final target = MouthPose.forShape(shape, open);
    final k = 1 - exp(-dt * 26);
    f.mouth = MouthPose.lerp(f.mouth, target, k);
    f.loud +=
        ((shape == MouthShape.rest ? 0 : open) - f.loud) * (1 - exp(-dt * 8));

    // Blinks every 2–5.5 s, 150 ms long; occasionally a double blink.
    if (f.time >= _nextBlink) {
      f.blinkStart = f.time;
      _nextBlink =
          f.time +
          (_rng.nextDouble() < 0.15 ? 0.35 : 2.0 + _rng.nextDouble() * 3.5);
    }
    final b = (f.time - f.blinkStart) / 0.15;
    f.blink = b < 0 || b > 1 ? 0 : (b < 0.5 ? b * 2 : (1 - b) * 2);

    f.notify();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _frame.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: CustomPaint(
        painter: _AvatarPainter(_frame, widget.useViewSettings),
        size: Size.infinite,
      ),
    );
  }
}

class _FrameState extends ChangeNotifier {
  double time = 0;
  double blink = 0;
  double blinkStart = -10;
  double loud = 0;
  MouthPose mouth = MouthPose.forShape(MouthShape.rest, 0);
  void notify() => notifyListeners();
}

/// Continuous mouth parameters, so Papagayo shapes can be blended.
class MouthPose {
  final double width; // half-width, × mouth unit
  final double open; // opening height 0..1
  final double round; // corners pulled in (O/U/WQ)
  final double teethTop;
  final double teethBottom;
  final double tongue;
  final double tongueUp; // L: tongue tip behind upper teeth
  final double press; // MBP: lips pressed together
  final double bite; // FV: upper teeth on lower lip
  final double smile;

  const MouthPose({
    required this.width,
    required this.open,
    this.round = 0,
    this.teethTop = 0,
    this.teethBottom = 0,
    this.tongue = 0,
    this.tongueUp = 0,
    this.press = 0,
    this.bite = 0,
    this.smile = 0,
  });

  /// The Preston Blair chart as drawable poses; [loud] (0..1) scales how
  /// wide the open shapes get, like the audio envelope in Papagayo.
  factory MouthPose.forShape(MouthShape s, double loud) {
    final g = (0.45 + 0.7 * loud).clamp(0.0, 1.0);
    return switch (s) {
      MouthShape.rest => const MouthPose(width: 0.86, open: 0, smile: 0.55),
      MouthShape.ai => MouthPose(
        width: 0.95,
        open: 0.85 * g,
        teethTop: 0.75,
        teethBottom: 0.25,
        tongue: 0.6,
        smile: 0.12,
      ),
      MouthShape.e => MouthPose(
        width: 1.06,
        open: 0.42 * g,
        teethTop: 0.9,
        teethBottom: 0.75,
        tongue: 0.2,
        smile: 0.35,
      ),
      MouthShape.o => MouthPose(
        width: 0.66,
        open: 0.8 * g,
        round: 0.85,
        teethTop: 0.3,
        tongue: 0.5,
      ),
      MouthShape.u => MouthPose(width: 0.52, open: 0.38 * g, round: 1),
      MouthShape.wq => MouthPose(width: 0.46, open: 0.22 * g, round: 1),
      MouthShape.l => MouthPose(
        width: 0.88,
        open: 0.55 * g,
        teethTop: 0.6,
        tongue: 0.9,
        tongueUp: 1,
        smile: 0.1,
      ),
      MouthShape.etc => MouthPose(
        width: 0.9,
        open: 0.3 * g,
        teethTop: 0.85,
        teethBottom: 0.8,
        tongue: 0.3,
        smile: 0.15,
      ),
      MouthShape.fv => const MouthPose(
        width: 0.9,
        open: 0.05,
        bite: 1,
        teethTop: 1,
        smile: 0.1,
      ),
      MouthShape.mbp => const MouthPose(width: 0.8, open: 0, press: 1),
    };
  }

  static MouthPose lerp(MouthPose a, MouthPose b, double t) {
    double l(double x, double y) => lerpDouble(x, y, t)!;
    return MouthPose(
      width: l(a.width, b.width),
      open: l(a.open, b.open),
      round: l(a.round, b.round),
      teethTop: l(a.teethTop, b.teethTop),
      teethBottom: l(a.teethBottom, b.teethBottom),
      tongue: l(a.tongue, b.tongue),
      tongueUp: l(a.tongueUp, b.tongueUp),
      press: l(a.press, b.press),
      bite: l(a.bite, b.bite),
      smile: l(a.smile, b.smile),
    );
  }
}

/// Draws Packet, the app's assistant: a glossy green orb with friendly eyes
/// and a mouth that follows the Papagayo shapes. The rings around it pulse
/// with the voice.
class _AvatarPainter extends CustomPainter {
  final _FrameState f;
  final bool useViewSettings;
  _AvatarPainter(this.f, this.useViewSettings) : super(repaint: f);

  // Design canvas: 300 × 300 units, orb centred on (150, 150).
  static const _centre = Offset(150, 150);
  static const _radius = 86.0;
  static const _orbLight = Color(0xFF9BF5CF);
  static const _orb = Color(0xFF3FD79F);
  static const _orbShade = Color(0xFF14936C);
  static const _ring = Color(0xFF1FB384);
  static const _ink = Color(0xFF0B2027);
  static const _teeth = Color(0xFFF4FFFB);
  static const _tongue = Color(0xFFFF7A66);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final s = AppSettings.instance;
    final zoom = useViewSettings ? s.avatarZoom.clamp(0.5, 3.0) : 1.0;
    final dx = useViewSettings ? s.avatarDx : 0.0;
    final dy = useViewSettings ? s.avatarDy : 0.0;

    // Fit the orb and its rings (radius 134 at full voice) into the box,
    // then apply zoom / pan.
    final scale = min(size.width, size.height) / 270 * zoom;
    canvas.save();
    canvas.translate(
      size.width / 2 - dx * size.width * 0.35,
      size.height / 2 + dy * size.height * 0.35,
    );
    canvas.scale(scale);
    canvas.translate(-_centre.dx, -_centre.dy);

    _drawRings(canvas);

    // The orb floats, tilts a little and stretches with the voice.
    final t = f.time;
    canvas.translate(_centre.dx, _centre.dy + 2.4 * sin(t * 1.6));
    canvas.rotate(0.035 * sin(t * 0.9 + 0.5) + 0.012 * sin(t * 2.3));
    final squash = 0.012 * sin(t * 1.6) + 0.02 * f.loud;
    canvas.scale(1 - squash * 0.6, 1 + squash);
    canvas.translate(-_centre.dx, -_centre.dy);
    _drawOrb(canvas);
    _drawEyes(canvas);
    _drawMouth(canvas, const Offset(150, 184), 27);

    canvas.restore();
  }

  void _drawRings(Canvas c) {
    for (var i = 3; i >= 1; i--) {
      final idle = 1.2 * sin(f.time * 1.6 - i * 0.7);
      final r = _radius + i * (10 + 4.5 * f.loud) + idle;
      c.drawCircle(
        _centre,
        r,
        Paint()..color = _ring.withValues(alpha: 0.30 - 0.075 * i),
      );
    }
  }

  void _drawOrb(Canvas c) {
    final rect = Rect.fromCircle(center: _centre, radius: _radius);
    c.drawCircle(_centre, _radius, Paint()..color = _orb);
    // Shade and light are separate two-colour gradients: a middle colour stop
    // showed up as a dashed seam on some GPUs.
    c.drawOval(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.24, -0.44),
          radius: 0.85,
          colors: [
            _orbShade.withValues(alpha: 0),
            _orbShade.withValues(alpha: 0.6),
          ],
        ).createShader(rect),
    );
    c.drawOval(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.24, -0.44),
          radius: 0.62,
          colors: [_orbLight, _orbLight.withValues(alpha: 0)],
        ).createShader(rect),
    );

    // Soft light from above.
    final gloss = Rect.fromCenter(
      center: const Offset(136, 92),
      width: 74,
      height: 30,
    );
    c.drawOval(
      gloss,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: 0.6),
            Colors.white.withValues(alpha: 0),
          ],
        ).createShader(gloss),
    );
  }

  void _drawEyes(Canvas c) {
    // Eyes wander slowly and widen a touch while speaking.
    final look = Offset(2.4 * sin(f.time * 0.37), 1.4 * sin(f.time * 0.23 + 1));
    final height = lerpDouble(34 + 3 * f.loud, 3.5, f.blink)!;
    for (final x in [121.0, 179.0]) {
      final at = Offset(x, 142) + look;
      c.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: at, width: 20, height: height),
          const Radius.circular(10),
        ),
        Paint()..color = _ink,
      );
      if (f.blink < 0.5) {
        c.drawCircle(
          at + const Offset(3.2, -8.5),
          3.6,
          Paint()..color = Colors.white.withValues(alpha: 1 - f.blink * 2),
        );
        c.drawCircle(
          at + const Offset(-3.4, 8),
          1.8,
          Paint()..color = Colors.white.withValues(alpha: 0.6 - f.blink),
        );
      }
    }
  }

  void _drawMouth(Canvas c, Offset at, double u) {
    final m = f.mouth;
    c.save();
    c.translate(at.dx, at.dy);

    final cw = u * m.width * (1 - 0.32 * m.round); // corner half-width
    final cy = -u * 0.28 * m.smile; // corners lift when smiling
    final h = u * 1.05 * m.open;
    final topIn = -h * 0.34 + cy * 0.4;
    final botIn = h * 0.66;

    // Closed or nearly closed: a single line, curved into a smile at rest
    // and straight when the lips press together (MBP).
    final line = 1 - (h / (u * 0.16)).clamp(0.0, 1.0);
    if (line > 0) {
      c.drawPath(
        Path()
          ..moveTo(-cw, cy)
          ..quadraticBezierTo(0, u * 0.62 * m.smile, cw, cy),
        Paint()
          ..color = _ink.withValues(alpha: line)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5
          ..strokeCap = StrokeCap.round,
      );
    }

    // Open: a soft opening with teeth and tongue.
    if (h > 0.6) {
      final mouth = Path()
        ..moveTo(-cw, cy)
        ..cubicTo(-cw * 0.7, topIn * 1.33, cw * 0.7, topIn * 1.33, cw, cy)
        ..cubicTo(cw * 0.9, botIn * 1.4, -cw * 0.9, botIn * 1.4, -cw, cy)
        ..close();
      final alpha = 1 - line;
      c.drawPath(
        mouth,
        Paint()
          ..color = _ink.withValues(alpha: alpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..strokeJoin = StrokeJoin.round,
      );
      c.drawPath(mouth, Paint()..color = _ink.withValues(alpha: alpha));
      c.save();
      c.clipPath(mouth);
      if (m.tongue > 0.02) {
        final ty = lerpDouble(botIn, topIn + u * 0.3, m.tongueUp)!;
        c.drawOval(
          Rect.fromCenter(
            center: Offset(0, ty),
            width: cw * 1.15,
            height: u * 0.62 * m.tongue,
          ),
          Paint()..color = _tongue.withValues(alpha: alpha),
        );
      }
      if (m.teethTop > 0.02) {
        c.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTRB(
              -cw * 0.62,
              topIn - u * 0.3,
              cw * 0.62,
              topIn + u * 0.17 * m.teethTop,
            ),
            Radius.circular(u * 0.08),
          ),
          Paint()..color = _teeth.withValues(alpha: alpha),
        );
      }
      c.restore();
    }

    // FV: upper teeth resting on the lower lip.
    if (m.bite > 0.05) {
      c.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(-cw * 0.55, cy, cw * 0.55, cy + u * 0.2 * m.bite),
          Radius.circular(u * 0.08),
        ),
        Paint()..color = _teeth.withValues(alpha: m.bite.clamp(0.0, 1.0)),
      );
    }
    c.restore();
  }

  @override
  bool shouldRepaint(_AvatarPainter old) => false;
}

/// One fixed frame of the assistant, for tests and store pictures.
@visibleForTesting
CustomPainter assistantStill(
  MouthShape shape,
  double open, {
  double blink = 0,
}) => _AvatarPainter(
  _FrameState()
    ..mouth = MouthPose.forShape(shape, open)
    ..loud = shape == MouthShape.rest ? 0 : open
    ..blink = blink,
  false,
);
