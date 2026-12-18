// Renders the library and settings screens to PNG files for design review.
// Not part of `flutter test test`; run with:
//   flutter test screenshots/screens_test.dart --update-goldens --dart-define=SHOT_DIR=after
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flexplayer/app_theme.dart';
import 'package:flexplayer/library/library_model.dart';
import 'package:flexplayer/library/library_store.dart';
import 'package:flexplayer/library/library_view.dart';
import 'package:flexplayer/library/media_source.dart';
import 'package:flexplayer/settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _dir = String.fromEnvironment('SHOT_DIR', defaultValue: 'after');

class _Source implements MediaSource {
  @override
  bool get canDelete => false;

  @override
  Future<List<VideoItem>> delete(List<VideoItem> items) async => const [];

  _Source(this.videos, {this.granted = true, this.thumbs = const {}});
  final List<VideoItem> videos;
  final bool granted;
  final Map<String, Uint8List> thumbs;
  @override
  bool get canRequestAccess => true;
  @override
  bool get hasThumbnails => thumbs.isNotEmpty;
  @override
  List<String> get roots => const [];
  @override
  Future<LibraryAccess> access() async => granted ? LibraryAccess.granted : LibraryAccess.denied;
  @override
  Future<LibraryAccess> requestAccess() async => access();
  @override
  Future<bool> openSettings() async => false;
  @override
  Future<List<VideoItem>> scan() async => videos;
  @override
  Future<Uint8List?> thumbnail(VideoItem item, int width) async => thumbs[item.uri];
}

VideoItem _v(String name, String folder, int daysAgo, int minutes) => VideoItem(
      uri: '/storage/emulated/0/$folder/$name',
      name: name,
      folderKey: folder,
      folderName: folder,
      folderPath: '/storage/emulated/0/$folder',
      size: 1024 * 1024 * (200 + minutes * 7),
      modified: DateTime.now().subtract(Duration(days: daysAgo)).millisecondsSinceEpoch ~/ 1000,
      durationMs: minutes * 60000,
      width: 1920,
      height: 1080,
    );

final _videos = [
  _v('Mountain trip 4K.mp4', 'Camera', 1, 12),
  _v('Birthday dinner.mp4', 'Camera', 3, 8),
  _v('Sunset timelapse.mov', 'Camera', 9, 3),
  _v('Interstellar (2014).mkv', 'Movies', 20, 169),
  _v('Arrival (2016).mkv', 'Movies', 40, 116),
  _v('Dune Part Two.mkv', 'Movies', 5, 166),
  _v('Flutter talk.webm', 'Downloads', 2, 42),
  _v('Lecture 07 - Spark joins.mp4', 'Courses', 6, 55),
  _v('Lecture 08 - Window functions.mp4', 'Courses', 4, 61),
  _v('Screen recording 2026-12-01.mp4', 'Screen recordings', 17, 4),
];

Future<void> _fonts() async {
  final cache = '${Platform.environment['FLUTTER_ROOT'] ?? '/opt/sdk/flutter'}/bin/cache/artifacts/material_fonts';
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final f in files) {
      final bytes = File('$cache/$f').readAsBytesSync();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  }

  await load('Roboto', [
    'Roboto-Regular.ttf',
    'Roboto-Medium.ttf',
    'Roboto-Bold.ttf',
    'Roboto-Light.ttf',
    'Roboto-Black.ttf',
  ]);
  await load('MaterialIcons', ['MaterialIcons-Regular.otf']);
}

/// A gradient "frame" so thumbnails look like real videos.
Future<Uint8List> _thumb(int seed) async {
  const palettes = [
    [Color(0xFF0F2027), Color(0xFF2C5364), Color(0xFFF7B267)],
    [Color(0xFF3A1C71), Color(0xFFD76D77), Color(0xFFFFAF7B)],
    [Color(0xFF134E5E), Color(0xFF71B280), Color(0xFFE8F5C8)],
    [Color(0xFF000428), Color(0xFF004E92), Color(0xFF8FD3FE)],
    [Color(0xFF42275A), Color(0xFF734B6D), Color(0xFFF2C6DE)],
  ];
  final p = palettes[seed % palettes.length];
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  const size = Size(320, 180);
  canvas.drawRect(
    Offset.zero & size,
    Paint()
      ..shader = ui.Gradient.linear(Offset.zero, Offset(size.width, size.height), [p[0], p[1]]),
  );
  canvas.drawCircle(Offset(80.0 + seed * 37 % 200, 60), 28, Paint()..color = p[2].withValues(alpha: 0.85));
  final path = Path()
    ..moveTo(0, 180)
    ..lineTo(90, 110)
    ..lineTo(160, 150)
    ..lineTo(240, 90)
    ..lineTo(320, 140)
    ..lineTo(320, 180)
    ..close();
  canvas.drawPath(path, Paint()..color = Colors.black.withValues(alpha: 0.45));
  final image = await recorder.endRecording().toImage(320, 180);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _shot(WidgetTester tester, Size size, String name, Widget home,
    {Future<void> Function()? then}) async {
  tester.view.physicalSize = size * 2;
  tester.view.devicePixelRatio = 2;
  await tester.pumpWidget(MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: FlexTheme.dark,
    home: home,
  ));
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  await _settle(tester);
  if (then != null) {
    await then();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await _settle(tester);
  }
  // Let decoded thumbnail images land.
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
  await _settle(tester);
  await expectLater(find.byType(MaterialApp), matchesGoldenFile('$_dir/$name.png'));
  await tester.pumpWidget(const SizedBox());
}

Widget _library(MediaSource source) => Scaffold(
      body: LibraryView(
        source: source,
        onPlay: (_, __, ___) {},
        onOpenFiles: () {},
        onOpenStream: () {},
        onOnlineSubtitles: () {},
        onNavigationChanged: () {},
        onOpenNetwork: () {},
        onOpenSettings: () {},
      ),
    );

void main() {
  setUpAll(_fonts);

  const phone = Size(412, 900);
  const desktop = Size(1280, 800);

  testWidgets('screens', (tester) async {
    debugDisableShadows = false;
    final thumbs = <String, Uint8List>{};
    await tester.runAsync(() async {
      for (var i = 0; i < _videos.length; i++) {
        thumbs[_videos[i].uri] = await _thumb(i);
      }
    });
    final now = DateTime.now().millisecondsSinceEpoch;
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues({
      'resume:${_videos[3].uri}': 3600,
      'played:${_videos[3].uri}': now - 1000,
      'resume:${_videos[7].uri}': 1200,
      'played:${_videos[7].uri}': now - 5000,
      'resume:${_videos[6].uri}': 600,
      'played:${_videos[6].uri}': now - 9000,
    });
    final source = _Source(_videos, thumbs: thumbs);

    await _shot(tester, phone, 'library_phone', _library(source));
    await _shot(tester, desktop, 'library_desktop', _library(source));
    await _shot(tester, phone, 'folder_phone', _library(source), then: () async {
      await tester.tap(find.text('Movies').first);
    });
    await _shot(tester, desktop, 'folder_desktop', _library(source), then: () async {
      await tester.tap(find.text('Movies').first);
    });
    await _shot(tester, phone, 'empty_phone', _library(_Source(const [])));
    await _shot(tester, phone, 'permission_phone', _library(_Source(const [], granted: false)));

    final prefs = await SharedPreferences.getInstance();
    await _shot(
        tester,
        phone,
        'settings_phone',
        SettingsPage(
          store: LibraryStore(prefs),
          version: '1.7.0',
          onHttpDisabled: () async {},
          onLibraryChanged: () {},
          onPlaybackSettings: () {},
          onOnlineSubtitles: () {},
          onClearCache: () async {},
        ));
    tester.view.reset();
    debugDisableShadows = true;
  });
}
