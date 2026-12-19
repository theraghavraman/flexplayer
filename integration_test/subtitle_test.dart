// Subtitle timing and recovery checks on the real media engine, with the
// synthetic fixtures from qa/subtitle_fixtures.py (cues at 0.5-1.5 s and
// 2.0-3.0 s). Run with: flutter test integration_test/subtitle_test.dart -d <device>
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:flexplayer/safe_playback.dart';

import 'subtitle_fixtures.g.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  Future<void> waitFor(WidgetTester tester, bool Function() condition, String what,
      {Duration timeout = const Duration(seconds: 15)}) async {
    final watch = Stopwatch()..start();
    while (!condition() && watch.elapsed < timeout) {
      await tester.pump(const Duration(milliseconds: 50));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(condition(), isTrue, reason: 'Timed out waiting for $what');
  }

  String shown(Player player) => player.state.subtitle.join('\n').trim();

  /// Seeks to [seconds] and checks the subtitle shown there ([text] null: none).
  Future<void> expectAt(WidgetTester tester, Player player, double seconds, String? text) async {
    final ms = (seconds * 1000).round();
    await player.seek(Duration(milliseconds: ms));
    await waitFor(tester, () => (player.state.position.inMilliseconds - ms).abs() < 300, 'seek to $seconds s');
    if (text == null) {
      await waitFor(tester, () => shown(player).isEmpty, 'no subtitle at $seconds s (showing "${shown(player)}")');
    } else {
      await waitFor(tester, () => shown(player).contains(text), '"$text" at $seconds s (showing "${shown(player)}")');
    }
  }

  late Directory directory;
  late Map<String, String> paths;

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('flexplayer-subs-');
    paths = {};
    for (final entry in subtitleFixtures.entries) {
      final file = await File('${directory.path}/${entry.key}').writeAsBytes(base64Decode(entry.value));
      paths[entry.key] = file.path;
    }
  });

  tearDownAll(() async {
    await directory.delete(recursive: true);
  });

  Future<void> withPlayer(WidgetTester tester, Future<void> Function(Player player, NativePlayer native) body) async {
    final player = Player();
    final controller = VideoController(player,
        configuration: const VideoControllerConfiguration(enableHardwareAcceleration: false));
    try {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: Video(controller: controller))));
      await tester.pump();
      final native = player.platform! as NativePlayer;
      await applyPlaybackSafety(native);
      await body(player, native);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await player.dispose();
    }
  }

  Future<void> open(WidgetTester tester, Player player, NativePlayer native) async {
    await loadApprovedQueue(native, [Media(paths['subtitled.mkv']!)], 0);
    await waitFor(tester, () => player.state.duration.inMilliseconds >= 3500, 'the clip to open');
    await player.pause();
  }

  testWidgets('embedded SRT: cue boundaries, offset, track off', (tester) async {
    await withPlayer(tester, (player, native) async {
      await open(tester, player, native);
      await waitFor(tester, () => player.state.tracks.subtitle.any((t) => t.id != 'auto' && t.id != 'no'),
          'the embedded subtitle track');
      final embedded = player.state.tracks.subtitle.firstWhere((t) => t.id != 'auto' && t.id != 'no');
      await player.setSubtitleTrack(embedded);
      await expectAt(tester, player, 1.0, 'Ünïcødé');
      await expectAt(tester, player, 1.8, null);
      await expectAt(tester, player, 2.5, '日本語');
      await expectAt(tester, player, 3.5, null);
      // Backwards seek shows the earlier cue again.
      await expectAt(tester, player, 0.8, 'First cue');

      // A +1 s offset moves the first cue to 1.5-2.5 s.
      await native.setProperty('sub-delay', '1.0');
      await expectAt(tester, player, 1.0, null);
      await expectAt(tester, player, 2.2, 'First cue');
      await native.setProperty('sub-delay', '0');
      await expectAt(tester, player, 1.0, 'First cue');

      await player.setSubtitleTrack(SubtitleTrack.no());
      await expectAt(tester, player, 1.0, null);
    });
  });

  for (final name in ['cues.srt', 'cues.vtt', 'cues.ass']) {
    testWidgets('external $name: Unicode cues at the right times', (tester) async {
      await withPlayer(tester, (player, native) async {
        await open(tester, player, native);
        await player.setSubtitleTrack(SubtitleTrack.uri(paths[name]!, title: name));
        await expectAt(tester, player, 1.0, 'Ünïcødé');
        await expectAt(tester, player, 1.8, null);
        await expectAt(tester, player, 2.5, '日本語');
      });
    });
  }

  testWidgets('subtitles stay in step at 2x speed', (tester) async {
    await withPlayer(tester, (player, native) async {
      await open(tester, player, native);
      await player.setSubtitleTrack(SubtitleTrack.uri(paths['cues.srt']!));
      await player.seek(Duration.zero);
      await player.setRate(2.0);
      await player.play();
      await waitFor(tester, () => shown(player).contains('日本語'), 'the second cue while playing at 2x');
      final at = player.state.position.inMilliseconds;
      expect(at, inInclusiveRange(1900, 3100), reason: 'second cue shown at $at ms');
      await player.pause();
    });
  });

  testWidgets('an unreadable file leaves the player usable', (tester) async {
    await withPlayer(tester, (player, native) async {
      final broken = await File('${directory.path}/broken.mp4').writeAsBytes(List<int>.generate(4096, (i) => i * 7 % 251));
      final errors = <String>[];
      final sub = player.stream.error.listen(errors.add);
      try {
        await loadApprovedQueue(native, [Media(broken.path)], 0);
        await waitFor(tester, () => errors.isNotEmpty || player.state.completed, 'the engine to reject the file');
        expect(player.state.duration, Duration.zero);
        // The next file plays normally.
        await loadApprovedQueue(native, [Media(paths['subtitled.mkv']!)], 0);
        await waitFor(tester, () => player.state.position.inMilliseconds >= 300, 'playback after the error');
      } finally {
        await sub.cancel();
      }
    });
  });
}
