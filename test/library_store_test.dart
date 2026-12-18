import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flexplayer/library/library_model.dart';
import 'package:flexplayer/library/library_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

VideoItem _item(String uri, {bool audio = false}) => VideoItem(
      uri: uri,
      name: uri.split('/').last,
      folderKey: '/m',
      folderName: 'm',
      folderPath: '/m',
      size: 10,
      modified: 1700000000,
      isAudio: audio,
    );

void main() {
  group('incremental folder scan', () {
    late Directory root;
    setUp(() => root = Directory.systemTemp.createTempSync('flex_index'));
    tearDown(() => root.deleteSync(recursive: true));

    test('finds videos and music, skips other files', () {
      File('${root.path}/a.mkv').writeAsBytesSync([1]);
      File('${root.path}/song.flac').writeAsBytesSync([1]);
      File('${root.path}/notes.txt').writeAsStringSync('x');
      Directory('${root.path}/.hidden').createSync();
      File('${root.path}/.hidden/b.mp4').writeAsBytesSync([1]);
      final result = scanMediaFolders(ScanRequest([root.path], const {}));
      expect({for (final i in result.items) i.name: i.isAudio}, {'a.mkv': false, 'song.flac': true});
    });

    test('10,000 files: an unchanged rescan reads no folders; changes are picked up', () {
      const folders = 200, perFolder = 50;
      for (var f = 0; f < folders; f++) {
        final dir = Directory('${root.path}/show_$f')..createSync();
        for (var i = 0; i < perFolder; i++) {
          File('${dir.path}/episode_$i.mp4').writeAsBytesSync(const []);
        }
      }
      final watch = Stopwatch()..start();
      final full = scanMediaFolders(ScanRequest([root.path], const {}));
      final fullMs = watch.elapsedMilliseconds;
      expect(full.items.length, folders * perFolder);
      expect(full.listed, folders + 1);

      watch.reset();
      final again = scanMediaFolders(ScanRequest([root.path], full.index));
      final againMs = watch.elapsedMilliseconds;
      expect(again.items.length, folders * perFolder);
      expect((again.listed, again.reused), (0, folders + 1), reason: 'nothing changed, nothing re-read');
      // ignore: avoid_print
      print('10,000 files: full scan $fullMs ms, unchanged rescan $againMs ms');

      // A new file and a deleted file each change only their own folder.
      sleep(const Duration(milliseconds: 1100)); // folder times have 1 s resolution on some disks
      File('${root.path}/show_7/episode_new.mkv').writeAsBytesSync(const []);
      File('${root.path}/show_9/episode_0.mp4').deleteSync();
      final changed = scanMediaFolders(ScanRequest([root.path], again.index));
      expect(changed.items.length, folders * perFolder);
      expect(changed.items.any((i) => i.name == 'episode_new.mkv'), isTrue);
      expect(changed.items.any((i) => i.uri.endsWith('show_9/episode_0.mp4')), isFalse);
      expect(changed.listed, 2, reason: 'only the two changed folders are read');
    });

    test('a new subfolder is found because its parent changed', () {
      File('${root.path}/a.mp4').writeAsBytesSync(const []);
      final first = scanMediaFolders(ScanRequest([root.path], const {}));
      sleep(const Duration(milliseconds: 1100));
      Directory('${root.path}/New Season').createSync();
      File('${root.path}/New Season/e1.mkv').writeAsBytesSync(const []);
      final next = scanMediaFolders(ScanRequest([root.path], first.index));
      expect(next.items.map((i) => i.name).toSet(), {'a.mp4', 'e1.mkv'});
    });
  });

  test('a damaged cached index is skipped, not a crash', () {
    final root = Directory.systemTemp.createTempSync('flex_bad_index');
    addTearDown(() => root.deleteSync(recursive: true));
    File('${root.path}/real.mp4').writeAsBytesSync([1]);
    final mtime = FileStat.statSync(root.path).modified.millisecondsSinceEpoch;
    final index = {
      root.path: {
        'm': mtime,
        'f': [
          ['bad.mp4', 'big', null],
          ['short'],
          ['ok.mp4', 5, 1700000000],
        ],
        'd': [42, null],
      },
    };
    final result = scanMediaFolders(ScanRequest([root.path], index));
    expect(result.items.map((i) => i.name), ['ok.mp4']);
  });

  test('playlist removal ignores a stale position; hiding twice keeps one entry', () async {
    SharedPreferences.setMockInitialValues({});
    final store = LibraryStore(await SharedPreferences.getInstance());
    final p = await store.createPlaylist('Trip', [_item('/m/a.mp4'), _item('/m/b.mp4')]);
    await store.removeFromPlaylist(p.id, 5);
    await store.removeFromPlaylist(p.id, -1);
    expect(store.playlists.single.items.length, 2);
    await store.removeFromPlaylist(p.id, 0);
    expect(store.playlists.single.items.map((i) => i.name), ['b.mp4']);
    await store.hideFolder('/m', 'm');
    await store.hideFolder('/m', 'Music');
    expect(store.hiddenFolders, {'/m': 'Music'});
  });

  test('cache round trip keeps every field', () {
    const item = VideoItem(
      uri: 'content://media/external/video/media/5',
      name: 'Trip.mp4',
      folderKey: '123',
      folderName: 'Camera',
      folderPath: '/storage/emulated/0/DCIM/Camera',
      contentUri: 'content://media/external/video/media/5',
      mediaId: 5,
      durationMs: 61000,
      size: 2048,
      modified: 1700000000,
      added: 1700000001,
      width: 1920,
      height: 1080,
    );
    final (items, index) = decodeLibraryCache(encodeLibraryCache([item, _item('/m/s.mp3', audio: true)], {'/m': {'m': 1}}));
    expect(items.length, 2);
    expect(items.first.toJson(), item.toJson());
    expect(items.last.isAudio, isTrue);
    expect(index['/m'], {'m': 1});
    expect(decodeLibraryCache('{"v":99,"items":[]}').$1, isEmpty, reason: 'other versions are ignored');
  });

  test('favorites, playlists, hidden and added folders', () async {
    SharedPreferences.setMockInitialValues({});
    final store = LibraryStore(await SharedPreferences.getInstance());
    expect(await store.toggleFavorite(_item('/m/a.mp4')), isTrue);
    await store.toggleFavorite(_item('/m/b.mp4'));
    expect(store.favorites.map((f) => f.name), ['b.mp4', 'a.mp4']);
    expect(await store.toggleFavorite(_item('/m/a.mp4')), isFalse);
    expect(store.isFavorite('/m/a.mp4'), isFalse);

    final p = await store.createPlaylist('  Road trip ', [_item('/m/1.mp4')]);
    expect(p.name, 'Road trip');
    expect(await store.addToPlaylist(p.id, [_item('/m/1.mp4'), _item('/m/2.mp4'), _item('https://x/live.m3u8')]), 2);
    expect(store.playlists.single.items.map((i) => i.name), ['1.mp4', '2.mp4', 'live.m3u8']);
    await store.removeFromPlaylist(p.id, 0);
    await store.renamePlaylist(p.id, 'Holiday');
    expect((store.playlists.single.name, store.playlists.single.items.length), ('Holiday', 2));
    await store.deletePlaylist(p.id);
    expect(store.playlists, isEmpty);

    await store.hideFolder('42', 'WhatsApp Video');
    expect(store.hiddenFolders, {'42': 'WhatsApp Video'});
    await store.unhideFolder('42');
    expect(store.hiddenFolders, isEmpty);

    await store.addExtraFolder('/Volumes/Media/Films');
    await store.addExtraFolder('/Volumes/Media/Films');
    expect(store.extraFolders, ['/Volumes/Media/Films']);
  });

  test('streams: recent list, saved list, private mode, password hidden', () async {
    SharedPreferences.setMockInitialValues({});
    final store = LibraryStore(await SharedPreferences.getInstance());
    for (var i = 0; i < 25; i++) {
      await store.rememberStream('https://tv.example/$i.m3u8');
    }
    await store.rememberStream('https://tv.example/3.m3u8');
    expect(store.recentStreams.length, 20);
    expect(store.recentStreams.first, 'https://tv.example/3.m3u8', reason: 'reused stream moves to the top');
    await store.saveStream('rtsp://cam.local/live', 'Door camera');
    expect(store.savedStreams.single.name, 'Door camera');
    store.rememberStreams = false;
    await store.rememberStream('https://secret.example/x');
    expect(store.recentStreams.contains('https://secret.example/x'), isFalse);
    expect(redactUrl('rtsp://admin:hunter2@cam.local/live'), 'rtsp://admin:•••@cam.local/live');
    expect(redactUrl('https://tv.example/a.m3u8'), 'https://tv.example/a.m3u8');
  });

  test('clearing history keeps bookmarks unless asked', () async {
    SharedPreferences.setMockInitialValues({'resume:/a': 30, 'played:/a': 1, 'bookmarks:/a': '[]', 'set:hwdec': true});
    final prefs = await SharedPreferences.getInstance();
    final store = LibraryStore(prefs);
    expect(await store.clearWatchHistory(), 2);
    expect(prefs.getKeys(), {'bookmarks:/a', 'set:hwdec'});
    expect(await store.clearBookmarks(), 1);
    expect(prefs.getKeys(), {'set:hwdec'});
  });
}
