import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../native_bridge.dart';
import 'library_model.dart';
import 'library_store.dart';

/// Whether the app may list the device's videos.
enum LibraryAccess { granted, partial, denied }

/// Where the library's videos come from: MediaStore on Android, a folder scan
/// of Movies, Downloads and Desktop elsewhere.
abstract class MediaSource {
  factory MediaSource.forPlatform() => Platform.isAndroid ? AndroidMediaSource() : DesktopMediaSource();

  /// True when access is a runtime permission the user can grant.
  bool get canRequestAccess;
  bool get hasThumbnails;

  /// Folders the desktop scan looks in (empty on Android).
  List<String> get roots;

  Future<LibraryAccess> access();
  Future<LibraryAccess> requestAccess();
  Future<bool> openSettings();
  Future<List<VideoItem>> scan();
  Future<Uint8List?> thumbnail(VideoItem item, int width);

  /// Whether [delete] can remove files from the device.
  bool get canDelete;

  /// Deletes [items] from the device and returns the ones that are gone. The
  /// system may ask the person first; a "no" leaves those files out.
  Future<List<VideoItem>> delete(List<VideoItem> items);
}

LibraryAccess _parseAccess(String? value) => switch (value) {
      'granted' => LibraryAccess.granted,
      'partial' => LibraryAccess.partial,
      _ => LibraryAccess.denied,
    };

class AndroidMediaSource implements MediaSource {
  @override
  bool get canRequestAccess => true;

  @override
  bool get hasThumbnails => true;

  @override
  List<String> get roots => const [];

  @override
  Future<LibraryAccess> access() async => _parseAccess(await kNative.invokeMethod<String>('mediaPermission'));

  @override
  Future<LibraryAccess> requestAccess() async =>
      _parseAccess(await kNative.invokeMethod<String>('requestMediaPermission'));

  @override
  Future<bool> openSettings() async {
    try {
      return await kNative.invokeMethod<bool>('openAppSettings') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Videos and, when music access is allowed, audio files.
  @override
  Future<List<VideoItem>> scan() async {
    final raw = await kNative.invokeListMethod<dynamic>('scanVideos') ?? const <dynamic>[];
    List<dynamic> audio;
    try {
      audio = await kNative.invokeListMethod<dynamic>('scanAudio') ?? const <dynamic>[];
    } catch (_) {
      audio = const [];
    }
    final items = <VideoItem>[];
    for (final entry in [...raw, ...audio]) {
      if (entry is Map) {
        final item = VideoItem.fromAndroid(entry);
        if (item != null) items.add(item);
      }
    }
    return items;
  }

  /// Music is a separate permission from Android 13.
  Future<bool> audioAccess() async {
    try {
      return await kNative.invokeMethod<bool>('audioPermission') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> requestAudioAccess() async {
    try {
      return await kNative.invokeMethod<bool>('requestAudioPermission') ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  bool get canDelete => true;

  /// Library files are deleted through MediaStore by content URI, so Android
  /// 11+ shows its own "Allow FlexPlayer to delete" dialog.
  @override
  Future<List<VideoItem>> delete(List<VideoItem> items) async {
    final byUri = <String, VideoItem>{
      for (final item in items)
        if (item.contentUri case final uri? when uri.startsWith('content://')) uri: item,
    };
    if (byUri.isEmpty) return const [];
    final gone = await kNative.invokeListMethod<String>('deleteMedia', {'uris': byUri.keys.toList()}) ?? const [];
    return [
      for (final uri in gone)
        if (byUri[uri] case final item?) item,
    ];
  }

  @override
  Future<Uint8List?> thumbnail(VideoItem item, int width) async {
    if (item.mediaId == null || item.contentUri == null) return null;
    try {
      return await kNative.invokeMethod<Uint8List>('videoThumbnail', {
        'id': item.mediaId,
        'uri': item.contentUri,
        'width': width,
        'modified': item.modified,
      });
    } catch (_) {
      return null;
    }
  }
}

class DesktopMediaSource implements MediaSource {
  @override
  bool get canRequestAccess => false;

  @override
  bool get hasThumbnails => false;

  /// Desktop files go to the Trash (macOS) or the Recycle Bin (Windows), so
  /// a delete can be undone from there.
  @override
  bool get canDelete => Platform.isMacOS || Platform.isWindows;

  @override
  Future<List<VideoItem>> delete(List<VideoItem> items) async {
    final byPath = <String, VideoItem>{
      for (final item in items)
        if (item.uri.isNotEmpty && !item.uri.contains('://')) item.uri: item,
    };
    if (byPath.isEmpty) return const [];
    final gone = await kNative.invokeListMethod<String>('trashFiles', {'paths': byPath.keys.toList()}) ?? const [];
    return [
      for (final path in gone)
        if (byPath[path] case final item?) item,
    ];
  }

  /// Folders the user added in Settings ("watched folders").
  List<String> extraRoots = const [];

  /// Per-folder index from the last scan; rescans skip unchanged folders.
  Map<String, Object?> index = const {};

  /// Folders listed and reused by the last scan, for diagnostics and tests.
  (int, int) lastScanWork = (0, 0);

  @override
  List<String> get roots {
    final home = Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
    if (home == null || home.isEmpty) return const [];
    return [
      for (final name in const ['Movies', 'Videos', 'Music', 'Downloads', 'Desktop'])
        if (Directory('$home/$name').existsSync()) '$home/$name',
      for (final extra in extraRoots)
        if (Directory(extra).existsSync()) extra,
    ];
  }

  @override
  Future<LibraryAccess> access() async => LibraryAccess.granted;

  @override
  Future<LibraryAccess> requestAccess() async => LibraryAccess.granted;

  @override
  Future<bool> openSettings() async => false;

  int _indexEpoch = 0;

  /// Forgets the index so the next scan reads every folder again. A scan that
  /// is already running does not put the old index back.
  void resetIndex() {
    index = const {};
    _indexEpoch++;
  }

  /// The folders to scan, unchecked: the scan isolate skips missing ones, so
  /// an unreachable network share cannot stall the UI thread here.
  List<String> get _scanRoots {
    final home = Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
    if (home == null || home.isEmpty) return const [];
    return [
      for (final name in const ['Movies', 'Videos', 'Music', 'Downloads', 'Desktop']) '$home/$name',
      ...extraRoots,
    ];
  }

  @override
  Future<List<VideoItem>> scan() async {
    final epoch = _indexEpoch;
    final result = await compute(scanMediaFolders, ScanRequest(_scanRoots, index));
    if (epoch == _indexEpoch) index = result.index;
    lastScanWork = (result.listed, result.reused);
    return result.items;
  }

  @override
  Future<Uint8List?> thumbnail(VideoItem item, int width) async => null;
}

const Set<String> kVideoExtensions = {
  'mkv', 'mp4', 'm4v', 'avi', 'mov', 'qt', 'wmv', 'asf', 'flv', 'f4v', 'webm', 'mpg', 'mpeg', 'mpe', 'm2v',
  'ts', 'm2ts', 'mts', 'vob', 'ogv', 'ogm', '3gp', '3g2', 'rm', 'rmvb', 'divx', 'mxf', 'dv', 'amv',
};

/// Every video under [roots] (a full scan, no index). Kept for callers that
/// only want videos; the library uses [scanMediaFolders].
List<VideoItem> scanVideoFolders(List<String> roots) =>
    [for (final item in scanMediaFolders(ScanRequest(roots, const {})).items) if (!item.isAudio) item];

/// True when [head] starts like an MPEG transport stream: the 0x47 sync byte
/// repeats every 188 bytes (.ts) or every 192 bytes after a 4-byte timestamp
/// (.m2ts/.mts). Text files such as TypeScript sources never match.
bool looksLikeTransportStream(List<int> head) {
  bool syncAt(int start, int stride) {
    var checked = 0;
    for (var i = start; i < head.length; i += stride) {
      if (head[i] != 0x47) return false;
      checked++;
    }
    return checked >= 2;
  }
  return syncAt(0, 188) || syncAt(4, 192);
}

/// Loads thumbnails a few at a time, newest request first, so the rows on
/// screen fill in before rows that were scrolled past. Keeps a small
/// in-memory cache; Android also caches them on disk.
class ThumbnailLoader {
  ThumbnailLoader(this.source, {this.width = 384});

  final MediaSource source;
  final int width;

  final LinkedHashMap<String, Uint8List> _cache = LinkedHashMap<String, Uint8List>();
  final Set<String> _missing = <String>{};
  final Map<String, _ThumbJob> _jobs = <String, _ThumbJob>{};
  final List<_ThumbJob> _queue = <_ThumbJob>[];
  int _running = 0;

  static const int _maxRunning = 4;
  static const int _maxCached = 300;

  bool get enabled => source.hasThumbnails;

  String _key(VideoItem v) => '${v.mediaId ?? v.uri}:${v.modified}';

  Uint8List? cached(VideoItem v) {
    final key = _key(v);
    final bytes = _cache.remove(key);
    if (bytes != null) _cache[key] = bytes; // most recently used goes last
    return bytes;
  }

  Future<Uint8List?> load(VideoItem v) {
    if (!enabled) return Future<Uint8List?>.value(null);
    final hit = cached(v);
    if (hit != null) return Future<Uint8List?>.value(hit);
    final key = _key(v);
    if (_missing.contains(key)) return Future<Uint8List?>.value(null);
    final pending = _jobs[key];
    if (pending != null) {
      pending.wanted++;
      return pending.completer.future;
    }
    final job = _ThumbJob(v, key);
    _jobs[key] = job;
    _queue.add(job);
    _pump();
    return job.completer.future;
  }

  /// The widget that asked for [v] went away; skip the work if nobody else wants it.
  void release(VideoItem v) {
    final job = _jobs[_key(v)];
    if (job != null && job.wanted > 0) job.wanted--;
  }

  /// Lets videos without a thumbnail try again, e.g. after a rescan.
  void retryMissing() => _missing.clear();

  void _pump() {
    while (_running < _maxRunning && _queue.isNotEmpty) {
      final job = _queue.removeLast();
      if (job.wanted <= 0) {
        _jobs.remove(job.key);
        job.completer.complete(null);
        continue;
      }
      _running++;
      Future<Uint8List?>.sync(() => source.thumbnail(job.item, width)).then<void>((bytes) {
        if (bytes != null && bytes.isNotEmpty) {
          _cache[job.key] = bytes;
          if (_cache.length > _maxCached) _cache.remove(_cache.keys.first);
        } else {
          _missing.add(job.key);
        }
        job.completer.complete(bytes);
      }, onError: (Object error) {
        job.completer.complete(null);
      }).whenComplete(() {
        _jobs.remove(job.key);
        _running--;
        _pump();
      });
    }
  }
}

class _ThumbJob {
  _ThumbJob(this.item, this.key);

  final VideoItem item;
  final String key;
  final Completer<Uint8List?> completer = Completer<Uint8List?>();
  int wanted = 1;
}
