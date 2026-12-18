// Pure policy functions shared by the player and regression tests.
import 'dart:io' show Platform;

Uri? networkMediaUri(String input, {bool allowHttp = false}) {
  final uri = _authorityUri(input);
  if (uri == null) return null;
  if (uri.scheme == 'http') return allowHttp ? uri : null;
  return const {'https', 'rtsp', 'rtmp', 'rtmps', 'ftp', 'srt', 'udp', 'rtp'}.contains(uri.scheme) ? uri : null;
}

bool isSupportedNetworkUrl(String input, {bool allowHttp = false}) =>
    networkMediaUri(input, allowHttp: allowHttp) != null;

Uri? webUri(String input, {bool allowHttp = false, bool allowCredentials = false}) {
  final uri = _authorityUri(input);
  if (uri == null || (!allowCredentials && uri.userInfo.isNotEmpty)) return null;
  return uri.scheme == 'https' || (allowHttp && uri.scheme == 'http') ? uri : null;
}

Uri? _authorityUri(String input) {
  final value = input.trim();
  if (RegExp(r'[\s\x00-\x1f\x7f\\]').hasMatch(value)) return null;
  final uri = Uri.tryParse(value);
  return uri != null && uri.hasAuthority && uri.host.isNotEmpty ? uri : null;
}

bool isLocalMedia(String input, {bool? windows}) {
  if (input.contains('\x00')) return false;
  if (input.startsWith('/')) return !input.startsWith('//');
  // Windows: "C:\Videos\film.mkv". Network shares (\\server\share) stay out,
  // like //server/share elsewhere.
  if (windows ?? Platform.isWindows) {
    if (RegExp(r'^[A-Za-z]:[\\/]').hasMatch(input)) return true;
  }
  final uri = Uri.tryParse(input);
  if (uri == null || uri.path.isEmpty) return false;
  return uri.scheme == 'content' && uri.host.isNotEmpty ||
      uri.scheme == 'file' && uri.host.isEmpty && uri.path.startsWith('/');
}

/// Give a clear message for recognized playlist extensions. The native
/// reference policy applies independently of file name or content type.
bool isExternalPlaylist(String input) {
  final path = (Uri.tryParse(input)?.path ?? input).toLowerCase();
  final dot = path.lastIndexOf('.');
  return dot >= 0 && const {'.m3u', '.m3u8', '.pls', '.mpd', '.asx', '.xspf'}.contains(path.substring(dot));
}

// Applied to both playback and seek preview before their first load. The
// backend does content-based detection even for files named .mp4.
const playbackSafetyOptions = {
  'access-references': 'no',
  'load-unsafe-playlists': 'no',
  'tls-verify': 'yes',
  'rtsp-transport': 'tcp',
};

bool shouldResume(int saved, int duration) =>
    duration >= 60 && saved > 10 && saved < duration - 15;

bool shouldClearResume(int position, int duration) =>
    duration >= 60 && position >= duration - 15;

/// File name for a screenshot, e.g. `FlexPlayer_My_Movie_01-02-03_20261217-180405.png`.
/// Only `[A-Za-z0-9_-]` before `.png`, which MainActivity.saveImage requires.
String screenshotFileName(String title, Duration position, DateTime now) {
  final stem = title.replaceAll(RegExp(r'\.[A-Za-z0-9]{1,5}$'), '');
  var safe = stem.replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_').replaceAll(RegExp(r'_+'), '_');
  safe = safe.replaceAll(RegExp(r'^[_-]+|[_-]+$'), '');
  if (safe.length > 48) safe = safe.substring(0, 48).replaceAll(RegExp(r'[_-]+$'), '');
  String two(int v) => v.toString().padLeft(2, '0');
  final at = '${two(position.inHours)}-${two(position.inMinutes.remainder(60))}-${two(position.inSeconds.remainder(60))}';
  final stamp = '${now.year}${two(now.month)}${two(now.day)}-${two(now.hour)}${two(now.minute)}${two(now.second)}';
  return ['FlexPlayer', if (safe.isNotEmpty) safe, at, stamp].join('_') + '.png';
}

/// [name], or `name_2.png`, `name_3.png`… when [exists] says it is taken, so
/// two captures in the same second never overwrite each other.
String uniqueScreenshotName(String name, bool Function(String candidate) exists) {
  if (!exists(name)) return name;
  final stem = name.endsWith('.png') ? name.substring(0, name.length - 4) : name;
  for (var i = 2; i < 10000; i++) {
    final candidate = '${stem}_$i.png';
    if (!exists(candidate)) return candidate;
  }
  throw StateError('No free screenshot name for $name');
}
