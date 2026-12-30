import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:flexplayer/main.dart' as app;
import 'package:flexplayer/native_bridge.dart';
import 'package:flexplayer/safe_playback.dart';
import 'fixtures.g.dart';

Future<void> waitFor(WidgetTester tester, bool Function() condition,
    {Duration timeout = const Duration(seconds: 20)}) async {
  final watch = Stopwatch()..start();
  while (!condition() && watch.elapsed < timeout) {
    await tester.pump(const Duration(milliseconds: 100));
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  expect(condition(), isTrue, reason: 'Condition timed out after $timeout');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  // The library may show a spinner while it scans, so pump for a while
  // instead of waiting for every animation to settle.
  Future<void> pumpFor(WidgetTester tester, Duration total) async {
    final watch = Stopwatch()..start();
    while (watch.elapsed < total) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('FlexPlayer library home and network dialog', (tester) async {
    await tester.pumpWidget(const app.FlexPlayerApp());
    await pumpFor(tester, const Duration(seconds: 2));
    expect(find.text('FlexPlayer'), findsWidgets);
    // Shown as a button when the library is empty or has no access,
    // otherwise in the "More options" menu.
    if (find.text('Open network stream').evaluate().isEmpty) {
      await tester.tap(find.byTooltip('More options'));
      await pumpFor(tester, const Duration(milliseconds: 800));
    }
    await tester.tap(find.text('Open network stream'));
    await pumpFor(tester, const Duration(milliseconds: 800));
    expect(find.widgetWithText(AlertDialog, 'Open network stream'), findsOneWidget);
    expect(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await pumpFor(tester, const Duration(milliseconds: 800));
    expect(find.byType(AlertDialog), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('an unreadable file shows a playback error instead of loading forever on Mac', (tester) async {
    final directory = await Directory.systemTemp.createTemp('flexplayer-invalid-');
    final file = await File('${directory.path}/invalid.mp4').writeAsString('not a media file');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(kNative, (call) async {
      if (call.method == 'getInitialMedia') {
        return [{'url': file.path, 'name': 'invalid.mp4'}];
      }
      return null;
    });
    try {
      await tester.pumpWidget(const app.FlexPlayerApp());
      final message = find.textContaining('Could not play this media.');
      await waitFor(tester, () => message.evaluate().isNotEmpty);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    } finally {
      messenger.setMockMethodCallHandler(kNative, null);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await directory.delete(recursive: true);
    }
  }, skip: !Platform.isMacOS);

  for (final entry in mediaFixtures.entries) {
    testWidgets('native playback ${entry.key}', (tester) async {
      final directory = await Directory.systemTemp.createTemp('flexplayer-qa-');
      final player = Player();
      final controller = VideoController(player,
          configuration: const VideoControllerConfiguration(enableHardwareAcceleration: false));
      try {
        final file = await File('${directory.path}/${entry.key}').writeAsBytes(base64Decode(entry.value));
        await tester.pumpWidget(MaterialApp(home: Scaffold(body: Video(controller: controller))));
        await tester.pump();
        final native = player.platform! as NativePlayer;
        await applyPlaybackSafety(native);
        await loadApprovedQueue(native, [Media(file.path)], 0);
        await waitFor(tester, () => player.state.position.inMilliseconds >= 250 && player.state.duration.inMilliseconds >= 2000);
        await player.pause();
        if (!audioOnlyFixtures.contains(entry.key)) {
          await waitFor(tester, () => (player.state.width ?? 0) > 0 && (player.state.height ?? 0) > 0);
          final image = await player.screenshot(format: 'image/png');
          expect(image, isNotNull, reason: 'Native video frame capture');
          expect(image!.length, greaterThan(8));
          expect(image.take(8).toList(), [137,80,78,71,13,10,26,10]);
        }
        if (entry.key == 'h264.mp4') {
          await player.seek(const Duration(seconds: 1));
          await waitFor(tester, () => (player.state.position.inMilliseconds - 1000).abs() < 350);
          await player.setRate(1.5);
          expect(player.state.rate, closeTo(1.5, 0.01));
          await player.play();
          await waitFor(tester, () => player.state.position.inMilliseconds > 1250);
        }
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await player.dispose();
        await directory.delete(recursive: true);
      }
    });
  }
}
