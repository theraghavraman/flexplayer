import 'package:flutter_test/flutter_test.dart';
import 'package:flexplayer/library/library_model.dart';

int _epoch(DateTime d) => d.millisecondsSinceEpoch ~/ 1000;

VideoItem _video(String name, String folder, {int size = 0, int modified = 0, int durationMs = 0, int added = 0}) =>
    VideoItem(
      uri: '/storage/emulated/0/$folder/$name',
      name: name,
      folderKey: folder,
      folderName: folder,
      folderPath: '/storage/emulated/0/$folder',
      size: size,
      modified: modified,
      added: added,
      durationMs: durationMs,
    );

void main() {
  test('natural order puts episode 2 before episode 10', () {
    final names = ['Episode 10.mkv', 'episode 2.mkv', 'Episode 1.mkv', 'ep02.mp4', 'ep1.mp4', 'ep10.mp4', 'A.mp4', 'b.mp4'];
    names.sort(naturalCompare);
    expect(names, ['A.mp4', 'b.mp4', 'ep1.mp4', 'ep02.mp4', 'ep10.mp4', 'Episode 1.mkv', 'episode 2.mkv', 'Episode 10.mkv']);
  });

  test('natural order handles zeros, long numbers and case ties', () {
    final names = ['a0010', 'a9', 'a000', 'a0', 'a123456789012345678901', 'a123456789012345678900', 'B', 'b', 'a 1', 'a1'];
    names.sort(naturalCompare);
    expect(names, ['a 1', 'a0', 'a000', 'a1', 'a9', 'a0010', 'a123456789012345678900', 'a123456789012345678901', 'B', 'b']);
  });

  test('sorting and searching a large library stays fast', () {
    final videos = [
      for (var i = 0; i < 20000; i++)
        VideoItem(uri: '/x/$i.mp4', name: 'Clip ${i * 7 % 1000} part $i.mp4', folderKey: 'f${i % 40}', folderName: 'Folder ${i % 40}', folderPath: '/x', size: i, modified: i),
    ];
    final watch = Stopwatch()..start();
    final sorted = sortVideos(videos, VideoSort.name);
    final found = searchVideos(videos, 'clip 12 folder 3');
    watch.stop();
    expect(sorted.first.name, 'Clip 0 part 0.mp4');
    expect(found, isNotEmpty);
    // Generous bound for slow CI machines; about 40 ms here.
    expect(watch.elapsedMilliseconds, lessThan(1500));
  });

  test('Android scan entries become playable items', () {
    final withPath = VideoItem.fromAndroid({
      'id': 42,
      'uri': 'content://media/external/video/media/42',
      'path': '/storage/emulated/0/Movies/Telegram/clip.mp4',
      'name': 'clip.mp4',
      'folder': '/storage/emulated/0/Movies/Telegram',
      'bucketId': '-123',
      'bucket': 'Telegram',
      'duration': 61000,
      'size': 1048576,
      'modified': 1700000000,
      'added': 1700000000,
      'width': 1920,
      'height': 1080,
    })!;
    expect(withPath.uri, '/storage/emulated/0/Movies/Telegram/clip.mp4');
    expect(withPath.contentUri, 'content://media/external/video/media/42');
    expect(withPath.mediaId, 42);
    expect(withPath.folderKey, '-123');
    expect(withPath.folderName, 'Telegram');
    expect(withPath.durationMs, 61000);
    expect(withPath.title, 'clip');

    final contentOnly = VideoItem.fromAndroid({
      'id': 7,
      'uri': 'content://media/external/video/media/7',
      'path': null,
      'name': 'root.mkv',
      'folder': '/storage/emulated/0',
      'bucket': null,
    })!;
    expect(contentOnly.uri, 'content://media/external/video/media/7');
    expect(contentOnly.folderName, 'Internal storage');
    expect(contentOnly.folderKey, '/storage/emulated/0');

    expect(VideoItem.fromAndroid({'name': 'nothing.mp4'}), isNull);
  });

  test('grouping, folder sorting and video sorting', () {
    final videos = [
      _video('b.mp4', 'Camera', size: 300, modified: 30),
      _video('a.mp4', 'Downloads', size: 100, modified: 50, durationMs: 9000),
      _video('c.mp4', 'Camera', size: 200, modified: 10, durationMs: 5000),
      _video('d.mp4', 'Camera', size: 50, modified: 20),
    ];
    final folders = groupByFolder(videos);
    expect(folders.map((f) => f.name), ['Camera', 'Downloads']);
    final camera = folders.first;
    expect(camera.videos.length, 3);
    expect(camera.totalSize, 550);
    expect(camera.latestModified, 30);
    expect(camera.newest(2).map((v) => v.name), ['b.mp4', 'd.mp4']);

    expect(sortFolders(folders, FolderSort.recent).map((f) => f.name), ['Downloads', 'Camera']);
    expect(sortFolders(folders, FolderSort.count).map((f) => f.name), ['Camera', 'Downloads']);
    expect(sortFolders(folders, FolderSort.name).map((f) => f.name), ['Camera', 'Downloads']);

    expect(sortVideos(camera.videos, VideoSort.newest).map((v) => v.name), ['b.mp4', 'd.mp4', 'c.mp4']);
    expect(sortVideos(camera.videos, VideoSort.oldest).map((v) => v.name), ['c.mp4', 'd.mp4', 'b.mp4']);
    expect(sortVideos(camera.videos, VideoSort.largest).map((v) => v.name), ['b.mp4', 'c.mp4', 'd.mp4']);
    expect(sortVideos(camera.videos, VideoSort.name).map((v) => v.name), ['b.mp4', 'c.mp4', 'd.mp4']);
    expect(sortVideos(videos, VideoSort.longest).first.name, 'a.mp4');
  });

  test('search matches every word in the name or folder', () {
    final videos = [
      _video('Holiday Goa.mp4', 'Camera'),
      _video('Interview.mp4', 'Downloads'),
      _video('Goa beach.mp4', 'WhatsApp Video'),
    ];
    expect(searchVideos(videos, 'goa').map((v) => v.name), ['Holiday Goa.mp4', 'Goa beach.mp4']);
    expect(searchVideos(videos, 'goa whatsapp').map((v) => v.name), ['Goa beach.mp4']);
    expect(searchVideos(videos, '   '), isEmpty);
  });

  test('labels', () {
    expect(formatSize(0), '');
    expect(formatSize(500), '500 B');
    expect(formatSize(1536), '1.5 KB');
    expect(formatSize(10 * 1024), '10 KB');
    expect(formatSize(820 * 1024 * 1024), '820 MB');
    expect(formatSize(2 * 1024 * 1024 * 1024), '2 GB');
    expect(formatSize(1288490188), '1.2 GB');

    expect(formatClock(0), '');
    expect(formatClock(245000), '4:05');
    expect(formatClock(3723000), '1:02:03');

    expect(formatTotalDuration(48 * 60000), '48 min');
    expect(formatTotalDuration(432 * 60000), '7 h 12 min');
    expect(formatTotalDuration(120 * 60000), '2 h');
    expect(formatTotalDuration(30000), 'under a minute');

    expect(qualityLabel(3840, 2160), '4K');
    expect(qualityLabel(2560, 1440), '1440p');
    expect(qualityLabel(1920, 1080), '1080p');
    expect(qualityLabel(1080, 1920), '1080p');
    expect(qualityLabel(1280, 720), '720p');
    expect(qualityLabel(854, 480), '480p');
    expect(qualityLabel(640, 360), '360p');
    expect(qualityLabel(0, 0), isNull);

    expect(stripExtension('Movie.Name.2020.mkv'), 'Movie.Name.2020');
    expect(extensionOf('clip.MP4'), 'mp4');
    expect(extensionOf('README'), '');
  });

  test('relative dates', () {
    final now = DateTime(2026, 12, 17, 15);
    expect(relativeDate(0, now), '');
    expect(relativeDate(_epoch(DateTime(2026, 12, 17, 9)), now), 'Today');
    expect(relativeDate(_epoch(DateTime(2026, 12, 16, 23)), now), 'Yesterday');
    expect(relativeDate(_epoch(DateTime(2026, 12, 14, 12)), now), '3 days ago');
    expect(relativeDate(_epoch(DateTime(2026, 12, 7, 12)), now), 'Last week');
    expect(relativeDate(_epoch(DateTime(2026, 12, 1, 12)), now), '2 weeks ago');
    expect(relativeDate(_epoch(DateTime(2026, 11, 2, 12)), now), '2 Nov');
    expect(relativeDate(_epoch(DateTime(2024, 3, 12, 12)), now), '12 Mar 2024');
  });

  test('folder paths read like a file manager', () {
    expect(displayFolderPath(''), 'Internal storage');
    expect(displayFolderPath('/storage/emulated/0'), 'Internal storage');
    expect(displayFolderPath('/storage/emulated/0/Movies/Telegram'), 'Internal storage/Movies/Telegram');
    expect(displayFolderPath('/storage/1A2B-3C4D'), 'SD card');
    expect(displayFolderPath('/storage/1A2B-3C4D/DCIM/Camera'), 'SD card/DCIM/Camera');
    expect(displayFolderPath('/Users/me/Movies', home: '/Users/me'), '~/Movies');
    expect(displayFolderPath('/other/place'), '/other/place');
    expect(folderLabel('/storage/emulated/0'), 'Internal storage');
    expect(folderLabel('/storage/emulated/0/Movies'), 'Movies');
  });

  test('new videos are recent and unplayed', () {
    final now = DateTime(2026, 12, 17, 12);
    final fresh = _video('new.mp4', 'Camera', added: _epoch(now) - 86400);
    final old = _video('old.mp4', 'Camera', added: _epoch(now) - 5 * 86400);
    expect(isNewVideo(fresh, now, played: false), isTrue);
    expect(isNewVideo(fresh, now, played: true), isFalse);
    expect(isNewVideo(old, now, played: false), isFalse);
  });

  test('playlist window for huge folders', () {
    expect(playlistWindow(10, 3), (0, 10, 3));
    expect(playlistWindow(1000, 10), (0, 500, 10));
    expect(playlistWindow(1000, 990), (500, 1000, 490));
    expect(playlistWindow(1000, 600), (350, 850, 250));
  });
}
