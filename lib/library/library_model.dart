// Videos on the device, grouped by folder. Pure Dart (no Flutter imports) so
// grouping, sorting, search and the labels shown in the library are unit tested.

/// One video file found by the library scan.
class VideoItem {
  const VideoItem({
    required this.uri,
    required this.name,
    required this.folderKey,
    required this.folderName,
    required this.folderPath,
    this.contentUri,
    this.mediaId,
    this.durationMs = 0,
    this.size = 0,
    this.modified = 0,
    this.added = 0,
    this.width = 0,
    this.height = 0,
    this.isAudio = false,
  });

  /// What the player opens: a file path when the file is directly readable,
  /// otherwise an Android content:// URI. Also the resume-position key.
  final String uri;

  /// File name with extension.
  final String name;
  final String folderKey;
  final String folderName;

  /// Absolute folder path, e.g. /storage/emulated/0/Movies/Telegram.
  final String folderPath;

  /// Android MediaStore content URI and row id, used for thumbnails.
  final String? contentUri;
  final int? mediaId;
  final int durationMs;
  final int size;

  /// Seconds since the epoch.
  final int modified;
  final int added;
  final int width;
  final int height;

  /// A music or other audio file (the library's Music view) rather than a video.
  final bool isAudio;

  String get title => stripExtension(name);

  Map<String, Object?> toJson() => {
        'u': uri,
        'n': name,
        'fk': folderKey,
        'fn': folderName,
        'fp': folderPath,
        if (contentUri != null) 'cu': contentUri,
        if (mediaId != null) 'id': mediaId,
        if (durationMs != 0) 'd': durationMs,
        if (size != 0) 's': size,
        if (modified != 0) 'm': modified,
        if (added != 0) 'a': added,
        if (width != 0) 'w': width,
        if (height != 0) 'h': height,
        if (isAudio) 'au': 1,
      };

  /// Reads [toJson] output; null for anything that is not a valid item.
  static VideoItem? fromJson(Object? json) {
    if (json is! Map || json['u'] is! String || json['n'] is! String) return null;
    return VideoItem(
      uri: json['u'] as String,
      name: json['n'] as String,
      folderKey: '${json['fk'] ?? ''}',
      folderName: '${json['fn'] ?? ''}',
      folderPath: '${json['fp'] ?? ''}',
      contentUri: json['cu'] as String?,
      mediaId: _int(json['id']),
      durationMs: _int(json['d']) ?? 0,
      size: _int(json['s']) ?? 0,
      modified: _int(json['m']) ?? 0,
      added: _int(json['a']) ?? 0,
      width: _int(json['w']) ?? 0,
      height: _int(json['h']) ?? 0,
      isAudio: json['au'] == 1,
    );
  }

  /// Builds an item from one entry of MainActivity.scanVideos.
  static VideoItem? fromAndroid(Map<dynamic, dynamic> m) {
    final contentUri = m['uri']?.toString();
    final path = m['path']?.toString();
    final playable = (path != null && path.isNotEmpty) ? path : contentUri;
    if (playable == null || playable.isEmpty) return null;
    final folderPath = m['folder']?.toString() ?? '';
    final bucket = m['bucket']?.toString();
    final name = m['name']?.toString() ?? lastSegment(playable);
    return VideoItem(
      uri: playable,
      contentUri: contentUri,
      mediaId: _int(m['id']),
      name: name,
      folderKey: m['bucketId']?.toString() ?? folderPath,
      folderName: (bucket != null && bucket.isNotEmpty) ? bucket : folderLabel(folderPath),
      folderPath: folderPath,
      durationMs: _int(m['duration']) ?? 0,
      size: _int(m['size']) ?? 0,
      modified: _int(m['modified']) ?? 0,
      added: _int(m['added']) ?? 0,
      width: _int(m['width']) ?? 0,
      height: _int(m['height']) ?? 0,
      isAudio: m['audio'] == true,
    );
  }

  static int? _int(Object? v) => v is num ? v.toInt() : (v is String ? int.tryParse(v) : null);
}

/// A folder and the videos directly inside it.
class VideoFolder {
  VideoFolder({required this.key, required this.name, required this.path, required this.videos});

  final String key;
  final String name;
  final String path;
  final List<VideoItem> videos;

  int get totalSize => videos.fold(0, (sum, v) => sum + v.size);
  int get totalDurationMs => videos.fold(0, (sum, v) => sum + v.durationMs);
  int get latestModified => videos.fold(0, (latest, v) => v.modified > latest ? v.modified : latest);

  /// Up to [count] most recently modified videos, for the folder preview.
  List<VideoItem> newest([int count = 3]) {
    final sorted = List<VideoItem>.of(videos)..sort((a, b) => b.modified.compareTo(a.modified));
    return sorted.take(count).toList();
  }
}

enum FolderSort { recent, name, count, size }

enum VideoSort { newest, oldest, name, largest, longest }

String folderSortLabel(FolderSort s) => switch (s) {
      FolderSort.recent => 'Recently updated',
      FolderSort.name => 'Name',
      FolderSort.count => 'Most videos',
      FolderSort.size => 'Largest',
    };

String videoSortLabel(VideoSort s) => switch (s) {
      VideoSort.newest => 'Newest first',
      VideoSort.oldest => 'Oldest first',
      VideoSort.name => 'Name',
      VideoSort.largest => 'Largest',
      VideoSort.longest => 'Longest',
    };

/// Groups videos by folder. Videos keep the order they came in.
List<VideoFolder> groupByFolder(Iterable<VideoItem> videos) {
  final byKey = <String, VideoFolder>{};
  for (final v in videos) {
    byKey.putIfAbsent(
      v.folderKey,
      () => VideoFolder(key: v.folderKey, name: v.folderName, path: v.folderPath, videos: []),
    ).videos.add(v);
  }
  return byKey.values.toList();
}

List<VideoFolder> sortFolders(Iterable<VideoFolder> folders, FolderSort sort) {
  // Lower-case each name once instead of twice per comparison.
  final keyed = [for (final f in folders) (f, f.name.toLowerCase())];
  keyed.sort((a, b) {
    final c = switch (sort) {
      FolderSort.recent => b.$1.latestModified.compareTo(a.$1.latestModified),
      FolderSort.name => 0,
      FolderSort.count => b.$1.videos.length.compareTo(a.$1.videos.length),
      FolderSort.size => b.$1.totalSize.compareTo(a.$1.totalSize),
    };
    return c != 0 ? c : _naturalCompareLower(a.$2, b.$2, a.$1.name, b.$1.name);
  });
  return [for (final k in keyed) k.$1];
}

List<VideoItem> sortVideos(Iterable<VideoItem> videos, VideoSort sort) {
  // Lower-case each name once instead of twice per comparison: sorting a
  // large library by name was dominated by those copies.
  final keyed = [for (final v in videos) (v, _lowerName[v] ??= v.name.toLowerCase())];
  keyed.sort((a, b) {
    final c = switch (sort) {
      VideoSort.newest => b.$1.modified.compareTo(a.$1.modified),
      VideoSort.oldest => a.$1.modified.compareTo(b.$1.modified),
      VideoSort.name => 0,
      VideoSort.largest => b.$1.size.compareTo(a.$1.size),
      VideoSort.longest => b.$1.durationMs.compareTo(a.$1.durationMs),
    };
    return c != 0 ? c : _naturalCompareLower(a.$2, b.$2, a.$1.name, b.$1.name);
  });
  return [for (final k in keyed) k.$1];
}

/// Lower-cased names and search text, kept with each item while it lives.
final Expando<String> _lowerName = Expando<String>('lowerName');
final Expando<String> _searchText = Expando<String>('searchText');

/// Videos whose name or folder contains every word of [query], ignoring case.
List<VideoItem> searchVideos(Iterable<VideoItem> videos, String query) {
  final words = query.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return const [];
  return [
    for (final v in videos)
      if (_matchesAll(_searchText[v] ??= '${v.name} ${v.folderName}'.toLowerCase(), words)) v,
  ];
}

bool _matchesAll(String text, List<String> words) {
  for (final w in words) {
    if (!text.contains(w)) return false;
  }
  return true;
}

/// Compares like a file manager: "Episode 2" sorts before "Episode 10".
int naturalCompare(String a, String b) => _naturalCompareLower(a.toLowerCase(), b.toLowerCase(), a, b);

/// [naturalCompare] on names already lower-cased as [x] and [y]; [a] and [b]
/// are the originals, used only to break exact ties.
int _naturalCompareLower(String x, String y, String a, String b) {
  var i = 0;
  var j = 0;
  while (i < x.length && j < y.length) {
    final cx = x.codeUnitAt(i);
    final cy = y.codeUnitAt(j);
    if (_isDigit(cx) && _isDigit(cy)) {
      // Compare the two numbers in place: skip leading zeros, then the longer
      // run is bigger, then the first differing digit decides.
      var si = i;
      while (si < x.length - 1 && x.codeUnitAt(si) == 0x30 && _isDigit(x.codeUnitAt(si + 1))) {
        si++;
      }
      var sj = j;
      while (sj < y.length - 1 && y.codeUnitAt(sj) == 0x30 && _isDigit(y.codeUnitAt(sj + 1))) {
        sj++;
      }
      var ei = si;
      while (ei < x.length && _isDigit(x.codeUnitAt(ei))) {
        ei++;
      }
      var ej = sj;
      while (ej < y.length && _isDigit(y.codeUnitAt(ej))) {
        ej++;
      }
      final lx = ei - si;
      final ly = ej - sj;
      if (lx != ly) return lx - ly;
      for (var k = 0; k < lx; k++) {
        final d = x.codeUnitAt(si + k) - y.codeUnitAt(sj + k);
        if (d != 0) return d;
      }
      i = ei;
      j = ej;
    } else {
      if (cx != cy) return cx - cy;
      i++;
      j++;
    }
  }
  final rest = (x.length - i) - (y.length - j);
  if (rest != 0) return rest;
  return a.compareTo(b);
}

bool _isDigit(int c) => c >= 0x30 && c <= 0x39;

String stripExtension(String name) {
  final dot = name.lastIndexOf('.');
  if (dot <= 0 || name.length - dot > 6) return name;
  return name.substring(0, dot);
}

String extensionOf(String name) {
  final dot = name.lastIndexOf('.');
  if (dot <= 0 || name.length - dot > 6) return '';
  return name.substring(dot + 1).toLowerCase();
}

String lastSegment(String path) {
  final parts = path.split(RegExp(r'[/\\]')).where((p) => p.isNotEmpty).toList();
  return parts.isEmpty ? path : parts.last;
}

/// "1.2 GB", "820 MB", "64 KB".
String formatSize(int bytes) {
  if (bytes <= 0) return '';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final text = (unit >= 3 || value < 10) && unit > 0 ? value.toStringAsFixed(1) : value.round().toString();
  return '${text.endsWith('.0') ? text.substring(0, text.length - 2) : text} ${units[unit]}';
}

/// Player-style clock: "4:05", "1:02:03".
String formatClock(int ms) {
  if (ms <= 0) return '';
  final total = ms ~/ 1000;
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = total % 60;
  final ss = s.toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$ss' : '$m:$ss';
}

/// Spoken-style total: "7 h 12 min", "48 min", "under a minute".
String formatTotalDuration(int ms) {
  if (ms <= 0) return '';
  final minutes = ms ~/ 60000;
  if (minutes == 0) return 'under a minute';
  final h = minutes ~/ 60;
  final m = minutes % 60;
  if (h == 0) return '$m min';
  return m == 0 ? '$h h' : '$h h $m min';
}

/// "4K", "1080p", "720p" from the shorter side, so portrait phone videos count too.
String? qualityLabel(int width, int height) {
  if (width <= 0 || height <= 0) return null;
  final short = width < height ? width : height;
  if (short >= 2000) return '4K';
  if (short >= 1400) return '1440p';
  if (short >= 1000) return '1080p';
  if (short >= 700) return '720p';
  if (short >= 470) return '480p';
  return '${short}p';
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "Today", "Yesterday", "3 days ago", "2 weeks ago", "12 Mar", "12 Mar 2024".
String relativeDate(int epochSeconds, DateTime now) {
  if (epochSeconds <= 0) return '';
  final then = DateTime.fromMillisecondsSinceEpoch(epochSeconds * 1000);
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(then.year, then.month, then.day);
  // Rounded, so a 23- or 25-hour day around a clock change still counts as one.
  final days = (today.difference(day).inHours / 24).round();
  if (days <= 0) return 'Today';
  if (days == 1) return 'Yesterday';
  if (days < 7) return '$days days ago';
  if (days < 28) {
    final weeks = days ~/ 7;
    return weeks == 1 ? 'Last week' : '$weeks weeks ago';
  }
  final label = '${then.day} ${_months[then.month - 1]}';
  return then.year == now.year ? label : '$label ${then.year}';
}

/// "Internal storage/Movies/Telegram", "SD card/DCIM", "~/Movies".
String displayFolderPath(String path, {String? home}) {
  if (path.isEmpty) return 'Internal storage';
  const internal = '/storage/emulated/0';
  if (path == internal) return 'Internal storage';
  if (path.startsWith('$internal/')) return 'Internal storage${path.substring(internal.length)}';
  final sd = RegExp(r'^/storage/[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}(/|$)').firstMatch(path);
  if (sd != null) {
    final rest = path.substring(sd.end);
    return rest.isEmpty ? 'SD card' : 'SD card/$rest';
  }
  if (home != null && home.isNotEmpty && (path == home || path.startsWith('$home/'))) {
    return '~${path.substring(home.length)}';
  }
  return path;
}

/// A name for a folder path when MediaStore gives none (files at the storage root).
String folderLabel(String path) {
  final shown = displayFolderPath(path);
  if (shown == 'Internal storage' || shown == 'SD card') return shown;
  return lastSegment(path);
}

/// Added in the last [days] days and never opened.
bool isNewVideo(VideoItem v, DateTime now, {required bool played, int days = 3}) {
  if (played) return false;
  final stamp = v.added > 0 ? v.added : v.modified;
  if (stamp <= 0) return false;
  return now.millisecondsSinceEpoch ~/ 1000 - stamp < days * 86400;
}

/// Keeps a playlist manageable for huge folders: at most [max] entries,
/// centred on [index]. Returns the window start and the new index in it.
(int start, int end, int index) playlistWindow(int length, int index, {int max = 500}) {
  if (length <= max) return (0, length, index);
  var start = index - max ~/ 2;
  if (start < 0) start = 0;
  if (start + max > length) start = length - max;
  return (start, start + max, index - start);
}
