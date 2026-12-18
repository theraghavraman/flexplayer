import 'package:flutter_test/flutter_test.dart';
import 'package:flexplayer/playback_policy.dart';

void main() {
  test('supported URLs', () {
    for (final u in ['https://example.com/video.mp4', 'rtsp://192.0.2.1/live', 'rtmp://example.com/live', 'srt://example.com:1234', 'udp://239.1.1.1:1234', 'ftp://example.com/file']) {
      expect(isSupportedNetworkUrl(u), isTrue, reason: u);
    }
  });
  test('plain HTTP requires explicit opt-in', () {
    const url = 'http://localhost:8080/video.mp4';
    expect(isSupportedNetworkUrl(url), isFalse);
    expect(isSupportedNetworkUrl(url, allowHttp: true), isTrue);
    expect(webUri('file:///tmp/example.mp4', allowHttp: true), isNull);
  });

  test('local playback accepts filesystem and Android content paths', () {
    expect(isLocalMedia('/Movies/A Film.mp4'), isTrue);
    expect(isLocalMedia('file:///Movies/A%20Film.mp4'), isTrue);
    expect(isLocalMedia('content://media/video/1'), isTrue);
    expect(isLocalMedia('//server/share/film.mp4'), isFalse);
    expect(isLocalMedia('file://server/share/film.mp4'), isFalse);
    expect(isLocalMedia('fd://3'), isFalse);
  });

  test('Windows drive paths are local only on Windows', () {
    expect(isLocalMedia(r'C:\Videos\A Film.mkv', windows: true), isTrue);
    expect(isLocalMedia('D:/Videos/film.mp4', windows: true), isTrue);
    expect(isLocalMedia(r'\\server\share\film.mp4', windows: true), isFalse);
    expect(isLocalMedia('C:film.mp4', windows: true), isFalse);
    expect(isLocalMedia(r'C:\Videos\A Film.mkv', windows: false), isFalse);
  });

  test('invalid and local URLs rejected', () {
    for (final u in ['', 'not a URL', 'https://', 'file:///tmp/video.mp4', 'content://media/video', 'javascript:alert(1)', 'fd://3', 'https://bad host/video']) {
      expect(isSupportedNetworkUrl(u), isFalse, reason: u);
    }
  });
  test('resume boundaries', () {
    expect(shouldResume(11, 60), isTrue);
    expect(shouldResume(10, 60), isFalse);
    expect(shouldResume(44, 60), isTrue);
    expect(shouldResume(45, 60), isFalse);
    expect(shouldResume(20, 59), isFalse);
    expect(shouldResume(-1, 120), isFalse);
    expect(shouldResume(300, 120), isFalse);
  });
  test('clear completed history only', () {
    expect(shouldClearResume(105, 120), isTrue);
    expect(shouldClearResume(104, 120), isFalse);
    expect(shouldClearResume(0, 0), isFalse);
    expect(shouldClearResume(58, 59), isFalse);
  });
  test('screenshot file names are safe for MediaStore and Finder', () {
    final now = DateTime(2026, 12, 17, 18, 4, 5);
    expect(screenshotFileName('My Movie (2026) [4K].mkv', const Duration(hours: 1, minutes: 2, seconds: 3), now),
        'FlexPlayer_My_Movie_2026_4K_01-02-03_20261217-180405.png');
    expect(screenshotFileName('', Duration.zero, now), 'FlexPlayer_00-00-00_20261217-180405.png');
    expect(screenshotFileName('../../etc/passwd', Duration.zero, now), 'FlexPlayer_etc_passwd_00-00-00_20261217-180405.png');
    expect(screenshotFileName('Ünïcödé 映画.mp4', const Duration(seconds: 75), now), 'FlexPlayer_n_c_d_00-01-15_20261217-180405.png');
    final long = screenshotFileName('a' * 200, Duration.zero, now);
    expect(long.length, lessThan(90));
    for (final name in [long, screenshotFileName('https://x.example/live/stream.m3u8?token=1', Duration.zero, now)]) {
      expect(RegExp(r'^[A-Za-z0-9_-]+\.png$').hasMatch(name), isTrue, reason: name);
    }
  });

  test('same-second screenshots get unique names instead of overwriting', () {
    final taken = <String>{};
    String next() {
      final name = uniqueScreenshotName('FlexPlayer_00-00-00_20261217-180405.png', taken.contains);
      taken.add(name);
      return name;
    }
    expect(next(), 'FlexPlayer_00-00-00_20261217-180405.png');
    expect(next(), 'FlexPlayer_00-00-00_20261217-180405_2.png');
    expect(next(), 'FlexPlayer_00-00-00_20261217-180405_3.png');
    for (final name in taken) {
      expect(RegExp(r'^[A-Za-z0-9_-]+\.png$').hasMatch(name), isTrue, reason: name);
    }
  });
}
