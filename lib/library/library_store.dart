// What the library keeps between launches: the last scan (shown instantly at
// start, then refreshed), the desktop folder index that makes rescans
// incremental, and the user's own lists — favorites, playlists, hidden and
// added folders, recent and saved network streams, privacy choices.
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:shared_preferences/shared_preferences.dart';

import 'library_model.dart';
import 'media_source.dart' show kVideoExtensions, looksLikeTransportStream;

/// Audio files the desktop scan lists in the Music view.
const Set<String> kAudioExtensions = {
  'mp3', 'flac', 'm4a', 'aac', 'ogg', 'oga', 'opus', 'wav', 'wma', 'aiff', 'aif', 'ape', 'wv', 'mka', 'm4b', 'alac',
};

const Set<String> _ambiguous = {'ts', 'mts', 'm2ts'};
final RegExp _packageDir =
    RegExp(r'\.(app|bundle|framework|photoslibrary|imovielibrary|fcpbundle|tvlibrary|musiclibrary)$', caseSensitive: false);
const Set<String> _skippedDirs = {'node_modules', 'Library', 'Applications', r'$RECYCLE.BIN'};

// ------------------------------------------------------- incremental scanning

/// Input for [scanMediaFolders]; plain data so it can cross isolates.
class ScanRequest {
  const ScanRequest(this.roots, this.index, {this.maxDepth = 4, this.maxFiles = 100000, this.maxFolders = 20000});
  final List<String> roots;

  /// The index from the previous scan (see [ScanResult.index]), or empty.
  final Map<String, Object?> index;
  final int maxDepth;
  final int maxFiles;
  final int maxFolders;
}

class ScanResult {
  const ScanResult(this.items, this.index, {required this.listed, required this.reused});
  final List<VideoItem> items;

  /// Per folder: its modification time, its media files and its subfolders.
  final Map<String, Object?> index;

  /// Folders read from disk, and folders taken from the index unchanged.
  final int listed;
  final int reused;
}

/// Walks [ScanRequest.roots] (hidden folders and app bundles skipped) and
/// returns every video and audio file. A folder whose modification time has
/// not changed since the last scan is not listed again: adding, removing or
/// renaming a file changes its folder's time, so only changed folders are
/// read. Top-level so it can run in an isolate.
ScanResult scanMediaFolders(ScanRequest request) {
  final out = <VideoItem>[];
  final index = <String, Object?>{};
  final seen = <String>{};
  final queue = Queue<(String, int)>()..addAll([for (final r in request.roots) (r, 0)]);
  var listed = 0, reused = 0;
  while (queue.isNotEmpty && out.length < request.maxFiles && seen.length < request.maxFolders) {
    final (dir, depth) = queue.removeFirst();
    if (!seen.add(dir)) continue;
    final stat = FileStat.statSync(dir);
    if (stat.type != FileSystemEntityType.directory) continue;
    final mtime = stat.modified.millisecondsSinceEpoch;
    List<Object?> files;
    List<Object?> dirs;
    final previous = request.index[dir];
    if (previous is Map && previous['m'] == mtime && previous['f'] is List && previous['d'] is List) {
      files = previous['f'] as List<Object?>;
      dirs = previous['d'] as List<Object?>;
      reused++;
    } else {
      final listing = _listFolder(dir);
      listed++;
      // A folder that could not be read (permission not yet granted, a share
      // that dropped) is not recorded, so the next scan tries it again rather
      // than reusing an empty listing until the folder happens to change.
      if (listing == null) continue;
      (files, dirs) = listing;
    }
    index[dir] = {'m': mtime, 'f': files, 'd': dirs};
    final folderName = lastSegment(dir);
    for (final f in files) {
      // A damaged cache entry is skipped rather than crashing the scan.
      if (f is! List || f.length < 3 || f[1] is! num || f[2] is! num) continue;
      final name = '${f[0]}';
      out.add(VideoItem(
        uri: '$dir/$name',
        name: name,
        folderKey: dir,
        folderName: folderName,
        folderPath: dir,
        size: (f[1] as num).toInt(),
        modified: (f[2] as num).toInt(),
        added: (f[2] as num).toInt(),
        isAudio: kAudioExtensions.contains(extensionOf(name)),
      ));
    }
    if (depth < request.maxDepth) {
      for (final d in dirs) {
        if (d is! String) continue;
        queue.add(('$dir/$d', depth + 1));
      }
    }
  }
  return ScanResult(out, index, listed: listed, reused: reused);
}

/// Media files ([name, size, modified seconds]) and subfolder names of [dir],
/// or null when the folder cannot be listed.
(List<Object?>, List<Object?>)? _listFolder(String dir) {
  final files = <Object?>[];
  final dirs = <Object?>[];
  List<FileSystemEntity> entries;
  try {
    entries = Directory(dir).listSync(followLinks: false);
  } catch (_) {
    return null;
  }
  for (final entry in entries) {
    final name = lastSegment(entry.path);
    if (name.startsWith('.')) continue;
    if (entry is Directory) {
      if (!_skippedDirs.contains(name) && !_packageDir.hasMatch(name)) dirs.add(name);
      continue;
    }
    if (entry is! File) continue;
    final ext = extensionOf(name);
    if (!kVideoExtensions.contains(ext) && !kAudioExtensions.contains(ext)) continue;
    if (_ambiguous.contains(ext) && !_isTransportStream(entry)) continue;
    try {
      final stat = entry.statSync();
      files.add([name, stat.size, stat.modified.millisecondsSinceEpoch ~/ 1000]);
    } catch (_) {
      // Unreadable file: leave it out.
    }
  }
  files.sort((a, b) => '${(a as List)[0]}'.compareTo('${(b as List)[0]}'));
  dirs.sort((a, b) => '$a'.compareTo('$b'));
  return (files, dirs);
}

bool _isTransportStream(File file) {
  RandomAccessFile? raf;
  try {
    raf = file.openSync();
    return looksLikeTransportStream(raf.readSync(400));
  } catch (_) {
    return false;
  } finally {
    try {
      raf?.closeSync();
    } catch (_) {}
  }
}

// --------------------------------------------------------------- scan cache

/// The last library scan on disk: shown at once on the next launch while a
/// fresh scan runs, and (on desktop) the index for an incremental rescan.
class LibraryCache {
  LibraryCache(this.directory);
  final String directory;

  static const int version = 1;
  File get _file => File('$directory/library_cache.json');

  /// Items and index from the last save, or empty when there is none or it
  /// cannot be read.
  Future<(List<VideoItem>, Map<String, Object?>)> load() async {
    try {
      final text = await _file.readAsString();
      // 10,000 entries take a moment to decode: off the UI thread.
      return await Isolate.run(() => decodeLibraryCache(text));
    } catch (_) {
      return (const <VideoItem>[], <String, Object?>{});
    }
  }

  Future<void> _lastSave = Future<void>.value();
  int _saveSerial = 0;

  /// Writes a temporary file and renames it, so a crash never leaves half a
  /// cache. Saves run one after another, each with its own temporary file, so
  /// two saves started together cannot interleave into a damaged file or let
  /// an older list win.
  Future<void> save(List<VideoItem> items, Map<String, Object?> index) =>
      _lastSave = _lastSave.then((_) => _save(items, index));

  Future<void> _save(List<VideoItem> items, Map<String, Object?> index) async {
    try {
      await Directory(directory).create(recursive: true);
      final tmp = File('${_file.path}.${++_saveSerial}.tmp');
      await tmp.writeAsString(encodeLibraryCache(items, index), flush: true);
      await tmp.rename(_file.path);
    } catch (_) {
      // The cache is an optimisation; the library works without it.
    }
  }

  Future<void> clear() async {
    try {
      await _file.delete();
    } catch (_) {}
  }
}

String encodeLibraryCache(List<VideoItem> items, Map<String, Object?> index) =>
    jsonEncode({'v': LibraryCache.version, 'items': [for (final i in items) i.toJson()], 'index': index});

(List<VideoItem>, Map<String, Object?>) decodeLibraryCache(String text) {
  final json = jsonDecode(text);
  if (json is! Map || json['v'] != LibraryCache.version) return (const <VideoItem>[], <String, Object?>{});
  final items = <VideoItem>[
    for (final e in (json['items'] as List? ?? const []))
      if (VideoItem.fromJson(e) case final item?) item,
  ];
  final index = json['index'] is Map ? Map<String, Object?>.from(json['index'] as Map) : <String, Object?>{};
  return (items, index);
}

// ------------------------------------------------------------- user's lists

class SavedPlaylist {
  const SavedPlaylist(this.id, this.name, this.items);
  final String id;
  final String name;
  final List<VideoItem> items;

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'items': [for (final i in items) i.toJson()]};

  static SavedPlaylist? fromJson(Object? json) {
    if (json is! Map || json['id'] is! String || json['name'] is! String) return null;
    return SavedPlaylist(json['id'] as String, json['name'] as String, [
      for (final e in (json['items'] as List? ?? const []))
        if (VideoItem.fromJson(e) case final item?) item,
    ]);
  }
}

class SavedStream {
  const SavedStream(this.url, this.name);
  final String url;
  final String name;
}

/// Shows a stream address without its password: `https://user:•••@host/…`.
String redactUrl(String url) {
  // Works on the text itself: Uri normalises percent-encoding and special
  // characters in userinfo, so its userInfo may not appear in [url] as is.
  final scheme = url.indexOf('://');
  if (scheme < 0) return url;
  final start = scheme + 3;
  var end = url.indexOf(RegExp(r'[/?#]'), start);
  if (end < 0) end = url.length;
  if (end <= start) return url;
  final at = url.lastIndexOf('@', end - 1);
  if (at < start) return url;
  final user = url.substring(start, at).split(':').first;
  return url.replaceRange(start, at + 1, user.isEmpty ? '•••@' : '$user:•••@');
}

/// Favorites, playlists, folder choices, streams and privacy settings.
class LibraryStore {
  LibraryStore(this._prefs);
  final SharedPreferences? _prefs;

  List<Object?> _list(String key) {
    final raw = _prefs?.getString(key);
    if (raw == null) return const [];
    try {
      final v = jsonDecode(raw);
      return v is List ? v : const [];
    } catch (_) {
      return const [];
    }
  }

  Future<void> _put(String key, List<Object?> value) async {
    await _prefs?.setString(key, jsonEncode(value));
  }

  // Favorites, newest first.
  List<VideoItem> get favorites => [
        for (final e in _list('lib.favorites'))
          if (VideoItem.fromJson(e) case final item?) item,
      ];

  bool isFavorite(String uri) => favorites.any((f) => f.uri == uri);

  /// Adds [item] if it is not a favorite, removes it if it is; returns the new state.
  Future<bool> toggleFavorite(VideoItem item) async {
    final list = favorites;
    final had = list.any((f) => f.uri == item.uri);
    final next = had ? [for (final f in list) if (f.uri != item.uri) f] : [item, ...list];
    await _put('lib.favorites', [for (final f in next) f.toJson()]);
    return !had;
  }

  // Playlists.
  List<SavedPlaylist> get playlists => [
        for (final e in _list('lib.playlists'))
          if (SavedPlaylist.fromJson(e) case final p?) p,
      ];

  Future<void> _savePlaylists(List<SavedPlaylist> list) => _put('lib.playlists', [for (final p in list) p.toJson()]);

  Future<SavedPlaylist> createPlaylist(String name, [List<VideoItem> items = const []]) async {
    final playlist = SavedPlaylist('p${DateTime.now().microsecondsSinceEpoch}', name.trim().isEmpty ? 'Playlist' : name.trim(), items);
    await _savePlaylists([...playlists, playlist]);
    return playlist;
  }

  /// Appends [items] to playlist [id], skipping ones already in it.
  Future<int> addToPlaylist(String id, List<VideoItem> items) async {
    var added = 0;
    await _savePlaylists([
      for (final p in playlists)
        if (p.id != id)
          p
        else
          SavedPlaylist(p.id, p.name, [
            ...p.items,
            for (final i in items)
              if (!p.items.any((x) => x.uri == i.uri) && ++added > 0) i,
          ]),
    ]);
    return added;
  }

  /// Removes the item at [index]. With [uri], nothing is removed unless that
  /// item is still at [index], so a second tap on a stale row cannot remove
  /// the next item.
  Future<void> removeFromPlaylist(String id, int index, {String? uri}) => _savePlaylists([
        for (final p in playlists)
          if (p.id != id || index < 0 || index >= p.items.length || (uri != null && p.items[index].uri != uri))
            p
          else
            SavedPlaylist(p.id, p.name, [...p.items]..removeAt(index)),
      ]);

  Future<void> renamePlaylist(String id, String name) => _savePlaylists([
        for (final p in playlists)
          if (p.id != id) p else SavedPlaylist(p.id, name.trim().isEmpty ? p.name : name.trim(), p.items),
      ]);

  Future<void> deletePlaylist(String id) => _savePlaylists([for (final p in playlists) if (p.id != id) p]);

  // Hidden folders: key -> label shown in Settings.
  Map<String, String> get hiddenFolders => {
        for (final e in _list('lib.hidden'))
          if (e is Map && e['k'] is String) e['k'] as String: '${e['l'] ?? e['k']}',
      };

  /// Hides [key]; hiding it again only updates its label.
  Future<void> hideFolder(String key, String label) => _put('lib.hidden', [
        for (final e in _list('lib.hidden')) if (!(e is Map && e['k'] == key)) e,
        {'k': key, 'l': label},
      ]);

  Future<void> unhideFolder(String key) =>
      _put('lib.hidden', [for (final e in _list('lib.hidden')) if (!(e is Map && e['k'] == key)) e]);

  // Extra folders the desktop library also scans ("watched folders").
  List<String> get extraFolders => [for (final e in _list('lib.extraRoots')) if (e is String) e];

  Future<void> addExtraFolder(String path) async {
    final list = extraFolders;
    if (!list.contains(path)) await _put('lib.extraRoots', [...list, path]);
  }

  Future<void> removeExtraFolder(String path) => _put('lib.extraRoots', [for (final p in extraFolders) if (p != path) p]);

  // Network streams.
  List<String> get recentStreams => [for (final e in _list('streams.recent')) if (e is String) e];

  Future<void> rememberStream(String url) async {
    if (!rememberStreams) return;
    await _put('streams.recent', [url, ...recentStreams.where((u) => u != url)].take(20).toList());
  }

  Future<void> forgetStream(String url) => _put('streams.recent', [for (final u in recentStreams) if (u != url) u]);

  List<SavedStream> get savedStreams => [
        for (final e in _list('streams.saved'))
          if (e is Map && e['u'] is String) SavedStream(e['u'] as String, '${e['n'] ?? ''}'),
      ];

  Future<void> saveStream(String url, String name) => _put('streams.saved', [
        {'u': url, 'n': name},
        for (final s in savedStreams)
          if (s.url != url) {'u': s.url, 'n': s.name},
      ]);

  Future<void> unsaveStream(String url) => _put('streams.saved', [
        for (final s in savedStreams)
          if (s.url != url) {'u': s.url, 'n': s.name},
      ]);

  // Privacy.
  bool get rememberHistory => _prefs?.getBool('privacy.history') ?? true;
  set rememberHistory(bool v) => _prefs?.setBool('privacy.history', v);

  bool get rememberStreams => _prefs?.getBool('privacy.streams') ?? true;
  set rememberStreams(bool v) => _prefs?.setBool('privacy.streams', v);

  bool get crashReports => _prefs?.getBool('privacy.crashReports') ?? false;

  Future<void> setCrashReports(bool enabled) async {
    await _prefs?.setBool('privacy.crashReports', enabled);
  }

  bool get allowHttp => _prefs?.getBool('privacy.allowHttp') ?? false;

  Future<void> setAllowHttp(bool enabled) async {
    await _prefs?.setBool('privacy.allowHttp', enabled);
  }

  bool get errorLog => _prefs?.getBool('privacy.errorLog') ?? false;
  set errorLog(bool v) => _prefs?.setBool('privacy.errorLog', v);

  /// Drops deleted files from favorites, playlists, resume positions,
  /// "watched" marks and bookmarks.
  Future<void> forgetItems(List<VideoItem> items) async {
    if (items.isEmpty) return;
    final uris = {for (final i in items) i.uri};
    final favs = favorites;
    if (favs.any((f) => uris.contains(f.uri))) {
      await _put('lib.favorites', [for (final f in favs) if (!uris.contains(f.uri)) f.toJson()]);
    }
    final lists = playlists;
    if (lists.any((p) => p.items.any((i) => uris.contains(i.uri)))) {
      await _savePlaylists([
        for (final p in lists) SavedPlaylist(p.id, p.name, [for (final i in p.items) if (!uris.contains(i.uri)) i]),
      ]);
    }
    final p = _prefs;
    if (p == null) return;
    for (final uri in uris) {
      for (final key in ['resume:$uri', 'played:$uri', 'bookmarks:$uri', 'subs:$uri']) {
        if (p.containsKey(key)) await p.remove(key);
      }
    }
  }

  /// Forgets resume positions and "watched" marks (Continue watching, new dots).
  Future<int> clearWatchHistory() async {
    final p = _prefs;
    if (p == null) return 0;
    final keys = p.getKeys().where((k) => k.startsWith('resume:') || k.startsWith('played:')).toList();
    for (final k in keys) {
      await p.remove(k);
    }
    return keys.length;
  }

  Future<int> clearBookmarks() async {
    final p = _prefs;
    if (p == null) return 0;
    final keys = p.getKeys().where((k) => k.startsWith('bookmarks:')).toList();
    for (final k in keys) {
      await p.remove(k);
    }
    return keys.length;
  }
}
