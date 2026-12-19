import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'playback_extras.dart';
import 'playback_policy.dart';
import 'safe_playback.dart';

/// A mark on the seek bar: a chapter start or a bookmark.
class SeekMarker {
  const SeekMarker(this.at, this.color, {this.tall = false});
  final Duration at;
  final Color color;
  final bool tall;
}

/// What the seek bar marks. Passed through a [ValueListenable] because the
/// player controls keep the bar they were first given: new chapters,
/// bookmarks or an A-B range must reach the existing bar.
class SeekBarData {
  const SeekBarData({this.markers = const [], this.loop = const AbLoop(), this.chapters = const [], this.sleepOn = false});
  final List<SeekMarker> markers;
  final AbLoop loop;
  final List<Chapter> chapters;
  final bool sleepOn;
}

/// Live seek preview: a second, muted player showing the frame at the
/// position under the finger or pointer. Opened on first use for a video and
/// closed with [close]. Only for files on the device, never network streams.
class SeekPreview {
  Player? _player;
  VideoController? _controller;
  String? _uri;
  Timer? _timer;
  Duration? _wanted;
  bool _opening = false;

  static bool supports(String uri) => isLocalMedia(uri);

  VideoController? get controller => _controller;

  /// Shows the frame at [at] of [uri]; seeks are throttled to keep scrubbing smooth.
  Future<void> request(String uri, Duration at) async {
    if (!supports(uri)) return;
    _wanted = at;
    if (_uri != uri) {
      if (_opening) return;
      _opening = true;
      try {
        final closesBefore = _closes;
        await close();
        // Closed again from outside (the screen or the video closed) while
        // the old preview shut down: do not start a new engine now.
        if (_closes != closesBefore + 1) return;
        final player = Player(configuration: const PlayerConfiguration(bufferSize: 4 * 1024 * 1024, libass: false));
        _player = player;
        final controller = VideoController(
          player,
          configuration: const VideoControllerConfiguration(width: 320, height: 180, enableHardwareAcceleration: true),
        );
        final native = player.platform;
        if (native is! NativePlayer) throw StateError('Safe previews need the native media engine.');
        await applyPlaybackSafety(native);
        // Keyframe seeks, no sound, no subtitles: fast and cheap.
        await native.setProperty('hr-seek', 'no');
        await native.setProperty('aid', 'no');
        await native.setProperty('sid', 'no');
        await player.setVolume(0);
        await loadApprovedQueue(native, [Media(uri)], 0, play: false);
        if (_player != player) return;
        _controller = controller;
        _uri = uri;
      } catch (_) {
        await close();
        return;
      } finally {
        _opening = false;
      }
    }
    _timer ??= Timer(const Duration(milliseconds: 90), () {
      _timer = null;
      final target = _wanted;
      if (target != null) _player?.seek(target);
    });
  }

  int _closes = 0;

  Future<void> close() async {
    _closes++;
    _timer?.cancel();
    _timer = null;
    final player = _player;
    _player = null;
    _controller = null;
    _uri = null;
    await player?.dispose();
  }
}

/// Seek bar with chapter and bookmark marks, the A-B repeat range, and a
/// preview of the frame under the finger (drag) or pointer (hover).
class FlexSeekBar extends StatefulWidget {
  const FlexSeekBar({
    super.key,
    required this.player,
    required this.accent,
    required this.data,
    this.preview,
    this.currentUri,
  });

  final Player player;
  final Color accent;
  final ValueListenable<SeekBarData> data;
  final SeekPreview? preview;
  final String? Function()? currentUri;

  @override
  State<FlexSeekBar> createState() => _FlexSeekBarState();
}

class _FlexSeekBarState extends State<FlexSeekBar> {
  final OverlayPortalController _portal = OverlayPortalController();
  final LayerLink _link = LayerLink();
  double? _dragFraction; // while dragging
  double? _hoverFraction; // while the pointer is over the bar
  DateTime _lastLiveSeek = DateTime.fromMillisecondsSinceEpoch(0);

  double? get _activeFraction => _dragFraction ?? _hoverFraction;

  Duration get _duration => widget.player.state.duration;

  void _preview(double fraction) {
    final d = _duration;
    final uri = widget.currentUri?.call();
    if (d <= Duration.zero) return;
    if (uri != null) widget.preview?.request(uri, d * fraction);
    if (!_portal.isShowing) _portal.show();
  }

  void _endPreview() {
    if (_portal.isShowing && _dragFraction == null && _hoverFraction == null) _portal.hide();
  }

  double _fractionAt(Offset local, double width) => width <= 0 ? 0 : (local.dx / width).clamp(0.0, 1.0);

  void _seekTo(double fraction) {
    final d = _duration;
    if (d > Duration.zero) widget.player.seek(d * fraction);
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<SeekBarData>(
      valueListenable: widget.data,
      builder: (context, data, _) => _build(context, data),
    );
  }

  Widget _build(BuildContext context, SeekBarData data) {
    return LayoutBuilder(builder: (context, box) {
      final width = box.maxWidth;
      return OverlayPortal(
        controller: _portal,
        overlayChildBuilder: (_) => _PreviewBubble(
          link: _link,
          fraction: _activeFraction ?? 0,
          barWidth: width,
          duration: _duration,
          chapters: data.chapters,
          controller: widget.preview?.controller,
          accent: widget.accent,
        ),
        child: CompositedTransformTarget(
          link: _link,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            onHover: (e) {
              setState(() => _hoverFraction = _fractionAt(e.localPosition, width));
              _preview(_hoverFraction!);
            },
            onExit: (_) {
              setState(() => _hoverFraction = null);
              _endPreview();
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (e) => _seekTo(_fractionAt(e.localPosition, width)),
              onHorizontalDragStart: (e) {
                setState(() => _dragFraction = _fractionAt(e.localPosition, width));
                _preview(_dragFraction!);
              },
              onHorizontalDragUpdate: (e) {
                setState(() => _dragFraction = _fractionAt(e.localPosition, width));
                _preview(_dragFraction!);
                // Follow the finger in the main video too, at most 4 times a second.
                final now = DateTime.now();
                if (now.difference(_lastLiveSeek) > const Duration(milliseconds: 250)) {
                  _lastLiveSeek = now;
                  _seekTo(_dragFraction!);
                }
              },
              onHorizontalDragEnd: (_) {
                final f = _dragFraction;
                setState(() => _dragFraction = null);
                if (f != null) _seekTo(f);
                _endPreview();
              },
              onHorizontalDragCancel: () {
                setState(() => _dragFraction = null);
                _endPreview();
              },
              child: SizedBox(
                height: 28,
                width: width,
                child: StreamBuilder<Duration>(
                  stream: widget.player.stream.position,
                  initialData: widget.player.state.position,
                  builder: (context, snap) {
                    final d = _duration;
                    final position = snap.data ?? Duration.zero;
                    double frac(Duration x) => d <= Duration.zero ? 0 : (x.inMilliseconds / d.inMilliseconds).clamp(0.0, 1.0);
                    return CustomPaint(
                      painter: _BarPainter(
                        played: _dragFraction ?? frac(position),
                        buffered: frac(widget.player.state.buffer),
                        hover: _hoverFraction,
                        markers: [for (final m in data.markers) (frac(m.at), m.color, m.tall)],
                        loopA: data.loop.a == null ? null : frac(data.loop.a!),
                        loopB: data.loop.b == null ? null : frac(data.loop.b!),
                        accent: widget.accent,
                        active: _activeFraction != null,
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );
    });
  }
}

class _BarPainter extends CustomPainter {
  _BarPainter({
    required this.played,
    required this.buffered,
    required this.hover,
    required this.markers,
    required this.loopA,
    required this.loopB,
    required this.accent,
    required this.active,
  });

  final double played, buffered;
  final double? hover, loopA, loopB;
  final List<(double, Color, bool)> markers;
  final Color accent;
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    final h = active ? 6.0 : 4.0;
    final y = size.height / 2;
    RRect bar(double from, double to) =>
        RRect.fromLTRBR(size.width * from, y - h / 2, size.width * to, y + h / 2, Radius.circular(h / 2));
    canvas.drawRRect(bar(0, 1), Paint()..color = Colors.white24);
    canvas.drawRRect(bar(0, buffered), Paint()..color = Colors.white38);
    if (loopA != null) {
      final to = loopB ?? (loopA! + 0.004).clamp(0.0, 1.0);
      canvas.drawRRect(
          RRect.fromLTRBR(size.width * loopA!, y - 9, size.width * to, y + 9, const Radius.circular(4)),
          Paint()..color = const Color(0xFF4FC3F7).withValues(alpha: 0.35));
    }
    final playedRect = bar(0, played);
    if (playedRect.width > 0) {
      // Warm gradient along the played part, ending in a hotter tone.
      canvas.drawRRect(
        playedRect,
        Paint()
          ..shader = LinearGradient(colors: [accent, Color.lerp(accent, const Color(0xFFFF4D2E), 0.6)!])
              .createShader(playedRect.outerRect),
      );
    }
    for (final (at, color, tall) in markers) {
      final x = size.width * at;
      final mh = tall ? 8.0 : h / 2 + 3;
      canvas.drawRect(Rect.fromLTRB(x - 1, y - mh, x + 1, y + mh), Paint()..color = color);
    }
    if (hover != null) {
      canvas.drawRect(Rect.fromLTRB(size.width * hover! - 1, y - h, size.width * hover! + 1, y + h), Paint()..color = Colors.white);
    }
    final knob = Offset(size.width * played, y);
    final r = active ? 8.0 : 6.5;
    canvas.drawCircle(knob, r + 6, Paint()..color = accent.withValues(alpha: active ? 0.25 : 0.0));
    canvas.drawCircle(knob.translate(0, 1), r, Paint()..color = const Color(0x66000000)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3));
    canvas.drawCircle(knob, r, Paint()..color = Colors.white);
    canvas.drawCircle(knob, r - 2.5, Paint()..color = accent);
  }

  @override
  bool shouldRepaint(_BarPainter old) =>
      old.played != played ||
      old.buffered != buffered ||
      old.hover != hover ||
      old.loopA != loopA ||
      old.loopB != loopB ||
      old.active != active ||
      old.markers.length != markers.length;
}

class _PreviewBubble extends StatelessWidget {
  const _PreviewBubble({
    required this.link,
    required this.fraction,
    required this.barWidth,
    required this.duration,
    required this.chapters,
    required this.controller,
    required this.accent,
  });

  final LayerLink link;
  final double fraction, barWidth;
  final Duration duration;
  final List<Chapter> chapters;
  final VideoController? controller;
  final Color accent;

  static const double width = 192, height = 108;

  String _fmt(Duration d) {
    final h = d.inHours, m = d.inMinutes.remainder(60), s = d.inSeconds.remainder(60);
    String two(int v) => v.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
  }

  @override
  Widget build(BuildContext context) {
    final at = duration * fraction;
    final chapter = chapterAt(chapters, at);
    final left = (barWidth * fraction - width / 2).clamp(0.0, (barWidth - width).clamp(0.0, double.infinity));
    return CompositedTransformFollower(
      link: link,
      showWhenUnlinked: false,
      offset: Offset(left, -height - 44),
      child: Align(
        alignment: Alignment.topLeft,
        child: IgnorePointer(
          child: Container(
            width: width,
            decoration: BoxDecoration(
              color: Colors.black,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white24),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (controller != null)
                SizedBox(
                  width: width,
                  height: height,
                  child: Video(controller: controller!, controls: NoVideoControls, fill: Colors.black),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                child: Text(
                  chapter >= 0 && chapters[chapter].title.isNotEmpty ? '${_fmt(at)}  ·  ${chapters[chapter].title}' : _fmt(at),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: accent, fontSize: 12, fontWeight: FontWeight.w600, decoration: TextDecoration.none),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
