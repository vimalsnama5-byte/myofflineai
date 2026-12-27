import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:packet_ai/services/avatar_controller.dart';
import 'package:packet_ai/services/viseme_track.dart';
import 'package:packet_ai/ui/papagayo_avatar.dart';

/// Renders one frame and returns it as an image.
Future<ui.Image> render(
  MouthShape shape,
  double open, {
  int size = 300,
  double blink = 0,
}) {
  final recorder = ui.PictureRecorder();
  assistantStill(
    shape,
    open,
    blink: blink,
  ).paint(Canvas(recorder), Size.square(size.toDouble()));
  return recorder.endRecording().toImage(size, size);
}

Future<List<int>> pixels(ui.Image image) async =>
    (await image.toByteData())!.buffer.asUint8List();

void main() {
  testWidgets('every mouth shape is drawn, and each one looks different', (
    tester,
  ) async {
    await tester.runAsync(() async {
      // Set PACKET_STILLS=<folder> to save the frames (for store pictures).
      final folder = Platform.environment['PACKET_STILLS'];
      final seen = <String>{};
      for (final shape in MouthShape.values) {
        final data = await pixels(await render(shape, 0.8));
        expect(data[3], 0, reason: 'the corners stay transparent');
        seen.add(data.join(','));
        if (folder != null) {
          final png = await (await render(
            shape,
            0.8,
            size: 1000,
          )).toByteData(format: ui.ImageByteFormat.png);
          File('$folder/${shape.name}.png')
              .writeAsBytesSync(png!.buffer.asUint8List());
        }
      }
      expect(seen, hasLength(MouthShape.values.length));
    });
  });

  testWidgets('a blink closes the eyes', (tester) async {
    await tester.runAsync(() async {
      final open = await pixels(await render(MouthShape.rest, 0));
      final shut = await pixels(await render(MouthShape.rest, 0, blink: 1));
      expect(open, isNot(shut));
    });
  });

  testWidgets('the avatar runs in small, wide and tall boxes', (tester) async {
    for (final size in const [Size(40, 40), Size(400, 120), Size(120, 400)]) {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox.fromSize(
              size: size,
              child: PapagayoAvatar(controller: AvatarController()),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 3));
      expect(tester.takeException(), isNull);
    }
  });
}
