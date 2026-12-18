import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:media_kit/ffi/ffi.dart';
import 'package:media_kit/generated/libmpv/bindings.dart' as mpv;
import 'package:media_kit/media_kit.dart';
// ignore: implementation_imports
import 'package:media_kit/src/player/native/core/native_library.dart';

/// A full-resolution PNG of the current video frame.
class FrameShot {
  const FrameShot(this.png, this.width, this.height);
  final Uint8List png;
  final int width;
  final int height;
}

/// Grabs the current frame from libmpv at the video's own resolution
/// (for example 3840×2160 for a 4K file, not the size of the window) and
/// encodes it as a lossless PNG with the engine's native encoder.
///
/// With [subtitles] the frame includes subtitles rendered by libass, exactly
/// as they appear in the player. Returns null when there is no video frame
/// (nothing loaded, or an audio-only file).
///
/// mpv hands over the frame before display rotation, so a rotated video
/// (phone videos shot upright, or the Rotation setting) is turned here to
/// match what is on screen.
Future<FrameShot?> grabFrame(Player player, {bool subtitles = true}) async {
  final rotation = await displayRotation(player);
  final handle = await player.handle;
  final raw = await compute(_grabRaw, _GrabRequest(handle, NativeLibrary.path, subtitles));
  if (raw == null) return null;
  var image = await _decode(raw);
  try {
    if (rotation != 0) {
      final turned = await rotateImageClockwise(image, rotation);
      image.dispose();
      image = turned;
    }
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) return null;
    return FrameShot(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes), image.width, image.height);
  } finally {
    image.dispose();
  }
}

/// Clockwise rotation (0, 90, 180 or 270) mpv applies when showing the
/// current video: the file's rotation tag plus the Rotation setting.
Future<int> displayRotation(Player player) async {
  final native = player.platform;
  if (native is! NativePlayer) return 0;
  try {
    final value = int.tryParse(await native.getProperty('video-out-params/rotate')) ?? 0;
    return ((value % 360) + 360) % 360 ~/ 90 * 90;
  } catch (_) {
    return 0;
  }
}

/// Turns [image] clockwise by [degrees] (90, 180 or 270) into a new image.
@visibleForTesting
Future<ui.Image> rotateImageClockwise(ui.Image image, int degrees) async {
  final w = image.width.toDouble(), h = image.height.toDouble();
  final quarter = degrees == 90 || degrees == 270;
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  switch (degrees) {
    case 90:
      canvas.translate(h, 0);
    case 180:
      canvas.translate(w, h);
    case 270:
      canvas.translate(0, w);
  }
  canvas.rotate(degrees * math.pi / 180);
  canvas.drawImage(image, ui.Offset.zero, ui.Paint()..filterQuality = ui.FilterQuality.none);
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(quarter ? image.height : image.width, quarter ? image.width : image.height);
  } finally {
    picture.dispose();
  }
}

/// Width and height stored in a PNG's IHDR chunk, or null if [png] is not a PNG.
(int, int)? pngSize(Uint8List png) {
  final info = parsePngHeader(png);
  return info == null ? null : (info.width, info.height);
}

/// What a PNG's header says about the image.
class PngInfo {
  const PngInfo(this.width, this.height, this.bitDepth, this.colorType);
  final int width;
  final int height;

  /// Bits per channel: 8 for ordinary screenshots, 16 for high-bit-depth ones.
  final int bitDepth;
  final int colorType;
}

const List<int> _pngSignature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

/// Checks the PNG signature and the IHDR chunk at the start of [head]
/// (at least 33 bytes). Null when it is not a well-formed PNG header.
PngInfo? parsePngHeader(List<int> head) {
  if (head.length < 33) return null;
  for (var i = 0; i < 8; i++) {
    if (head[i] != _pngSignature[i]) return null;
  }
  int u32(int at) => (head[at] << 24) | (head[at + 1] << 16) | (head[at + 2] << 8) | head[at + 3];
  // IHDR: length 13, type "IHDR".
  if (u32(8) != 13 || head[12] != 0x49 || head[13] != 0x48 || head[14] != 0x44 || head[15] != 0x52) return null;
  final width = u32(16), height = u32(20), depth = head[24], color = head[25];
  if (width <= 0 || height <= 0 || width > 65535 || height > 65535) return null;
  const depths = {0: [1, 2, 4, 8, 16], 2: [8, 16], 3: [1, 2, 4, 8], 4: [8, 16], 6: [8, 16]};
  if (!(depths[color]?.contains(depth) ?? false)) return null;
  return PngInfo(width, height, depth, color);
}

/// Validates a PNG file on disk: header (see [parsePngHeader]) and a final
/// IEND chunk, so a truncated write is caught.
Future<PngInfo?> validatePngFile(String path) async {
  RandomAccessFile? raf;
  try {
    raf = await File(path).open();
    final length = await raf.length();
    if (length < 57) return null;
    final head = await raf.read(33);
    await raf.setPosition(length - 12);
    final tail = await raf.read(12);
    const iend = [0, 0, 0, 0, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82];
    for (var i = 0; i < 12; i++) {
      if (tail[i] != iend[i]) return null;
    }
    return parsePngHeader(head);
  } catch (_) {
    return null;
  } finally {
    await raf?.close();
  }
}

final Expando<bool> _nativeOptionsSet = Expando<bool>();
final Expando<bool> _nativeUnsupported = Expando<bool>();

/// Call when [captureFrameToFile] failed but [grabFrame] then got the same
/// frame: the engine has no PNG encoder (the macOS media_kit build), so later
/// captures skip the native attempt.
void markNativeCaptureUnsupported(Player player) => _nativeUnsupported[player] = true;

/// Has libmpv write the current frame straight to [path] (which must end in
/// `.png`) with its own PNG encoder: the video's own resolution and, for
/// 10-bit or HDR sources, 16 bits per channel with the colour space tagged.
/// No pixel buffer passes through Dart. Returns the checked PNG header, or
/// null (and no file) when there is no frame or the result is not a valid PNG.
/// https://mpv.io/manual/stable/#command-interface-screenshot-to-file
Future<PngInfo?> captureFrameToFile(Player player, String path, {bool subtitles = true}) async {
  final native = player.platform;
  if (native is! NativePlayer || _nativeUnsupported[player] == true) return null;
  if (_nativeOptionsSet[player] != true) {
    await native.setProperty('screenshot-high-bit-depth', 'yes');
    await native.setProperty('screenshot-tag-colorspace', 'yes');
    // Level 4 instead of mpv's 7: about as small, and much quicker for 4K and 8K.
    await native.setProperty('screenshot-png-compression', '4');
    _nativeOptionsSet[player] = true;
  }
  final handle = await player.handle;
  final ok = await compute(_screenshotToFile, _FileRequest(handle, NativeLibrary.path, path, subtitles));
  final info = ok ? await validatePngFile(path) : null;
  if (info == null) {
    try {
      await File(path).delete();
    } catch (_) {}
  }
  return info;
}

class _FileRequest {
  const _FileRequest(this.handle, this.library, this.path, this.subtitles);
  final int handle;
  final String library;
  final String path;
  final bool subtitles;
}

/// Runs `screenshot-to-file` on a background isolate (mpv is thread safe).
bool _screenshotToFile(_FileRequest request) {
  final lib = mpv.MPV(DynamicLibrary.open(request.library));
  final ctx = Pointer<mpv.mpv_handle>.fromAddress(request.handle);
  final args = ['screenshot-to-file', request.path, request.subtitles ? 'subtitles' : 'video'];
  final strings = args.map((a) => a.toNativeUtf8()).toList();
  final argv = calloc<Pointer<Utf8>>(args.length + 1);
  try {
    for (var i = 0; i < strings.length; i++) {
      argv[i] = strings[i];
    }
    argv[args.length] = nullptr;
    return lib.mpv_command(ctx, argv.cast()) >= 0;
  } finally {
    for (final s in strings) {
      calloc.free(s);
    }
    calloc.free(argv);
  }
}

Future<ui.Image> _decode(_RawFrame raw) {
  final done = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    raw.bgra,
    raw.width,
    raw.height,
    ui.PixelFormat.bgra8888,
    done.complete,
    rowBytes: raw.stride,
  );
  return done.future;
}

class _GrabRequest {
  const _GrabRequest(this.handle, this.library, this.subtitles);
  final int handle;
  final String library;
  final bool subtitles;
}

class _RawFrame {
  const _RawFrame(this.width, this.height, this.stride, this.bgra);
  final int width;
  final int height;
  final int stride;
  final Uint8List bgra;
}

/// Runs `screenshot-raw` on a background isolate. libmpv is thread safe.
/// https://mpv.io/manual/stable/#command-interface-screenshot-raw
_RawFrame? _grabRaw(_GrabRequest request) {
  final lib = mpv.MPV(DynamicLibrary.open(request.library));
  final ctx = Pointer<mpv.mpv_handle>.fromAddress(request.handle);
  final args = ['screenshot-raw', request.subtitles ? 'subtitles' : 'video'];
  final strings = args.map((a) => a.toNativeUtf8()).toList();
  // mpv_command_ret takes a NULL-terminated argument array.
  final argv = calloc<Pointer<Utf8>>(args.length + 1);
  final result = calloc<mpv.mpv_node>();
  try {
    for (var i = 0; i < strings.length; i++) {
      argv[i] = strings[i];
    }
    argv[args.length] = nullptr;
    if (lib.mpv_command_ret(ctx, argv.cast(), result) < 0) return null;
    if (result.ref.format != mpv.mpv_format.MPV_FORMAT_NODE_MAP) return null;
    int? w, h, stride;
    Uint8List? bytes;
    final map = result.ref.u.list.ref;
    for (var i = 0; i < map.num; i++) {
      final key = map.keys[i].cast<Utf8>().toDartString();
      final value = map.values[i];
      if (value.format == mpv.mpv_format.MPV_FORMAT_INT64) {
        if (key == 'w') w = value.u.int64;
        if (key == 'h') h = value.u.int64;
        if (key == 'stride') stride = value.u.int64;
      } else if (value.format == mpv.mpv_format.MPV_FORMAT_BYTE_ARRAY && key == 'data') {
        final ba = value.u.ba.ref;
        // Copy out of mpv's buffer before it is freed below.
        bytes = Uint8List.fromList(ba.data.cast<Uint8>().asTypedList(ba.size));
      }
    }
    if (w == null || h == null || stride == null || bytes == null) return null;
    if (w <= 0 || h <= 0 || stride < w * 4 || bytes.length < stride * (h - 1) + w * 4) return null;
    if (bytes.length < stride * h) {
      // The last row may come without its padding; the decoder wants full rows.
      bytes = Uint8List(stride * h)..setRange(0, bytes.length, bytes);
    }
    // mpv returns "bgr0": the fourth byte is padding, not alpha. Make every
    // pixel opaque so the PNG is not transparent.
    for (var i = 3; i < bytes.length; i += 4) {
      bytes[i] = 0xFF;
    }
    return _RawFrame(w, h, stride, bytes);
  } finally {
    lib.mpv_free_node_contents(result);
    for (final s in strings) {
      calloc.free(s);
    }
    calloc.free(argv);
    calloc.free(result);
  }
}
