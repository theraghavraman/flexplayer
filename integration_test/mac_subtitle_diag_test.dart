// Temporary diagnostic: are subtitles drawn into the video frame on macOS
// with the app's own engine settings (libass on, hardware acceleration on,
// the default subtitle style)? Prints DIAG lines; not part of the suite.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:flexplayer/playback_extras.dart';
import 'package:flexplayer/safe_playback.dart';

import 'subtitle_fixtures.g.dart';

final _log = File('/tmp/fp-diag.txt');
void log(String line) {
  print(line);
  _log.writeAsStringSync('$line\n', mode: FileMode.append, flush: true);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  Future<void> settle(WidgetTester tester, Duration d) async {
    final w = Stopwatch()..start();
    while (w.elapsed < d) {
      await tester.pump(const Duration(milliseconds: 50));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  for (final style in [false, true]) { // style=true here means: break the disk cache like on Raghav's Mac
    for (final source in ['embedded', 'cues.srt']) {
      testWidgets('diag libass style=$style source=$source', (tester) async {
        log('DIAG start style=$style source=$source');
        final dir = await Directory.systemTemp.createTemp('fp-diag-');
        final paths = <String, String>{};
        for (final e in subtitleFixtures.entries) {
          paths[e.key] = (await File('${dir.path}/${e.key}').writeAsBytes(base64Decode(e.value))).path;
        }
        final player = Player(configuration: const PlayerConfiguration(libass: true, logLevel: MPVLogLevel.warn));
        final controller = VideoController(player,
            configuration: const VideoControllerConfiguration(enableHardwareAcceleration: false));
        try {
          await tester.pumpWidget(MaterialApp(
              home: Scaffold(body: Video(controller: controller, subtitleViewConfiguration: const SubtitleViewConfiguration(visible: false)))));
          await tester.pump();
          final native = player.platform! as NativePlayer;
          await applyPlaybackSafety(native);
          if (style) {
            await native.setProperty('demuxer-cache-dir', '/nonexistent-dir/cannot-create');
            log('DIAG cache-on-disk=${await native.getProperty('cache-on-disk')} dir=${await native.getProperty('demuxer-cache-dir')}');
            for (final e in const SubtitleStyle().mpvProperties().entries) {
              try {
                await native.setProperty(e.key, e.value);
                log('DIAG set ${e.key}=${e.value} -> ${await native.getProperty(e.key)}');
              } catch (err) {
                log('DIAG set ${e.key}=${e.value} FAILED $err');
              }
            }
          }
          await loadApprovedQueue(native, [Media(paths['subtitled.mkv']!)], 0);
          await settle(tester, const Duration(seconds: 3));
          await player.pause();
          if (source == 'embedded') {
            final t = player.state.tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no');
            log('DIAG tracks ${t.map((e) => e.id).toList()}');
            if (t.isNotEmpty) await player.setSubtitleTrack(t.first);
          } else {
            await player.setSubtitleTrack(SubtitleTrack.uri(paths[source]!, title: source));
          }
          final errs = <String>[];
          final logSub = player.stream.log.listen((l) => errs.add('${l.prefix}: ${l.text.trim()}'));
          await player.seek(const Duration(milliseconds: 1000));
          await settle(tester, const Duration(seconds: 2));
          for (final p in ['mpv-version', 'sid', 'sub-visibility', 'sub-text', 'sub-scale', 'sub-pos', 'sub-color', 'sub-font', 'osd-dimensions', 'vo', 'blend-subtitles', 'sub-ass', 'track-list/count']) {
            try {
              log('DIAG prop $p = ${await native.getProperty(p)}');
            } catch (err) {
              log('DIAG prop $p error $err');
            }
          }
          log('DIAG state.subtitle = ${player.state.subtitle}');
          await player.seek(const Duration(milliseconds: 2500));
          await settle(tester, const Duration(seconds: 2));
          log('DIAG at 2.5s sub-text = ${await native.getProperty('sub-text')}');
          await logSub.cancel();
          log('DIAG logs ${errs.take(10).toList()}');
          final withSubs = await player.screenshot(format: 'image/png', includeLibassSubtitles: true);
          final noSubs = await player.screenshot(format: 'image/png', includeLibassSubtitles: false);
          final same = withSubs != null && noSubs != null && withSubs.length == noSubs.length &&
              List.generate(withSubs.length, (i) => withSubs[i] == noSubs[i]).every((x) => x);
          log('DIAG screenshot withSubs=${withSubs?.length} noSubs=${noSubs?.length} identical=$same');
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          await player.dispose();
          await dir.delete(recursive: true);
        }
      });
    }
  }
}
