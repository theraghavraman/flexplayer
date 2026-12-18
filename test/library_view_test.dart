import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flexplayer/app_theme.dart';
import 'package:flexplayer/library/library_model.dart';
import 'package:flexplayer/library/library_store.dart';
import 'package:flexplayer/library/library_view.dart';
import 'package:flexplayer/library/media_source.dart';
import 'package:flexplayer/playback_policy.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A MediaSource with fixed videos and no thumbnails.
class _FakeSource implements MediaSource {
  _FakeSource(this.videos, {this.granted = true});

  final List<VideoItem> videos;
  bool granted;
  int requests = 0;
  int scans = 0;
  bool failScan = false;
  final List<List<VideoItem>> deleteCalls = [];

  @override
  bool get canDelete => true;

  @override
  Future<List<VideoItem>> delete(List<VideoItem> items) async {
    deleteCalls.add(items);
    videos.removeWhere((v) => items.any((i) => i.uri == v.uri));
    return items;
  }

  @override
  bool get canRequestAccess => true;

  @override
  bool get hasThumbnails => false;

  @override
  List<String> get roots => const [];

  @override
  Future<LibraryAccess> access() async => granted ? LibraryAccess.granted : LibraryAccess.denied;

  @override
  Future<LibraryAccess> requestAccess() async {
    requests++;
    return access();
  }

  @override
  Future<bool> openSettings() async => false;

  @override
  Future<List<VideoItem>> scan() async {
    scans++;
    if (failScan) throw StateError('test scan failure');
    return videos;
  }

  @override
  Future<Uint8List?> thumbnail(VideoItem item, int width) async => null;
}

VideoItem _video(String name, String folder, int modified, {String? contentUri, int durationMs = 25 * 60000}) => VideoItem(
      uri: '/storage/emulated/0/$folder/$name',
      contentUri: contentUri,
      name: name,
      folderKey: folder,
      folderName: folder,
      folderPath: '/storage/emulated/0/$folder',
      size: 1024 * 1024 * 300,
      modified: modified,
      durationMs: durationMs,
      width: 1920,
      height: 1080,
    );

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  final videos = [
    _video('b.mp4', 'Camera', 300),
    _video('a.mp4', 'Downloads', 500),
    _video('c.mp4', 'Camera', 100),
    _video('d.mp4', 'Camera', 200),
  ];

  testWidgets('lists folders, opens one and plays from the chosen video', (tester) async {
    SharedPreferences.setMockInitialValues({
      'resume:/storage/emulated/0/Camera/b.mp4': 120,
      'played:/storage/emulated/0/Camera/b.mp4': 1000,
    });
    List<String>? playedNames;
    int? playedIndex;
    var navigation = 0;
    final key = GlobalKey<LibraryViewState>();
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(useMaterial3: true, brightness: Brightness.dark),
      home: Scaffold(
        body: LibraryView(
          key: key,
          source: _FakeSource(videos),
          onPlay: (list, index, fromStart) {
            playedNames = list.map((v) => v.name).toList();
            playedIndex = index;
          },
          onOpenFiles: () {},
          onOpenStream: () {},
          onOnlineSubtitles: () {},
          onNavigationChanged: () => navigation++,
        ),
      ),
    ));
    await _settle(tester);

    expect(find.text('FlexPlayer'), findsOneWidget);
    expect(find.text('4 videos in 2 folders'), findsOneWidget);
    expect(find.text('Continue watching'), findsOneWidget);
    expect(find.text('Folders'), findsOneWidget);
    expect(find.text('Downloads'), findsOneWidget);
    expect(key.currentState!.canPop, isTrue);

    // The home page has a search bar above the shortcuts, so on this short
    // test window the folder list starts below the fold.
    await tester.ensureVisible(find.text('Camera').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Camera').first);
    await _settle(tester);
    expect(find.text('Play all'), findsOneWidget);
    expect(key.currentState!.canPop, isFalse);
    expect(navigation, greaterThan(0));

    await tester.tap(find.text('d'));
    await tester.pump();
    expect(playedNames, ['b.mp4', 'd.mp4', 'c.mp4']);
    expect(playedIndex, 1);

    key.currentState!.handleBack();
    await _settle(tester);
    expect(key.currentState!.canPop, isTrue);
    expect(find.text('Play all'), findsNothing);

    // Grid view and the other sort orders build without layout errors.
    await tester.tap(find.text('Camera').first);
    await _settle(tester);
    await tester.tap(find.byTooltip('Show as grid'));
    await _settle(tester);
    expect(find.byTooltip('Show as list'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('without access the library explains and still offers files', (tester) async {
    SharedPreferences.setMockInitialValues({'library.asked': true});
    final source = _FakeSource(videos, granted: false);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: LibraryView(
          source: source,
          onPlay: (list, index, fromStart) {},
          onOpenFiles: () {},
          onOpenStream: () {},
          onOnlineSubtitles: () {},
          onNavigationChanged: () {},
        ),
      ),
    ));
    await _settle(tester);
    expect(find.text('Allow access'), findsOneWidget);
    expect(find.text('Open network stream'), findsOneWidget);
    expect(source.requests, 0);

    source.granted = true;
    await tester.tap(find.text('Allow access'));
    await _settle(tester);
    expect(source.requests, 1);
    expect(find.text('Folders'), findsOneWidget);
  });

  testWidgets('quick actions, search, and refresh work on a narrow phone', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 720);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final source = _FakeSource(videos);
    var files = 0;
    var streams = 0;
    await tester.pumpWidget(MaterialApp(
      theme: FlexTheme.dark,
      home: Scaffold(body: LibraryView(
        source: source,
        onPlay: (list, index, fromStart) {},
        onOpenFiles: () => files++,
        onOpenStream: () => streams++,
        onOnlineSubtitles: () {},
        onNavigationChanged: () {},
      )),
    ));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('library-open-files')));
    await tester.tap(find.byKey(const ValueKey('library-open-stream')));
    expect(files, 1);
    expect(streams, 1);
    await tester.tap(find.byTooltip('Refresh library'));
    await _settle(tester);
    expect(source.scans, 2);
    await tester.tap(find.byTooltip('Search videos'));
    await _settle(tester);
    await tester.enterText(find.byType(TextField), 'Downloads');
    await _settle(tester);
    expect(find.text('1 result'), findsOneWidget);
    expect(find.text('a'), findsOneWidget);
    await tester.tap(find.byTooltip('Clear search'));
    await _settle(tester);
    expect(find.text('Type part of a file or folder name.'), findsOneWidget);
    await tester.tap(find.byTooltip('Close search'));
    await _settle(tester);
    expect(find.text('Folders'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('revoked access closes a folder and hides old media', (tester) async {
    SharedPreferences.setMockInitialValues({'library.asked': true});
    final source = _FakeSource(videos);
    final key = GlobalKey<LibraryViewState>();
    await tester.pumpWidget(MaterialApp(
      theme: FlexTheme.dark,
      home: Scaffold(body: LibraryView(
        key: key,
        source: source,
        onPlay: (list, index, fromStart) {},
        onOpenFiles: () {},
        onOpenStream: () {},
        onOnlineSubtitles: () {},
        onNavigationChanged: () {},
      )),
    ));
    await _settle(tester);
    await tester.tap(find.text('Camera'));
    await _settle(tester);
    expect(key.currentState!.canPop, isFalse);
    source.granted = false;
    await key.currentState!.onAppResumed();
    await _settle(tester);
    expect(key.currentState!.canPop, isTrue);
    expect(find.text('Allow access'), findsOneWidget);
    expect(find.text('Play all'), findsNothing);
    source.granted = true;
    await key.currentState!.onAppResumed();
    await _settle(tester);
    expect(find.text('Folders'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed scan has a retry state instead of an empty library', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final source = _FakeSource(videos)..failScan = true;
    await tester.pumpWidget(MaterialApp(
      theme: FlexTheme.dark,
      home: Scaffold(body: LibraryView(
        source: source,
        onPlay: (list, index, fromStart) {},
        onOpenFiles: () {},
        onOpenStream: () {},
        onOnlineSubtitles: () {},
        onNavigationChanged: () {},
      )),
    ));
    await _settle(tester);
    expect(find.text('Library unavailable'), findsOneWidget);
    expect(find.text('No videos found'), findsNothing);
    source.failScan = false;
    await tester.tap(find.text('Try again'));
    await _settle(tester);
    expect(find.text('Folders'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('large desktop uses folder cards and exposes grid details', (tester) async {
    SharedPreferences.setMockInitialValues({'library.grid': true});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      theme: FlexTheme.dark,
      home: Scaffold(body: LibraryView(
        source: _FakeSource(videos),
        onPlay: (list, index, fromStart) {},
        onOpenFiles: () {},
        onOpenStream: () {},
        onOnlineSubtitles: () {},
        onNavigationChanged: () {},
      )),
    ));
    await _settle(tester);
    expect(tester.getCenter(find.text('Camera')).dy, tester.getCenter(find.text('Downloads')).dy);
    await tester.tap(find.text('Camera'));
    await _settle(tester);
    await tester.tap(find.byTooltip('Details for b'));
    await _settle(tester);
    expect(find.text('Play'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('deletes a video from the device and forgets it everywhere', (tester) async {
    final uri = '/storage/emulated/0/Camera/d.mp4';
    SharedPreferences.setMockInitialValues({
      'library.grid': true,
      'resume:$uri': 90,
      'played:$uri': 1000,
      'bookmarks:$uri': '[]',
    });
    final prefs = await SharedPreferences.getInstance();
    final store = LibraryStore(prefs);
    final withUris = [
      for (final v in videos) _video(v.name, v.folderKey, v.modified, contentUri: 'content://media/external/video/media/${v.name.hashCode}'),
    ];
    final target = withUris.firstWhere((v) => v.name == 'd.mp4');
    await store.toggleFavorite(target);
    await store.createPlaylist('Trip', [target, withUris.first]);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final source = _FakeSource(withUris);
    await tester.pumpWidget(MaterialApp(
      theme: FlexTheme.dark,
      home: Scaffold(body: LibraryView(
        source: source,
        onPlay: (list, index, fromStart) {},
        onOpenFiles: () {},
        onOpenStream: () {},
        onOnlineSubtitles: () {},
        onNavigationChanged: () {},
      )),
    ));
    await _settle(tester);
    // The video shows under Favorites and Continue watching; a long press opens its details.
    expect(find.text('d'), findsNWidgets(2));
    await tester.longPress(find.text('d').last);
    await _settle(tester);

    // Cancelling the question keeps the file.
    await tester.tap(find.byIcon(Icons.delete_outline_rounded));
    await _settle(tester);
    expect(find.text('Delete this video?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await _settle(tester);
    expect(source.deleteCalls, isEmpty);

    await tester.longPress(find.text('d').last);
    await _settle(tester);
    await tester.tap(find.byIcon(Icons.delete_outline_rounded));
    await _settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await _settle(tester);

    expect(source.deleteCalls.single.single.name, 'd.mp4');
    expect(find.text('d'), findsNothing);
    expect(find.text('3 videos in 2 folders'), findsOneWidget);
    expect(find.text('Deleted "d.mp4"'), findsOneWidget);
    expect(store.isFavorite(uri), isFalse);
    expect(store.playlists.single.items.map((i) => i.name), ['b.mp4']);
    expect(prefs.containsKey('resume:$uri'), isFalse);
    expect(prefs.containsKey('played:$uri'), isFalse);
    expect(prefs.containsKey('bookmarks:$uri'), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('files without a MediaStore entry offer no delete', (tester) async {
    SharedPreferences.setMockInitialValues({'library.grid': true});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      theme: FlexTheme.dark,
      home: Scaffold(body: LibraryView(
        source: _FakeSource(videos),
        onPlay: (list, index, fromStart) {},
        onOpenFiles: () {},
        onOpenStream: () {},
        onOnlineSubtitles: () {},
        onNavigationChanged: () {},
      )),
    ));
    await _settle(tester);
    await tester.tap(find.text('Camera'));
    await _settle(tester);
    await tester.tap(find.byTooltip('Details for b'));
    await _settle(tester);
    expect(find.text('Play'), findsOneWidget);
    expect(find.byIcon(Icons.delete_outline_rounded), findsNothing);
  });

  testWidgets('Continue watching lists only what playback would resume', (tester) async {
    String uri(String name) => '/storage/emulated/0/Clips/$name';
    SharedPreferences.setMockInitialValues({
      'resume:${uri('valid.mp4')}': 30,
      'resume:${uri('early.mp4')}': 10,
      'resume:${uri('ending.mp4')}': 110,
      'resume:${uri('unsized.mp4')}': 10,
    });
    final prefs = await SharedPreferences.getInstance();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      theme: FlexTheme.dark,
      home: Scaffold(body: LibraryView(
        source: _FakeSource([
          _video('valid.mp4', 'Clips', 400, durationMs: 120000),
          _video('early.mp4', 'Clips', 300, durationMs: 120000),
          _video('ending.mp4', 'Clips', 200, durationMs: 120000),
          // No duration from the scan: any saved position still counts.
          _video('unsized.mp4', 'Clips', 100, durationMs: 0),
        ]),
        onPlay: (list, index, fromStart) {},
        onOpenFiles: () {},
        onOpenStream: () {},
        onOnlineSubtitles: () {},
        onNavigationChanged: () {},
      )),
    ));
    await _settle(tester);
    expect(shouldResume(30, 120), isTrue);
    expect(shouldResume(10, 120), isFalse);
    expect(shouldResume(110, 120), isFalse);
    expect(find.text('Continue watching'), findsOneWidget);
    expect(find.text('valid'), findsOneWidget);
    expect(find.text('unsized'), findsOneWidget);
    expect(find.text('early'), findsNothing);
    expect(find.text('ending'), findsNothing);
    // Hiding an entry leaves its saved position alone.
    expect(prefs.getInt('resume:${uri('early.mp4')}'), 10);
    expect(prefs.getInt('resume:${uri('ending.mp4')}'), 110);
    expect(tester.takeException(), isNull);
  });

}
