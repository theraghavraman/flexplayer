// Smooth 2K, 4K and 8K playback: engine settings and the check that notices
// when a device cannot keep up. Measurements: qa/README_playback_benchmark.md.

/// Engine settings for the Mac, applied before the first video opens.
///
/// - The decoder works up to 12 frames (256 MB) ahead, so one heavy frame no
///   longer stalls 4K AV1, which Macs before the M3 decode on the processor.
///   Not used elsewhere: hardware decoders on Android and Windows own a small,
///   fixed number of frames and could stall when that many are held.
/// - Dithering hides colour bands in 10-bit video.
///
/// Sharper shrinking (`dscale` with `correct-downscaling`) was tried and left
/// out: up to 68% of an M2's graphics time instead of 4%, with no visible gain.
const macVideoTuning = {
  'vd-queue-enable': 'yes',
  'vd-queue-max-bytes': '268435456',
  'vd-queue-max-samples': '12',
  'dither-depth': '8',
  'dither': 'fruit',
};

/// Notices lasting stutter: more than 15% of the frames dropped in three
/// checks in a row. Speaks up once per video.
class SmoothnessMonitor {
  static const _limit = 0.15;
  static const _checks = 3;

  double? _lastDrops;
  int _strikes = 0;
  bool _reported = false;

  /// Call when another video starts.
  void reset() {
    _lastDrops = null;
    _strikes = 0;
    _reported = false;
  }

  /// Call after a pause, seek or speed change, when counts say nothing.
  void skip() {
    _lastDrops = null;
    _strikes = 0;
  }

  /// [drops] counts all frames dropped so far, [seconds] is the time since the
  /// last check. True when the viewer should be told.
  bool check({required double drops, required double seconds, required double fps}) {
    if (!drops.isFinite || drops < 0 || !seconds.isFinite || seconds <= 0 || !fps.isFinite || fps <= 0) {
      skip();
      return false;
    }
    final last = _lastDrops;
    _lastDrops = drops;
    if (last == null || drops < last) {
      _strikes = 0;
      return false;
    }
    if (_reported) return false;
    _strikes = (drops - last) / (fps * seconds) > _limit ? _strikes + 1 : 0;
    if (_strikes < _checks) return false;
    return _reported = true;
  }
}

/// What to tell the viewer about a video that keeps dropping frames.
String stutterMessage({required bool software, required bool hardwareAllowed, required String codec, required int height}) {
  final size = height >= 4000 ? '8K ' : height >= 2000 ? '4K ' : height >= 1400 ? '2K ' : '';
  final name = switch (codec.toLowerCase()) {
    'h264' => 'H.264 ',
    'hevc' => 'HEVC ',
    'av1' || 'libdav1d' => 'AV1 ',
    'vp9' => 'VP9 ',
    _ => '',
  };
  if (software && !hardwareAllowed) return 'This $size${name}video needs hardware decoding to play smoothly';
  if (software) return 'This device has no hardware decoder for this $size${name}video, so it may stutter';
  return 'This $size${name}video is too heavy for this device to play smoothly';
}
