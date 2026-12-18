import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flexplayer/frame_grab.dart';

/// Signature + IHDR (+ IEND when [complete]) for a [w]×[h] PNG header.
Uint8List _png(int w, int h, {int depth = 8, int color = 2, bool complete = true}) {
  final b = BytesBuilder()
    ..add([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    ..add([0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52])
    ..add([w >> 24, (w >> 16) & 255, (w >> 8) & 255, w & 255])
    ..add([h >> 24, (h >> 16) & 255, (h >> 8) & 255, h & 255])
    ..add([depth, color, 0, 0, 0])
    ..add([0, 0, 0, 0]) // IHDR CRC (not checked)
    ..add(List<int>.filled(12, 0)); // stand-in for image data
  if (complete) b.add([0, 0, 0, 0, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82]);
  return b.toBytes();
}

void main() {
  test('PNG header gives size and bit depth', () {
    final info = parsePngHeader(_png(3840, 2160, depth: 16));
    expect(info, isNotNull);
    expect((info!.width, info.height, info.bitDepth), (3840, 2160, 16));
    expect(pngSize(_png(7680, 4320)), (7680, 4320));
  });

  test('broken or fake PNG headers are rejected', () {
    expect(parsePngHeader([1, 2, 3]), isNull);
    expect(parsePngHeader(_png(0, 2160)), isNull, reason: 'zero width');
    expect(parsePngHeader(_png(100, 100, depth: 12)), isNull, reason: 'impossible bit depth');
    expect(parsePngHeader(_png(100, 100, color: 2, depth: 4)), isNull, reason: 'RGB must be 8 or 16 bit');
    final wrongChunk = _png(100, 100)..[12] = 0x58;
    expect(parsePngHeader(wrongChunk), isNull);
    expect(parsePngHeader(Uint8List.fromList('not a png at all, just some text here'.codeUnits)), isNull);
  });

  test('a PNG file cut off before IEND fails validation', () async {
    final dir = Directory.systemTemp.createTempSync('flex_png');
    addTearDown(() => dir.deleteSync(recursive: true));
    final good = File('${dir.path}/good.png')..writeAsBytesSync(_png(1920, 1080, depth: 16));
    final cut = File('${dir.path}/cut.png')..writeAsBytesSync(_png(1920, 1080, complete: false));
    final info = await validatePngFile(good.path);
    expect((info?.width, info?.height, info?.bitDepth), (1920, 1080, 16));
    expect(await validatePngFile(cut.path), isNull);
    expect(await validatePngFile('${dir.path}/missing.png'), isNull);
  });
}
