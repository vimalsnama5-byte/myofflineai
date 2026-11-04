import 'dart:math';
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../services/app_settings.dart';
import '../services/avatar_controller.dart';
import '../services/viseme_track.dart';

/// 2D talking avatar with Papagayo / Preston Blair lip sync.
///
/// Drawn entirely with Flutter (no 3D engine), so it always fits its box
/// exactly and looks identical on every phone. Every frame it reads the
/// current mouth shape from [AvatarController.mouthNow] and eases the
/// drawn mouth toward it, so shapes flow into each other the way a
/// hand-animated Papagayo mouth chart does. Blinks, breathing and small
/// head movements keep it alive between replies.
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
    f.loud += ((shape == MouthShape.rest ? 0 : open) - f.loud) * (1 - exp(-dt * 8));

    // Blinks every 2–5.5 s, 150 ms long; occasionally a double blink.
    if (f.time >= _nextBlink) {
      f.blinkStart = f.time;
      _nextBlink = f.time +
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
      MouthShape.rest => const MouthPose(width: 0.78, open: 0, smile: 0.4),
      MouthShape.ai => MouthPose(
          width: 0.95, open: 0.85 * g, teethTop: 0.75, teethBottom: 0.25,
          tongue: 0.6, smile: 0.12),
      MouthShape.e => MouthPose(
          width: 1.06, open: 0.42 * g, teethTop: 0.9, teethBottom: 0.75,
          tongue: 0.2, smile: 0.35),
      MouthShape.o => MouthPose(
          width: 0.66, open: 0.8 * g, round: 0.85, teethTop: 0.3,
          tongue: 0.5),
      MouthShape.u => MouthPose(width: 0.52, open: 0.38 * g, round: 1),
      MouthShape.wq => MouthPose(width: 0.46, open: 0.22 * g, round: 1),
      MouthShape.l => MouthPose(
          width: 0.88, open: 0.55 * g, teethTop: 0.6, tongue: 0.9,
          tongueUp: 1, smile: 0.1),
      MouthShape.etc => MouthPose(
          width: 0.9, open: 0.3 * g, teethTop: 0.85, teethBottom: 0.8,
          tongue: 0.3, smile: 0.15),
      MouthShape.fv => const MouthPose(
          width: 0.9, open: 0.05, bite: 1, teethTop: 1, smile: 0.1),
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

class _AvatarPainter extends CustomPainter {
  final _FrameState f;
  final bool useViewSettings;
  _AvatarPainter(this.f, this.useViewSettings) : super(repaint: f);

  // Design canvas: 300 × 300 units, head & shoulders.
  static const _skin = Color(0xFFC68B66);
  static const _skinShade = Color(0xFFAD7252);
  static const _skinLight = Color(0xFFD6A07E);
  static const _hair = Color(0xFF231714);
  static const _hairLight = Color(0xFF3A2620);
  static const _top = Color(0xFF2F7A68);
  static const _topShade = Color(0xFF235E50);
  static const _trim = Color(0xFFE2B657);
  static const _iris = Color(0xFF3B2416);
  static const _lips = Color(0xFFA9545B);
  static const _lipsDark = Color(0xFF7E3940);
  static const _mouthIn = Color(0xFF451A22);
  static const _teeth = Color(0xFFF8F4EE);
  static const _tongue = Color(0xFFD7727A);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final s = AppSettings.instance;
    final zoom = useViewSettings ? s.avatarZoom.clamp(0.5, 3.0) : 1.0;
    final dx = useViewSettings ? s.avatarDx : 0.0;
    final dy = useViewSettings ? s.avatarDy : 0.0;

    // Fit the drawn content (x 20–280, y 34–300 design units) into the
    // box (contain), then apply zoom / pan.
    final scale = min(size.width / 260, size.height / 262) * zoom;
    canvas.save();
    canvas.translate(size.width / 2 - dx * size.width * 0.35,
        size.height / 2 + dy * size.height * 0.35);
    canvas.scale(scale);
    canvas.translate(-150, -167);

    final t = f.time;
    final breath = sin(t * 1.6) * 1.2;
    canvas.translate(0, breath);

    _drawBackHair(canvas);
    _drawBody(canvas);

    // Head group: gentle sway + a nod that follows speech energy.
    canvas.save();
    final tilt = 0.03 * sin(t * 0.9 + 0.5) + 0.012 * sin(t * 2.3);
    final nod = 1.8 * sin(t * 1.1) + 2.5 * f.loud;
    canvas.translate(150, 205);
    canvas.rotate(tilt);
    canvas.translate(-150, -205 + nod * 0.4);
    _drawHead(canvas);
    canvas.restore();

    canvas.restore();
  }

  void _drawBackHair(Canvas c) {
    final p = Path()
      ..moveTo(150, 40)
      ..cubicTo(80, 40, 70, 110, 78, 170)
      ..cubicTo(82, 215, 74, 245, 92, 262)
      ..lineTo(208, 262)
      ..cubicTo(226, 245, 218, 215, 222, 170)
      ..cubicTo(230, 110, 220, 40, 150, 40)
      ..close();
    c.drawPath(p, Paint()..color = _hair);
  }

  void _drawBody(Canvas c) {
    // Neck.
    final neck = RRect.fromRectAndRadius(
        const Rect.fromLTRB(131, 165, 169, 238), const Radius.circular(18));
    c.drawRRect(
        neck,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [_skinShade, _skin],
          ).createShader(neck.outerRect));

    // Shoulders / kurta.
    final body = Path()
      ..moveTo(18, 330)
      ..cubicTo(22, 268, 52, 240, 112, 228)
      ..quadraticBezierTo(150, 252, 188, 228)
      ..cubicTo(248, 240, 278, 268, 282, 330)
      ..close();
    c.drawPath(
        body,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [_top, _topShade],
          ).createShader(const Rect.fromLTRB(18, 225, 282, 330)));
    // Neckline.
    final neckline = Path()
      ..moveTo(116, 228)
      ..quadraticBezierTo(150, 270, 184, 228)
      ..quadraticBezierTo(150, 250, 116, 228)
      ..close();
    c.drawPath(neckline, Paint()..color = _skin);
    c.drawPath(
        Path()
          ..moveTo(114, 228)
          ..quadraticBezierTo(150, 272, 186, 228),
        Paint()
          ..color = _trim
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3);
  }

  void _drawHead(Canvas c) {
    // Ears + earrings.
    for (final x in [88.0, 212.0]) {
      c.drawOval(Rect.fromCenter(center: Offset(x, 128), width: 18, height: 28),
          Paint()..color = _skinShade);
      c.drawCircle(Offset(x, 148), 3.2, Paint()..color = _trim);
    }

    // Face.
    final face = Path()
      ..moveTo(150, 48)
      ..cubicTo(190, 48, 214, 82, 213, 120)
      ..cubicTo(212, 160, 186, 194, 150, 199)
      ..cubicTo(114, 194, 88, 160, 87, 120)
      ..cubicTo(86, 82, 110, 48, 150, 48)
      ..close();
    c.drawPath(
        face,
        Paint()
          ..shader = const RadialGradient(
            center: Alignment(-0.15, -0.25),
            radius: 0.9,
            colors: [_skinLight, _skin, _skinShade],
            stops: [0.0, 0.7, 1.0],
          ).createShader(const Rect.fromLTRB(87, 48, 213, 199)));

    // Cheeks.
    final blush = Paint()
      ..color = const Color(0x38E2606A)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);
    c.drawCircle(const Offset(114, 150), 12, blush);
    c.drawCircle(const Offset(186, 150), 12, blush);

    _drawEyes(c);
    _drawBrows(c);

    // Nose.
    c.drawPath(
        Path()
          ..moveTo(148, 126)
          ..quadraticBezierTo(143, 145, 147, 150)
          ..quadraticBezierTo(152, 154, 158, 149),
        Paint()
          ..color = _skinShade
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..strokeCap = StrokeCap.round);

    _drawMouth(c, const Offset(150, 172), 22);

    // Front hair: side-parted fringe framing the face.
    final fringe = Path()
      ..moveTo(84, 128)
      ..cubicTo(78, 66, 114, 36, 152, 37)
      ..cubicTo(192, 37, 224, 66, 216, 128)
      ..cubicTo(212, 100, 202, 82, 186, 72)
      ..cubicTo(170, 86, 140, 92, 112, 82)
      ..cubicTo(98, 94, 90, 108, 84, 128)
      ..close();
    c.drawPath(fringe, Paint()..color = _hair);
    c.drawPath(
        Path()
          ..moveTo(122, 48)
          ..quadraticBezierTo(150, 40, 182, 54),
        Paint()
          ..color = _hairLight
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..strokeCap = StrokeCap.round);
  }

  void _drawEyes(Canvas c) {
    final gx = 1.5 * sin(f.time * 0.37);
    final gy = 0.8 * sin(f.time * 0.23 + 1);
    for (final cx in [122.0, 178.0]) {
      final center = Offset(cx, 119);
      final white = Rect.fromCenter(center: center, width: 32, height: 19);
      final eye = Path()..addOval(white);
      c.save();
      c.clipPath(eye);
      c.drawRect(white, Paint()..color = const Color(0xFFFBF8F4));
      final iris = center + Offset(gx, gy + 1);
      c.drawCircle(iris, 8, Paint()..color = _iris);
      c.drawCircle(iris, 3.6, Paint()..color = const Color(0xFF120A07));
      c.drawCircle(iris + const Offset(-2.6, -2.6), 2.2,
          Paint()..color = const Color(0xE6FFFFFF));
      // Eyelid sweeping down for the blink (+ a slightly relaxed lid).
      final lid = 0.12 + 0.88 * f.blink;
      c.drawRect(
          Rect.fromLTRB(white.left - 2, white.top - 2, white.right + 2,
              white.top + white.height * lid),
          Paint()..color = _skin);
      c.restore();
      // Lash line follows the lid.
      final y = white.top + white.height * (0.12 + 0.88 * f.blink);
      c.drawPath(
          Path()
            ..moveTo(white.left - 2, center.dy + 1)
            ..quadraticBezierTo(
                cx, y - (1 - f.blink) * 6, white.right + 2, center.dy + 1),
          Paint()
            ..color = const Color(0xFF1A110E)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.6
            ..strokeCap = StrokeCap.round);
    }
  }

  void _drawBrows(Canvas c) {
    final raise = 3.0 * f.loud + 0.8 * sin(f.time * 0.6);
    final p = Paint()
      ..color = _hair
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.2
      ..strokeCap = StrokeCap.round;
    c.drawPath(
        Path()
          ..moveTo(106, 101 - raise * 0.6)
          ..quadraticBezierTo(122, 92 - raise, 138, 99 - raise * 0.8),
        p);
    c.drawPath(
        Path()
          ..moveTo(162, 99 - raise * 0.8)
          ..quadraticBezierTo(178, 92 - raise, 194, 101 - raise * 0.6),
        p);
  }

  void _drawMouth(Canvas c, Offset at, double u) {
    final m = f.mouth;
    c.save();
    c.translate(at.dx, at.dy);

    final cw = u * m.width * (1 - 0.32 * m.round); // corner half-width
    final cy = -u * 0.10 * m.smile; // corners lift when smiling
    final h = u * 0.95 * m.open;
    final topIn = -h * 0.42;
    final botIn = h * 0.58;
    final thick = 1 - 0.35 * m.press;
    final topOut = topIn - u * 0.20 * thick - u * 0.04 * m.round;
    final botOut = botIn + u * 0.26 * thick - u * 0.14 * m.bite;

    // Lips (outer shape).
    final lips = Path()
      ..moveTo(-cw, cy)
      ..cubicTo(-cw * 0.62, cy + (topOut - cy) * 0.75, -cw * 0.34, topOut,
          -cw * 0.13, topOut)
      ..quadraticBezierTo(0, topOut + u * 0.07, cw * 0.13, topOut)
      ..cubicTo(cw * 0.34, topOut, cw * 0.62, cy + (topOut - cy) * 0.75, cw,
          cy)
      ..cubicTo(cw * 0.62, botOut * 1.3, -cw * 0.62, botOut * 1.3, -cw, cy)
      ..close();
    c.drawPath(lips, Paint()..color = _lips);

    // Opening with teeth and tongue.
    if (h > 0.6) {
      final ic = cw * 0.86;
      final inner = Path()
        ..moveTo(-ic, cy)
        ..cubicTo(-ic * 0.45, topIn * 1.33, ic * 0.45, topIn * 1.33, ic, cy)
        ..cubicTo(ic * 0.45, botIn * 1.33, -ic * 0.45, botIn * 1.33, -ic, cy)
        ..close();
      c.drawPath(inner, Paint()..color = _mouthIn);
      c.save();
      c.clipPath(inner);
      final teeth = Paint()..color = _teeth;
      if (m.teethTop > 0.02) {
        c.drawRect(
            Rect.fromLTRB(-ic, topIn * 1.2, ic, topIn + u * 0.26 * m.teethTop),
            teeth);
      }
      if (m.teethBottom > 0.02) {
        c.drawRect(
            Rect.fromLTRB(
                -ic, botIn - u * 0.2 * m.teethBottom, ic, botIn * 1.2),
            teeth);
      }
      if (m.tongue > 0.02) {
        final ty = lerpDouble(botIn - u * 0.05, topIn + u * 0.22, m.tongueUp)!;
        c.drawOval(
            Rect.fromCenter(
                center: Offset(0, ty),
                width: ic * 1.1,
                height: u * 0.42 * m.tongue),
            Paint()..color = _tongue);
      }
      c.restore();
    }

    // Lip seam — strong when pressed (MBP), soft when just closed.
    final seamY = cy + (h > 0.6 ? 0 : u * 0.02);
    c.drawPath(
        Path()
          ..moveTo(-cw * 0.98, cy)
          ..quadraticBezierTo(0, seamY + u * 0.05 * (1 - m.press), cw * 0.98, cy),
        Paint()
          ..color = _lipsDark.withValues(alpha: h > 0.6 ? 0.0 : 0.55 + 0.4 * m.press)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6 + 1.2 * m.press
          ..strokeCap = StrokeCap.round);

    // FV: upper teeth resting on the lower lip.
    if (m.bite > 0.05) {
      c.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromLTRB(-cw * 0.5, cy - u * 0.02, cw * 0.5,
                  cy + u * 0.16 * m.bite),
              Radius.circular(u * 0.05)),
          Paint()..color = _teeth.withValues(alpha: m.bite.clamp(0.0, 1.0)));
    }
    c.restore();
  }

  @override
  bool shouldRepaint(_AvatarPainter old) => false;
}
