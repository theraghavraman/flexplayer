// Dolby Vision profile 5 stores colour in its own format, without an HDR10
// version to fall back on. The engine reads it as ordinary video and shows it
// green or purple, so the Mac player adds assets/shaders/dolby_vision_p5.glsl
// for those files. Other profiles (7, 8) play as HDR10, HLG or SDR.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

const dolbyVisionShaderAsset = 'assets/shaders/dolby_vision_p5.glsl';

/// Tells the engine what the shader's result is.
const dolbyVisionFormat = 'format:colormatrix=bt.2020-ncl:colorlevels=full:primaries=bt.2020:gamma=pq';

/// The profile in the first Dolby Vision configuration record (`dvcC` or
/// `dvvC`) in [bytes], from an MP4/MOV or Matroska header; null when none.
int? dolbyVisionProfile(Uint8List bytes) {
  for (var i = 0; i + 8 < bytes.length; i++) {
    if (bytes[i] != 0x64 || bytes[i + 1] != 0x76 || bytes[i + 3] != 0x43) continue;
    if (bytes[i + 2] != 0x63 && bytes[i + 2] != 0x76) continue;
    // MP4: the record follows at once. Matroska: after a BlockAddIDExtraData
    // header (41 ED and a one-byte size, up to a few bytes further on).
    var at = i + 4;
    if (bytes[at] != 1) {
      final end = math.min(at + 12, bytes.length - 2);
      while (at < end && !(bytes[at] == 0x41 && bytes[at + 1] == 0xED)) {
        at++;
      }
      if (at >= end) continue;
      at += 3;
    }
    // Version 1.x, then 7 bits of profile.
    if (at + 2 >= bytes.length || bytes[at] != 1) continue;
    final profile = bytes[at + 2] >> 1;
    if (profile >= 4 && profile <= 10) return profile;
  }
  return null;
}

/// Reads only the header of a local file: the `moov` box of an MP4 wherever it
/// is, or the start of anything else.
Future<int?> readDolbyVisionProfile(String path) async {
  RandomAccessFile? file;
  try {
    file = await File(path).open();
    final length = await file.length();
    var at = 0;
    for (var boxes = 0; boxes < 64 && at + 16 <= length; boxes++) {
      await file.setPosition(at);
      final head = ByteData.sublistView(await file.read(16));
      final type = String.fromCharCodes([for (var i = 4; i < 8; i++) head.getUint8(i)]);
      if (at == 0 && type != 'ftyp') break;
      var size = head.getUint32(0);
      if (size == 1) size = head.getUint64(8);
      if (size == 0) size = length - at;
      if (size < 8) return null;
      if (type == 'moov') {
        await file.setPosition(at);
        return dolbyVisionProfile(await file.read(math.min(size, 8 * 1024 * 1024)));
      }
      at += size;
    }
    if (at > 0) return null;
    await file.setPosition(0);
    return dolbyVisionProfile(await file.read(2 * 1024 * 1024));
  } catch (_) {
    return null;
  } finally {
    await file?.close();
  }
}
