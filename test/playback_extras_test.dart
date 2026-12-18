import 'package:flutter_test/flutter_test.dart';
import 'package:flexplayer/playback_extras.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('equalizer', () {
    test('flat means no filter at all', () {
      expect(equalizerFilter(kEqPresets['Flat']!), '');
      expect(equalizerFilter([0.01, 0, 0, 0, -0.02]), '');
    });

    test('boosts become equalizer bands, lowered by half the top boost against clipping', () {
      expect(
        equalizerFilter(kEqPresets['Bass boost']!),
        'lavfi=[equalizer=f=60:t=o:w=2:g=3,equalizer=f=230:t=o:w=1.5:g=1,'
        'equalizer=f=910:t=o:w=1.5:g=-3,equalizer=f=3600:t=o:w=1.5:g=-3,equalizer=f=14000:t=o:w=2:g=-3]',
      );
      expect(equalizerFilter([-2.5, 0, 0, 0, 0]), 'lavfi=[equalizer=f=60:t=o:w=2:g=-2.5]', reason: 'cuts need no headroom');
      expect(equalizerFilter(kEqPresets['Cinema']!), isNot(contains('volume')), reason: 'only the equalizer filter is used');
    });

    test('every preset has one gain per band', () {
      for (final p in kEqPresets.values) {
        expect(p.length, kEqBands.length);
      }
    });
  });

  group('subtitle style', () {
    test('maps to mpv options', () {
      const style = SubtitleStyle(scale: 1.5, color: 0xFFFFEB3B, background: true, lift: 10);
      expect(style.mpvProperties(), {
        'sub-scale': '1.50',
        'sub-color': '#FFFFEB3B',
        'sub-pos': '90',
        'sub-back-color': '#99000000',
        'sub-shadow-offset': '4',
        'sub-border-size': '0',
        'sub-ass-force-style': '',
      });
      expect(const SubtitleStyle().mpvProperties()['sub-back-color'], '#00000000', reason: 'no box by default');
    });

    test('survives a round trip and clamps bad values', () {
      const style = SubtitleStyle(scale: 0.8, color: 0xFF80DEEA, background: true, lift: 25);
      expect(SubtitleStyle.fromJson(style.toJson()), style);
      final clamped = SubtitleStyle.fromJson({'scale': 9, 'lift': -5});
      expect((clamped.scale, clamped.lift), (2.5, 0));
      expect(SubtitleStyle.fromJson('garbage'), const SubtitleStyle());
    });
  });

  test('settings are remembered', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    PlayerSettings(prefs)
      ..hardwareDecoding = false
      ..backgroundPlay = true
      ..orientation = 'landscape'
      ..subtitleStyle = const SubtitleStyle(scale: 1.25)
      ..setEqualizer('Cinema', kEqPresets['Cinema']!);
    final again = PlayerSettings(prefs);
    expect(again.hardwareDecoding, isFalse);
    expect(again.backgroundPlay, isTrue);
    expect(again.orientation, 'landscape');
    expect(again.subtitleStyle.scale, 1.25);
    expect(again.eqPreset, 'Cinema');
    expect(again.eqGains, kEqPresets['Cinema']);
    expect(PlayerSettings(null).autoPip, isTrue, reason: 'defaults without storage');
  });

  group('bookmarks', () {
    test('kept in time order, near-duplicates replaced', () {
      var list = addBookmark(const [], const Bookmark(Duration(seconds: 30), 'b'));
      list = addBookmark(list, const Bookmark(Duration(seconds: 10), 'a'));
      list = addBookmark(list, const Bookmark(Duration(milliseconds: 30400), 'b2'));
      expect([for (final b in list) b.label], ['a', 'b2']);
    });

    test('stored per video', () async {
      SharedPreferences.setMockInitialValues({});
      final store = BookmarkStore(await SharedPreferences.getInstance());
      await store.add('/movies/a.mkv', const Bookmark(Duration(minutes: 5), 'Fight scene'));
      await store.add('/movies/a.mkv', const Bookmark(Duration(minutes: 1), 'Intro'));
      await store.add('/movies/b.mkv', const Bookmark(Duration(minutes: 2), 'Other'));
      expect([for (final b in store.load('/movies/a.mkv')) b.label], ['Intro', 'Fight scene']);
      await store.remove('/movies/a.mkv', const Duration(minutes: 1));
      expect(store.load('/movies/a.mkv').single.label, 'Fight scene');
      expect(store.load('/movies/b.mkv').length, 1);
      expect(store.load('/movies/none.mkv'), isEmpty);
    });
  });

  test('A-B repeat: A, then B, then off; B before A moves A', () {
    var loop = const AbLoop();
    loop = loop.next(const Duration(seconds: 10));
    expect((loop.a, loop.b, loop.active), (const Duration(seconds: 10), null, false));
    loop = loop.next(const Duration(seconds: 5));
    expect(loop.a, const Duration(seconds: 5), reason: 'earlier second press moves A');
    loop = loop.next(const Duration(seconds: 20));
    expect((loop.a, loop.b, loop.active), (const Duration(seconds: 5), const Duration(seconds: 20), true));
    expect(loop.next(const Duration(seconds: 25)).active, isFalse);
  });

  test('current chapter', () {
    const chapters = [Chapter(Duration.zero, 'Intro'), Chapter(Duration(minutes: 2), 'Act 1'), Chapter(Duration(minutes: 9), 'Credits')];
    expect(chapterAt(chapters, const Duration(seconds: 30)), 0);
    expect(chapterAt(chapters, const Duration(minutes: 2)), 1);
    expect(chapterAt(chapters, const Duration(minutes: 20)), 2);
    expect(chapterAt(const [], const Duration(minutes: 1)), -1);
  });

  testWidgets('sleep timer pauses after the time, or at the end of the video', (tester) async {
    var fired = 0;
    final timer = SleepTimer(onExpire: () => fired++);
    timer.start(const Duration(minutes: 15));
    expect(timer.active, isTrue);
    await tester.pump(const Duration(minutes: 14));
    expect(fired, 0);
    await tester.pump(const Duration(minutes: 1, seconds: 1));
    expect((fired, timer.active), (1, false));

    timer.startEndOfVideo();
    timer.checkEnd(const Duration(minutes: 1), const Duration(minutes: 2));
    expect(fired, 1);
    timer.checkEnd(const Duration(milliseconds: 119600), const Duration(minutes: 2));
    expect((fired, timer.active), (2, false));

    timer.start(const Duration(minutes: 30));
    timer.cancel();
    await tester.pump(const Duration(hours: 1));
    expect(fired, 2, reason: 'a cancelled timer never fires');
    expect(formatCountdown(const Duration(minutes: 12, seconds: 5)), '12:05');
  });
}
