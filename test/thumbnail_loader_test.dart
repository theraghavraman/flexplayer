import 'dart:typed_data';

import 'package:flexplayer/library/library_model.dart';
import 'package:flexplayer/library/media_source.dart';
import 'package:flutter_test/flutter_test.dart';

class _Source implements MediaSource {
  @override
  bool get canDelete => false;

  @override
  Future<List<VideoItem>> delete(List<VideoItem> items) async => const [];

  int calls = 0;
  bool fail = true;
  @override
  bool get hasThumbnails => true;
  @override
  bool get canRequestAccess => false;
  @override
  List<String> get roots => const [];
  @override
  Future<LibraryAccess> access() async => LibraryAccess.granted;
  @override
  Future<LibraryAccess> requestAccess() => access();
  @override
  Future<bool> openSettings() async => false;
  @override
  Future<List<VideoItem>> scan() async => const [];
  @override
  Future<Uint8List?> thumbnail(VideoItem item, int width) {
    calls++;
    if (fail) throw StateError('synchronous thumbnail failure');
    return Future.value(Uint8List.fromList([1, 2, 3]));
  }
}

void main() {
  const item = VideoItem(uri: '/clips/a.mp4', name: 'a.mp4', folderKey: 'clips', folderName: 'clips', folderPath: '/clips');
  test('synchronous failure does not strand the thumbnail queue', () async {
    final source = _Source();
    final loader = ThumbnailLoader(source);
    expect(await loader.load(item), isNull);
    // Allow the completion handler to release the failed job.
    await Future<void>.delayed(Duration.zero);
    source.fail = false;
    expect(await loader.load(item), [1, 2, 3]);
    expect(loader.cached(item), [1, 2, 3]);
    expect(source.calls, 2);
  });
}
