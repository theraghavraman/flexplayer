import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flexplayer/subtitles/opensubtitles.dart';
import 'package:flexplayer/version.dart';

void main() {
  test('the app version matches pubspec.yaml', () {
    final line = File('pubspec.yaml').readAsLinesSync().firstWhere((l) => l.startsWith('version:'));
    final version = line.substring('version:'.length).trim().split('+').first;
    expect(kVersion, version);
  });

  test('OpenSubtitles sees the current app version', () {
    expect(OpenSubtitlesClient.kUserAgent, 'FlexPlayer v$kVersion');
  });
}
