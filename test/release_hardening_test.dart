// Regression tests for the 1.7.1 release-candidate fixes. Each group names
// the defect it guards against.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flexplayer/error_log.dart';
import 'package:flexplayer/library/library_model.dart';
import 'package:flexplayer/library/library_store.dart';
import 'package:flexplayer/network/dlna.dart';
import 'package:shared_preferences/shared_preferences.dart';

VideoItem _item(String uri) => VideoItem(
      uri: uri,
      name: uri.split('/').last,
      folderKey: '/m',
      folderName: 'm',
      folderPath: '/m',
      size: 10,
      modified: 1700000000,
    );

void main() {
  group('passwords in stream addresses stay hidden', () {
    test('plain, special-character and percent-encoded passwords', () {
      expect(redactUrl('rtsp://admin:hunter2@cam.local/live'), 'rtsp://admin:•••@cam.local/live');
      expect(redactUrl('https://bob:p^ss@nas/v.mp4'), 'https://bob:•••@nas/v.mp4');
      expect(redactUrl('https://bob:p%41ss%2f@nas/v.mp4'), 'https://bob:•••@nas/v.mp4');
      expect(redactUrl('ftp://:secret@host/a.mkv'), 'ftp://•••@host/a.mkv');
    });

    test('addresses without credentials are unchanged', () {
      expect(redactUrl('https://tv.example/a.mp4'), 'https://tv.example/a.mp4');
      expect(redactUrl('https://tv.example/user@home/a.mp4'), 'https://tv.example/user@home/a.mp4');
      expect(redactUrl('Holiday video.mp4'), 'Holiday video.mp4');
      expect(redactUrl('https://'), 'https://');
    });
  });

  group('error log entries are safe to paste into a bug report', () {
    test('passwords, tokens, loopback streams and home folders are removed', () {
      expect(scrubLogText('Failed to open rtsp://admin:pw@cam:554/live'), 'Failed to open rtsp://•••@cam:554/live');
      expect(scrubLogText('403 for https://cdn.example/v.mp4?token=abc&sig=1'), '403 for https://cdn.example/v.mp4?•••');
      expect(scrubLogText('http://127.0.0.1:41233/AbCdEfGhIjKlMnOpQr123 closed'), 'http://127.0.0.1/<stream> closed');
      expect(scrubLogText('open /storage/emulated/0/Movies/a.mp4'), 'open <storage>/Movies/a.mp4');
      expect(scrubLogText('/Users/someone/Movies/x.mkv failed'), '~/Movies/x.mkv failed');
      expect(scrubLogText(r'C:\Users\Someone\Videos\a.mkv'), r'~\Videos\a.mkv');
    });

    test('ordinary text and web paths are kept', () {
      expect(scrubLogText('player: unsupported codec'), 'player: unsupported codec');
      expect(scrubLogText('https://host/home/x.mp4'), 'https://host/home/x.mp4');
    });

    test('recorded entries are scrubbed', () async {
      final dir = Directory.systemTemp.createTempSync('flex_log');
      addTearDown(() => dir.deleteSync(recursive: true));
      final log = ErrorLog.instance
        ..directory = dir.path
        ..enabled = true;
      addTearDown(() => log.enabled = false);
      log.record('Failed to open https://u:secret@nas/v.mp4', null, context: 'player');
      final text = await log.read();
      expect(text, contains('https://•••@nas/v.mp4'));
      expect(text, isNot(contains('secret')));
    });
  });

  group('DLNA input', () {
    test('NaN, infinite and negative durations do not break a folder', () {
      expect(parseDlnaDuration('0:00:NaN'), 0);
      expect(parseDlnaDuration('0:00:1e999'), 0);
      expect(parseDlnaDuration('-1:00:00'), 0);
      expect(parseDlnaDuration('1:02:03.500'), 3723500);
    });

    test('SSDP answers may only point at the responder or the local network', () {
      expect(ssdpLocationAllowed('192.168.1.20', '192.168.1.20'), isTrue);
      expect(ssdpLocationAllowed('10.0.0.5', '192.168.1.20'), isTrue);
      expect(ssdpLocationAllowed('172.20.1.1', '192.168.1.20'), isTrue);
      expect(ssdpLocationAllowed('169.254.3.4', '192.168.1.20'), isTrue);
      expect(ssdpLocationAllowed('127.0.0.1', '127.0.0.1'), isTrue);
      expect(ssdpLocationAllowed('8.8.8.8', '192.168.1.20'), isFalse);
      expect(ssdpLocationAllowed('172.32.0.1', '192.168.1.20'), isFalse);
      expect(ssdpLocationAllowed('evil.example', '192.168.1.20'), isFalse);
    });
  });

  group('library scan', () {
    test('a folder that cannot be read is retried on the next scan', () {
      final root = Directory.systemTemp.createTempSync('flex_locked');
      addTearDown(() {
        Process.runSync('chmod', ['-R', 'u+rwx', root.path]);
        root.deleteSync(recursive: true);
      });
      final locked = Directory('${root.path}/locked')..createSync();
      File('${locked.path}/a.mp4').writeAsBytesSync([1]);
      Process.runSync('chmod', ['000', locked.path]);
      final first = scanMediaFolders(ScanRequest([root.path], const {}));
      // Running as root (some CI containers) can read the folder anyway.
      final unreadable = first.items.isEmpty;
      if (unreadable) expect(first.index.containsKey(locked.path), isFalse);
      Process.runSync('chmod', ['755', locked.path]);
      final second = scanMediaFolders(ScanRequest([root.path], first.index));
      expect([for (final i in second.items) i.name], ['a.mp4']);
    }, skip: Platform.isWindows ? 'chmod is not available on Windows' : false);

    test('saves started together leave a readable cache with the last list', () async {
      final dir = Directory.systemTemp.createTempSync('flex_cache');
      addTearDown(() => dir.deleteSync(recursive: true));
      final cache = LibraryCache(dir.path);
      final big = [for (var i = 0; i < 2000; i++) _item('/m/long_file_name_$i.mp4')];
      final small = [_item('/m/only.mp4')];
      await Future.wait([cache.save(big, const {}), cache.save(small, const {})]);
      final (items, _) = await cache.load();
      expect([for (final i in items) i.uri], ['/m/only.mp4']);
      expect(dir.listSync().where((e) => e.path.endsWith('.tmp')), isEmpty);
    });
  });

  test('removing a playlist row twice does not remove the next item', () async {
    SharedPreferences.setMockInitialValues({});
    final store = LibraryStore(await SharedPreferences.getInstance());
    final p = await store.createPlaylist('Trip', [_item('/m/a.mp4'), _item('/m/b.mp4'), _item('/m/c.mp4')]);
    await store.removeFromPlaylist(p.id, 0, uri: '/m/a.mp4');
    await store.removeFromPlaylist(p.id, 0, uri: '/m/a.mp4'); // stale second tap
    expect([for (final i in store.playlists.single.items) i.uri], ['/m/b.mp4', '/m/c.mp4']);
  });

  test('deleting a file also forgets its downloaded subtitles', () async {
    SharedPreferences.setMockInitialValues({'subs:/m/a.mp4': '[]', 'resume:/m/a.mp4': 30});
    final prefs = await SharedPreferences.getInstance();
    await LibraryStore(prefs).forgetItems([_item('/m/a.mp4')]);
    expect(prefs.containsKey('subs:/m/a.mp4'), isFalse);
    expect(prefs.containsKey('resume:/m/a.mp4'), isFalse);
  });
}
