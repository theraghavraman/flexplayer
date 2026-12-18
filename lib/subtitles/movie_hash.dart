import 'dart:io';
import 'dart:typed_data';

/// Size of each block the OpenSubtitles hash reads from the start and end of a file.
const int kMovieHashChunk = 65536;

/// A file's OpenSubtitles "moviehash" and size in bytes.
class MovieFingerprint {
  const MovieFingerprint(this.hash, this.size);

  final String hash;
  final int size;
}

/// The OpenSubtitles hash: the file size plus every 64-bit little-endian
/// word of the first and last 64 KiB, wrapping at 64 bits, as 16 hex digits.
String movieHashOf(int size, Uint8List head, Uint8List tail) {
  var hash = size;
  for (final block in [head, tail]) {
    final data = ByteData.sublistView(block);
    for (var i = 0; i + 8 <= data.lengthInBytes; i += 8) {
      // Native ints are 64-bit and wrap on overflow, which is what the hash wants.
      hash += data.getInt64(i, Endian.little);
    }
  }
  return hex64(hash);
}

/// [value]'s 64 bits as 16 lowercase hex digits, also for negative ints.
String hex64(int value) {
  final high = (value >>> 32) & 0xFFFFFFFF;
  final low = value & 0xFFFFFFFF;
  return high.toRadixString(16).padLeft(8, '0') + low.toRadixString(16).padLeft(8, '0');
}

/// Hashes a local file. Null for files under 64 KiB or that cannot be read.
Future<MovieFingerprint?> hashLocalFile(String path) async {
  RandomAccessFile? file;
  try {
    file = await File(path).open();
    final size = await file.length();
    if (size < kMovieHashChunk) return null;
    final head = await _readAt(file, 0);
    final tail = await _readAt(file, size - kMovieHashChunk);
    if (head == null || tail == null) return null;
    return MovieFingerprint(movieHashOf(size, head, tail), size);
  } catch (_) {
    return null;
  } finally {
    await file?.close();
  }
}

Future<Uint8List?> _readAt(RandomAccessFile file, int position) async {
  final buffer = Uint8List(kMovieHashChunk);
  await file.setPosition(position);
  var filled = 0;
  while (filled < kMovieHashChunk) {
    final n = await file.readInto(buffer, filled, kMovieHashChunk);
    if (n <= 0) return null;
    filled += n;
  }
  return buffer;
}
