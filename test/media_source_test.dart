import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flexplayer/library/library_model.dart';
import 'package:flexplayer/library/media_source.dart';
import 'package:flexplayer/native_bridge.dart';

List<int> _packets(int stride, int offset, int count) {
  final bytes = List<int>.filled(stride * count, 0xFF);
  for (var i = 0; i < count; i++) {
    bytes[i * stride + offset] = 0x47;
  }
  return bytes;
}

void main() {
  test('MPEG transport streams are recognised, TypeScript files are not', () {
    expect(looksLikeTransportStream(_packets(188, 0, 3)), isTrue); // .ts
    expect(looksLikeTransportStream(_packets(192, 4, 3)), isTrue); // .m2ts / .mts
    expect(looksLikeTransportStream(utf8.encode("import { x } from './y';\nexport const z = 1;\n" * 10)), isFalse);
    expect(looksLikeTransportStream(utf8.encode('G')), isFalse); // one byte is not enough
    expect(looksLikeTransportStream(const []), isFalse);
  });

  test('folder scan keeps real .ts videos and skips TypeScript sources', () {
    final dir = Directory.systemTemp.createTempSync('flex_scan');
    addTearDown(() => dir.deleteSync(recursive: true));
    File('${dir.path}/clip.ts').writeAsBytesSync(_packets(188, 0, 4));
    File('${dir.path}/camera.mts').writeAsBytesSync(_packets(192, 4, 4));
    File('${dir.path}/index.ts').writeAsStringSync("export const a = 1;\n" * 30);
    File('${dir.path}/module.mts').writeAsStringSync("export default {};\n" * 30);
    File('${dir.path}/movie.mkv').writeAsBytesSync([0x1A, 0x45, 0xDF, 0xA3]);
    final names = scanVideoFolders([dir.path]).map((v) => v.name).toSet();
    expect(names, {'clip.ts', 'camera.mts', 'movie.mkv'});
  });

  test('desktop delete sends file paths to the Trash and returns what went', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    List<Object?>? sent;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(kNative, (call) async {
      expect(call.method, 'trashFiles');
      sent = (call.arguments as Map)['paths'] as List<Object?>;
      return <String>['/Users/me/Movies/a.mkv'];
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(kNative, null));
    VideoItem item(String uri, String name) => VideoItem(uri: uri, name: name, folderKey: 'k', folderName: 'Movies', folderPath: '/Users/me/Movies');
    final a = item('/Users/me/Movies/a.mkv', 'a.mkv');
    final b = item('/Users/me/Movies/b.mkv', 'b.mkv');
    final web = item('https://example.com/c.mkv', 'c.mkv');
    final gone = await DesktopMediaSource().delete([a, b, web]);
    expect(sent, ['/Users/me/Movies/a.mkv', '/Users/me/Movies/b.mkv']);
    expect(gone.map((v) => v.name), ['a.mkv']);
  });
}
