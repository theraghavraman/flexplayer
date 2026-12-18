import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flexplayer/subtitles/movie_hash.dart';

// Expected values were computed independently with Python's struct module
// (sum of little-endian uint64 words modulo 2^64, plus the file size).
void main() {
  test('hex64 prints all 64 bits, also for negative ints', () {
    expect(hex64(0), '0000000000000000');
    expect(hex64(-1), 'ffffffffffffffff');
    expect(hex64(0x0123456789abcdef), '0123456789abcdef');
    expect(hex64(-9223372036854775807 - 1), '8000000000000000');
  });

  test('hash of small blocks', () {
    final head = Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]);
    final tail = Uint8List.fromList([9, 10, 11, 12, 13, 14, 15, 16]);
    expect(movieHashOf(16, head, tail), '18161412100e0c1a');
  });

  test('hash wraps around 64 bits', () {
    final ones = Uint8List(kMovieHashChunk)..fillRange(0, kMovieHashChunk, 0xff);
    expect(movieHashOf(131072, ones, ones), '000000000001c000');
  });

  test('hash of files on disk', () async {
    final dir = await Directory.systemTemp.createTemp('flexplayer-hash-');
    try {
      final patterned = File('${dir.path}/patterned.bin');
      await patterned.writeAsBytes(List<int>.generate(200000, (i) => (i * 7 + 3) % 256));
      final a = await hashLocalFile(patterned.path);
      expect(a, isNotNull);
      expect(a!.hash, '60a0df1f5fa2cd40');
      expect(a.size, 200000);

      final zeros = File('${dir.path}/zeros.bin');
      await zeros.writeAsBytes(Uint8List(kMovieHashChunk));
      expect((await hashLocalFile(zeros.path))!.hash, '0000000000010000');

      final tiny = File('${dir.path}/tiny.bin');
      await tiny.writeAsBytes(Uint8List(1000));
      expect(await hashLocalFile(tiny.path), isNull);
      expect(await hashLocalFile('${dir.path}/missing.bin'), isNull);
    } finally {
      await dir.delete(recursive: true);
    }
  });
}
