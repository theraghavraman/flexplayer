import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show PlatformDispatcher;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'large_video_fixtures.g.dart';

/// 4K video on Android must be drawn at the size of the screen, keep its
/// proportions, keep playing, and still give full-size screenshots.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  Future<void> waitFor(WidgetTester tester, String what, Future<bool> Function() condition) async {
    final watch = Stopwatch()..start();
    while (watch.elapsed < const Duration(seconds: 60)) {
      if (await condition()) return;
      await tester.pump(const Duration(milliseconds: 100));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    fail('Timed out waiting for $what');
  }

  const sizes = {'landscape.mp4': Size(3840, 2160), 'portrait.mp4': Size(2160, 3840)};
  for (final entry in sizes.entries) {
    testWidgets('4K ${entry.key} is drawn at screen size', (tester) async {
      final video = entry.value;
      final screen = PlatformDispatcher.instance.displays.first.size;
      final directory = await Directory.systemTemp.createTemp('flexplayer-large-');
      final player = Player();
      final controller = VideoController(player);
      try {
        final file = await File('${directory.path}/${entry.key}')
            .writeAsBytes(base64Decode(largeVideoFixtures[entry.key]!));
        await tester.pumpWidget(MaterialApp(home: Scaffold(body: Video(controller: controller))));
        final native = player.platform! as NativePlayer;
        await native.setProperty('loop-file', 'inf');
        await player.open(Media(file.path));

        await waitFor(tester, 'the video size', () async => (controller.rect.value?.width ?? 0) > 1);
        final drawn = controller.rect.value!.size;
        // ignore: avoid_print
        print('large video: screen $screen, video $video, drawn $drawn');
        expect(drawn.width, lessThan(video.width), reason: 'drawn at full 4K');
        expect(drawn.longestSide, lessThanOrEqualTo(screen.longestSide + 1));
        expect(drawn.shortestSide, lessThanOrEqualTo(screen.shortestSide + 1));
        expect(drawn.aspectRatio, closeTo(video.aspectRatio, 0.02));

        // The size the engine really draws at, not only the one we asked for.
        await waitFor(tester, 'the engine to draw at $drawn', () async =>
            await native.getProperty('osd-width') == '${drawn.width.toInt()}' &&
            await native.getProperty('osd-height') == '${drawn.height.toInt()}');

        await waitFor(tester, 'playback', () async => player.state.position.inMilliseconds >= 500);
        await player.seek(const Duration(seconds: 2));
        await waitFor(tester, 'playback after a seek',
            () async => player.state.position.inMilliseconds > 2200);
        await player.pause();

        final image = await player.screenshot(format: 'image/png');
        expect(image, isNotNull, reason: 'screenshot');
        final header = ByteData.sublistView(image!, 16, 24);
        expect(Size(header.getUint32(0).toDouble(), header.getUint32(4).toDouble()), video);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await player.dispose();
        await directory.delete(recursive: true);
      }
    }, skip: !Platform.isAndroid);
  }
}
