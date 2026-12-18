import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flexplayer/crash_reporting.dart';
import 'package:flexplayer/library/library_store.dart';
import 'package:flexplayer/error_log.dart';
import 'package:flexplayer/native_bridge.dart';
import 'package:flexplayer/subtitles/online_subtitles.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('error log: only when turned on, kept on this device, size-capped', () async {
    final dir = Directory.systemTemp.createTempSync('flex_errlog');
    addTearDown(() => dir.deleteSync(recursive: true));
    final log = ErrorLog.instance
      ..directory = dir.path
      ..enabled = false;
    log.record(StateError('not recorded'), null);
    expect(await log.read(), isEmpty);
    log.enabled = true;
    log.record(StateError('decoder failed'), StackTrace.current, context: 'player');
    final text = await log.read();
    expect(text, contains('player: Bad state: decoder failed'));
    for (var i = 0; i < 3000; i++) {
      log.record('x' * 200, null);
    }
    expect(File('${dir.path}/errors.log').lengthSync(), lessThanOrEqualTo(ErrorLog.maxBytes));
    await log.clear();
    expect(await log.read(), isEmpty);
    log.enabled = false;
  });

  test('error log trims non-English text without breaking it', () async {
    final dir = Directory.systemTemp.createTempSync('flex_errlog_utf8');
    addTearDown(() => dir.deleteSync(recursive: true));
    final log = ErrorLog.instance
      ..directory = dir.path
      ..enabled = true;
    // Three bytes per character: the old character-based cut failed here and
    // the log grew without limit.
    for (var i = 0; i < 600; i++) {
      log.record('फ़ाइल नहीं खुली $i ${'語' * 200}', null);
    }
    final file = File('${dir.path}/errors.log');
    expect(file.lengthSync(), lessThanOrEqualTo(ErrorLog.maxBytes));
    final text = await log.read();
    expect(text, startsWith('['), reason: 'the kept log starts at a whole entry');
    expect(text, contains('फ़ाइल नहीं खुली 599'));
    expect(text, isNot(contains('\uFFFD')));
    await log.clear();
    log.enabled = false;
  });

  test('old subtitle preferences grant no network or crash consent', () async {
    SharedPreferences.setMockInitialValues({'os.auto': true});
    final prefs = await SharedPreferences.getInstance();
    final service = OnlineSubtitles()..attach(prefs);
    service.apiKey = 'configured';
    expect(service.networkEnabled, isFalse);
    expect(service.autoDownload, isFalse);
    expect(LibraryStore(prefs).allowHttp, isFalse);
    expect(CrashReporting.optedIn(prefs), isFalse);
    final result = await service.search(const SubtitleTarget(key: 'one', source: '/clip.mp4', name: 'Clip'));
    expect(result.error, contains('Enable OpenSubtitles'));
    await service.setNetworkEnabled(true);
    expect(service.networkEnabled, isTrue);
    await service.setNetworkEnabled(false);
    expect(prefs.getBool('privacy.openSubtitles'), isFalse);
  });

  group('online subtitle secrets', () {
    final secure = <String, String>{};
    setUp(() {
      secure.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(kNative, (call) async {
        final args = call.arguments as Map;
        switch (call.method) {
          case 'secureRead':
            return secure[args['key']];
          case 'secureWrite':
            secure[args['key'] as String] = args['value'] as String;
            return true;
          case 'secureDelete':
            secure.remove(args['key']);
            return true;
        }
        return null;
      });
    });
    tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(kNative, null));

    test('old plain-text key and token move to secure storage and leave preferences', () async {
      SharedPreferences.setMockInitialValues({'os.apiKey': 'KEY123', 'os.token': 'TOKEN9', 'os.user': 'raghav'});
      final prefs = await SharedPreferences.getInstance();
      final service = OnlineSubtitles()..attach(prefs);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect((service.apiKey, service.token, service.username), ('KEY123', 'TOKEN9', 'raghav'));
      expect(secure, {'os.apiKey': 'KEY123', 'os.token': 'TOKEN9'});
      expect(prefs.getString('os.apiKey'), isNull);
      expect(prefs.getString('os.token'), isNull);

      await service.saveSettings(apiKey: 'NEWKEY', languages: const ['en'], autoDownload: true);
      expect(secure['os.apiKey'], 'NEWKEY');
      expect(prefs.getString('os.apiKey'), isNull, reason: 'never written in plain text');
      await service.signOut();
      expect(secure.containsKey('os.token'), isFalse);
    });

    test('without secure storage the key stays usable', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(kNative, null);
      SharedPreferences.setMockInitialValues({'os.apiKey': 'KEY123'});
      final prefs = await SharedPreferences.getInstance();
      final service = OnlineSubtitles()..attach(prefs);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(service.apiKey, 'KEY123');
      expect(prefs.getString('os.apiKey'), 'KEY123');
    });
  });
}
