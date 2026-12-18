// Settings and small playback features that do not depend on the UI:
// remembered preferences, equalizer, subtitle style, bookmarks, A-B repeat,
// chapters and the sleep timer. Kept free of widgets so they can be tested.
import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

// ------------------------------------------------------------------ equalizer

/// Centre frequencies of the five equalizer bands, in Hz.
const List<int> kEqBands = [60, 230, 910, 3600, 14000];

/// Band gains in dB, from bass to treble.
const Map<String, List<double>> kEqPresets = {
  'Flat': [0, 0, 0, 0, 0],
  'Bass boost': [6, 4, 0, 0, 0],
  'Clear voice': [-3, -1, 3, 4, 1],
  'Treble boost': [0, 0, 0, 3, 6],
  'Cinema': [4, 2, -1, 2, 3],
  'Quiet night': [-6, -3, 2, 2, -1],
};

/// The mpv `af` value for [gains] (dB per band), or an empty string when flat.
/// Uses only FFmpeg's `equalizer` filter, the one audio filter both bundled
/// engines include (the macOS build has no `volume` filter). Headroom against
/// clipping comes from lowering every band by half the largest boost, which
/// keeps the shape of the curve.
String equalizerFilter(List<double> gains) {
  if (gains.length != kEqBands.length || gains.every((g) => g.abs() < 0.05)) return '';
  String num(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);
  final boost = gains.fold<double>(0, (m, g) => g > m ? g : m);
  final shift = boost / 2;
  final parts = <String>[
    for (var i = 0; i < gains.length; i++)
      if ((gains[i] - shift).abs() >= 0.05)
        'equalizer=f=${kEqBands[i]}:t=o:w=${i == 0 || i == 4 ? 2 : 1.5}:g=${num(gains[i] - shift)}',
  ];
  return 'lavfi=[${parts.join(',')}]';
}

// ------------------------------------------------------------- subtitle style

/// How text subtitles look. Applied to libass on the Mac and to the Flutter
/// subtitle view on Android.
class SubtitleStyle {
  const SubtitleStyle({this.scale = 1.0, this.color = 0xFFFFFFFF, this.background = false, this.lift = 0});

  /// Size multiplier, 0.5–2.5.
  final double scale;

  /// Text colour as 0xAARRGGBB.
  final int color;

  /// A dark box behind the text instead of an outline.
  final bool background;

  /// How far above the bottom, in percent of the picture height (0–40).
  final int lift;

  static const List<int> colors = [0xFFFFFFFF, 0xFFFFEB3B, 0xFF80DEEA, 0xFFB9F6CA];

  SubtitleStyle copyWith({double? scale, int? color, bool? background, int? lift}) => SubtitleStyle(
        scale: (scale ?? this.scale).clamp(0.5, 2.5).toDouble(),
        color: color ?? this.color,
        background: background ?? this.background,
        lift: (lift ?? this.lift).clamp(0, 40),
      );

  Map<String, Object> toJson() => {'scale': scale, 'color': color, 'background': background, 'lift': lift};

  static SubtitleStyle fromJson(Object? json) {
    if (json is! Map) return const SubtitleStyle();
    return const SubtitleStyle().copyWith(
      scale: (json['scale'] as num?)?.toDouble(),
      color: (json['color'] as num?)?.toInt(),
      background: json['background'] as bool?,
      lift: (json['lift'] as num?)?.toInt(),
    );
  }

  /// mpv/libass options. A non-transparent `sub-back-color` makes mpv draw
  /// a box behind text subtitles (mpv 0.36 has no border-style option);
  /// `sub-shadow-offset` is the box padding. Styled ASS files keep their own
  /// look; only size and position change for them.
  Map<String, String> mpvProperties() {
    String hex(int argb) => '#${argb.toRadixString(16).padLeft(8, '0').toUpperCase()}';
    return {
      'sub-scale': scale.toStringAsFixed(2),
      'sub-color': hex(color),
      'sub-pos': '${100 - lift}',
      'sub-back-color': background ? '#99000000' : '#00000000',
      'sub-shadow-offset': background ? '4' : '0',
      'sub-border-size': background ? '0' : '3',
      'sub-ass-force-style': '',
    };
  }

  @override
  bool operator ==(Object other) =>
      other is SubtitleStyle && other.scale == scale && other.color == color && other.background == background && other.lift == lift;

  @override
  int get hashCode => Object.hash(scale, color, background, lift);
}

// -------------------------------------------------------------------- settings

/// Choices that stay the same from one video and one launch to the next.
class PlayerSettings {
  PlayerSettings(this._prefs);
  final SharedPreferences? _prefs;

  bool get hardwareDecoding => _prefs?.getBool('set:hwdec') ?? true;
  set hardwareDecoding(bool v) => _prefs?.setBool('set:hwdec', v);

  bool get deinterlace => _prefs?.getBool('set:deinterlace') ?? false;
  set deinterlace(bool v) => _prefs?.setBool('set:deinterlace', v);

  /// Name of a preset in [kEqPresets], or 'Custom'.
  String get eqPreset => _prefs?.getString('set:eqPreset') ?? 'Flat';
  List<double> get eqGains {
    final stored = _prefs?.getStringList('set:eqGains');
    final gains = stored?.map((s) => double.tryParse(s) ?? 0).toList();
    if (gains == null || gains.length != kEqBands.length) return List.of(kEqPresets['Flat']!);
    return gains;
  }

  void setEqualizer(String preset, List<double> gains) {
    _prefs?.setString('set:eqPreset', preset);
    _prefs?.setStringList('set:eqGains', [for (final g in gains) g.toString()]);
  }

  SubtitleStyle get subtitleStyle {
    final raw = _prefs?.getString('set:subStyle');
    if (raw == null) return const SubtitleStyle();
    try {
      return SubtitleStyle.fromJson(jsonDecode(raw));
    } catch (_) {
      return const SubtitleStyle();
    }
  }

  set subtitleStyle(SubtitleStyle v) => _prefs?.setString('set:subStyle', jsonEncode(v.toJson()));

  /// Android: keep playing sound when the app is in the background.
  bool get backgroundPlay => _prefs?.getBool('set:backgroundPlay') ?? false;
  set backgroundPlay(bool v) => _prefs?.setBool('set:backgroundPlay', v);

  /// Android: shrink to picture-in-picture when leaving the app while a video plays.
  bool get autoPip => _prefs?.getBool('set:autoPip') ?? true;
  set autoPip(bool v) => _prefs?.setBool('set:autoPip', v);

  /// Android screen orientation while playing: auto, landscape, portrait or video.
  String get orientation => _prefs?.getString('set:orientation') ?? 'auto';
  set orientation(String v) => _prefs?.setString('set:orientation', v);

  /// Mac: keep the window above other windows.
  bool get keepOnTop => _prefs?.getBool('set:keepOnTop') ?? false;
  set keepOnTop(bool v) => _prefs?.setBool('set:keepOnTop', v);
}

// -------------------------------------------------------------------- bookmarks

class Bookmark {
  const Bookmark(this.position, this.label);
  final Duration position;
  final String label;

  Map<String, Object> toJson() => {'ms': position.inMilliseconds, 'label': label};
}

/// [list] with [added] inserted in time order. A bookmark within a second of
/// an existing one replaces it. At most 200 are kept.
List<Bookmark> addBookmark(List<Bookmark> list, Bookmark added) {
  final out = [
    for (final b in list)
      if ((b.position - added.position).abs() >= const Duration(seconds: 1)) b,
    added,
  ]..sort((a, b) => a.position.compareTo(b.position));
  return out.length > 200 ? out.sublist(out.length - 200) : out;
}

/// Saved bookmarks per video, keyed like the resume position.
class BookmarkStore {
  BookmarkStore(this._prefs);
  final SharedPreferences? _prefs;

  String _key(String media) => 'bookmarks:$media';

  List<Bookmark> load(String media) {
    final raw = _prefs?.getString(_key(media));
    if (raw == null) return const [];
    try {
      final list = jsonDecode(raw) as List;
      return [
        for (final e in list)
          if (e is Map && e['ms'] is num) Bookmark(Duration(milliseconds: (e['ms'] as num).toInt()), '${e['label'] ?? ''}'),
      ]..sort((a, b) => a.position.compareTo(b.position));
    } catch (_) {
      return const [];
    }
  }

  Future<List<Bookmark>> add(String media, Bookmark bookmark) async {
    final list = addBookmark(load(media), bookmark);
    await _save(media, list);
    return list;
  }

  Future<List<Bookmark>> remove(String media, Duration position) async {
    final list = [for (final b in load(media)) if (b.position != position) b];
    await _save(media, list);
    return list;
  }

  Future<void> _save(String media, List<Bookmark> list) async {
    if (list.isEmpty) {
      await _prefs?.remove(_key(media));
    } else {
      await _prefs?.setString(_key(media), jsonEncode([for (final b in list) b.toJson()]));
    }
  }
}

// -------------------------------------------------------------------- A-B loop

/// A-B repeat: the first press marks A, the second marks B and starts the
/// loop, the third clears it.
class AbLoop {
  const AbLoop([this.a, this.b]);
  final Duration? a;
  final Duration? b;

  bool get active => a != null && b != null;

  /// The state after pressing the A-B button at [position]. A second press
  /// at or before A moves A instead of making an empty loop.
  AbLoop next(Duration position) {
    if (a == null) return AbLoop(position);
    if (b == null) {
      if (position <= a! + const Duration(milliseconds: 200)) return AbLoop(position);
      return AbLoop(a, position);
    }
    return const AbLoop();
  }
}

// --------------------------------------------------------------------- chapters

class Chapter {
  const Chapter(this.start, this.title);
  final Duration start;
  final String title;
}

/// Index of the chapter playing at [position] (the last one starting at or
/// before it), or -1 before the first chapter or without chapters.
int chapterAt(List<Chapter> chapters, Duration position) {
  var index = -1;
  for (var i = 0; i < chapters.length; i++) {
    if (chapters[i].start <= position + const Duration(milliseconds: 50)) index = i;
  }
  return index;
}

// ------------------------------------------------------------------ sleep timer

/// Pauses playback after a set time, or at the end of the current video.
class SleepTimer {
  SleepTimer({required this.onExpire, DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final void Function() onExpire;
  final DateTime Function() _clock;
  Timer? _timer;
  DateTime? _deadline;
  bool _endOfVideo = false;

  static const List<int> minuteChoices = [15, 30, 45, 60, 90];

  bool get active => _timer != null || _endOfVideo;
  bool get endOfVideo => _endOfVideo;

  Duration? get remaining {
    final d = _deadline;
    if (d == null) return null;
    final left = d.difference(_clock());
    return left.isNegative ? Duration.zero : left;
  }

  void start(Duration after) {
    cancel();
    _deadline = _clock().add(after);
    _timer = Timer(after, _fire);
  }

  /// Pause when the video that is playing ends (see [checkEnd]).
  void startEndOfVideo() {
    cancel();
    _endOfVideo = true;
  }

  /// Call with the playback position; fires when an end-of-video timer is on
  /// and the video is within half a second of its end.
  void checkEnd(Duration position, Duration duration) {
    if (_endOfVideo && duration > Duration.zero && duration - position <= const Duration(milliseconds: 500)) _fire();
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
    _deadline = null;
    _endOfVideo = false;
  }

  void _fire() {
    cancel();
    onExpire();
  }
}

/// "12:05" style countdown for the sleep timer label.
String formatCountdown(Duration d) {
  final m = d.inMinutes, s = d.inSeconds.remainder(60);
  return '$m:${s.toString().padLeft(2, '0')}';
}
