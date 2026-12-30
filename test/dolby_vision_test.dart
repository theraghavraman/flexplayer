import 'dart:io';
import 'dart:typed_data';

import 'package:flexplayer/dolby_vision.dart';
import 'package:flutter_test/flutter_test.dart';

List<int> box(String type, List<int> body) {
  final size = body.length + 8;
  return [size >> 24 & 255, size >> 16 & 255, size >> 8 & 255, size & 255, ...type.codeUnits, ...body];
}

void main() {
  List<int> record(int profile) => [1, 0, profile << 1, 0x4d, 0x10, 0, 0, 0];

  test('reads the profile from MP4 and Matroska records', () {
    expect(dolbyVisionProfile(Uint8List.fromList([9, 9, ...box('dvcC', record(5)), 9])), 5);
    expect(dolbyVisionProfile(Uint8List.fromList([9, 9, ...box('dvvC', record(8)), 9])), 8);
    // BlockAddIDType "dvcC", then BlockAddIDExtraData.
    expect(dolbyVisionProfile(Uint8List.fromList([0x41, 0xE7, 0x84, ...'dvcC'.codeUnits, 0x41, 0xED, 0x98, ...record(5), 0])), 5);
  });

  test('ordinary and damaged data has none', () {
    expect(dolbyVisionProfile(Uint8List(0)), isNull);
    expect(dolbyVisionProfile(Uint8List.fromList('dvcC'.codeUnits)), isNull);
    expect(dolbyVisionProfile(Uint8List.fromList([...'dvcC'.codeUnits, 7, 7, 7, 7, 7, 7, 7, 7])), isNull);
    expect(dolbyVisionProfile(Uint8List.fromList(List.filled(4096, 0x64))), isNull);
  });

  test('finds the header at the end of a file and survives bad ones', () async {
    final dir = await Directory.systemTemp.createTemp('flex_dv');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/a.mp4');
    await file.writeAsBytes([
      ...box('ftyp', List.filled(16, 0)),
      ...box('mdat', List.filled(5000, 1)),
      ...box('moov', [...List.filled(64, 0), ...box('dvcC', record(5))]),
    ]);
    expect(await readDolbyVisionProfile(file.path), 5);
    await file.writeAsBytes([...box('ftyp', List.filled(16, 0)), 0, 0, 0, 1, ...'mdat'.codeUnits, ...List.filled(8, 255)]);
    expect(await readDolbyVisionProfile(file.path), isNull);
    await file.writeAsBytes([1, 2, 3]);
    expect(await readDolbyVisionProfile(file.path), isNull);
    expect(await readDolbyVisionProfile('${dir.path}/missing.mkv'), isNull);
  });
}
