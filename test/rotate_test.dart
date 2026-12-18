import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:flexplayer/frame_grab.dart';

const red = [255, 0, 0, 255], green = [0, 255, 0, 255], blue = [0, 0, 255, 255], white = [255, 255, 255, 255];

/// A 2×2 image:  red green / blue white.
Future<ui.Image> _square() {
  final done = Completer<ui.Image>();
  ui.decodeImageFromPixels(Uint8List.fromList([...red, ...green, ...blue, ...white]), 2, 2, ui.PixelFormat.rgba8888, done.complete);
  return done.future;
}

Future<ui.Image> _wide() {
  final done = Completer<ui.Image>();
  ui.decodeImageFromPixels(Uint8List.fromList([...red, ...green, ...blue]), 3, 1, ui.PixelFormat.rgba8888, done.complete);
  return done.future;
}

Future<List<List<int>>> _pixels(ui.Image image) async {
  final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
  return [for (var i = 0; i < data.length; i += 4) data.sublist(i, i + 4)];
}

void main() {
  testWidgets('frames turn clockwise to match the display', (tester) async {
    await tester.runAsync(() async {
      final square = await _square();
      expect(await _pixels(await rotateImageClockwise(square, 90)), [blue, red, white, green]);
      expect(await _pixels(await rotateImageClockwise(square, 180)), [white, blue, green, red]);
      expect(await _pixels(await rotateImageClockwise(square, 270)), [green, white, red, blue]);
      final wide = await _wide();
      final tall = await rotateImageClockwise(wide, 270);
      expect((tall.width, tall.height), (1, 3), reason: 'a landscape frame becomes portrait');
      expect(await _pixels(tall), [blue, green, red]);
    });
  });
}
