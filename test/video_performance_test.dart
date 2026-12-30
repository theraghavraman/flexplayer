import 'package:flexplayer/video_performance.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit_video/media_kit_video.dart';

void main() {
  group('fitVideoSize', () {
    test('shrinks 4K and 8K to the window and keeps the proportions', () {
      expect(fitVideoSize(3840, 2160, 1600, 1200), (width: 1600, height: 900));
      expect(fitVideoSize(7680, 4320, 2560, 1664), (width: 2560, height: 1440));
      expect(fitVideoSize(2160, 3840, 1600, 1200), (width: 675, height: 1200));
    });
    test('never enlarges', () {
      expect(fitVideoSize(1920, 1080, 2560, 1664), isNull);
      expect(fitVideoSize(2560, 1440, 2560, 1440), isNull);
    });
    test('phones may turn, so the larger fit is used', () {
      expect(fitVideoSize(3840, 2160, 1080, 2400), (width: 1080, height: 608));
      expect(fitVideoSize(3840, 2160, 1080, 2400, eitherWay: true), (width: 1920, height: 1080));
      expect(fitVideoSize(2160, 3840, 2400, 1080, eitherWay: true), (width: 1080, height: 1920));
      expect(fitVideoSize(1920, 1080, 1080, 2400, eitherWay: true), isNull);
    });
    test('ignores sizes that are not known yet', () {
      expect(fitVideoSize(0, 0, 1600, 1200), isNull);
      expect(fitVideoSize(3840, 2160, 0, 0), isNull);
    });
  });

  group('SmoothnessMonitor', () {
    bool feed(SmoothnessMonitor m, double drops) => m.check(drops: drops, seconds: 2, fps: 60);

    test('speaks up once after three bad checks in a row', () {
      final m = SmoothnessMonitor();
      expect([for (final d in [0.0, 30.0, 60.0, 90.0, 120.0]) feed(m, d)], [false, false, false, true, false]);
    });
    test('stays quiet about one hitch or a few lost frames', () {
      final m = SmoothnessMonitor();
      expect([for (final d in [0.0, 40.0, 41.0, 80.0, 81.0, 85.0, 90.0]) feed(m, d)], everyElement(isFalse));
    });
    test('seeks, pauses and new videos start over', () {
      final m = SmoothnessMonitor();
      for (final d in [0.0, 30.0, 60.0]) {
        feed(m, d);
      }
      m.skip();
      expect(feed(m, 500), isFalse);
      expect(feed(m, 530), isFalse);
      m.reset();
      expect([for (final d in [0.0, 30.0, 60.0, 90.0]) feed(m, d)].last, isTrue);
    });
    test('a counter reset starts a fresh run of dropped frames', () {
      final m = SmoothnessMonitor();
      expect([for (final d in [0.0, 30.0, 60.0, 0.0, 30.0, 60.0, 90.0]) feed(m, d)],
          [false, false, false, false, false, false, true]);
    });
    test('an unavailable frame rate discards the previous baseline', () {
      final m = SmoothnessMonitor();
      feed(m, 0);
      feed(m, 30);
      feed(m, 60);
      expect(m.check(drops: 90, seconds: 2, fps: 0), isFalse);
      expect([for (final d in [120.0, 150.0, 180.0, 210.0]) feed(m, d)], [false, false, false, true]);
    });
  });

  test('messages name the video and the way out', () {
    expect(stutterMessage(software: true, hardwareAllowed: false, codec: 'hevc', height: 2160),
        'This 4K HEVC video needs hardware decoding to play smoothly');
    expect(stutterMessage(software: true, hardwareAllowed: true, codec: 'libdav1d', height: 4320),
        'This device has no hardware decoder for this 8K AV1 video, so it may stutter');
    expect(stutterMessage(software: false, hardwareAllowed: true, codec: 'theora', height: 720),
        'This video is too heavy for this device to play smoothly');
  });
}
