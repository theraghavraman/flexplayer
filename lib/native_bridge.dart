import 'dart:io';

import 'package:flutter/services.dart';

/// Talks to MainActivity.kt / MainFlutterWindow.swift: file pickers,
/// "Open with", drag & drop, saving screenshots and, on Android, the video
/// library (MediaStore scan, thumbnails, permission) and file hashing.
const MethodChannel kNative = MethodChannel('flexplayer/native');

/// The user's home folder, where their videos and pictures are: HOME on
/// macOS and Linux, USERPROFILE on Windows. Inside a Linux snap HOME is the
/// snap's private folder, so the real one (SNAP_REAL_HOME) is used instead.
String? userHome() {
  final env = Platform.environment;
  final snapHome = env['SNAP_REAL_HOME'];
  if (snapHome != null && snapHome.isNotEmpty) return snapHome;
  final home = env['HOME'] ?? env['USERPROFILE'];
  return home == null || home.isEmpty ? null : home;
}

/// Per-user folder for FlexPlayer's own files on desktop: Application Support
/// on the Mac, %APPDATA%\FlexPlayer on Windows, ~/.flexplayer elsewhere.
/// In a snap HOME is the snap's own folder, which it may write to.
String? desktopDataDir() {
  if (Platform.isWindows) {
    final appData = Platform.environment['APPDATA'];
    if (appData != null && appData.isNotEmpty) return '$appData\\FlexPlayer';
  }
  final env = Platform.environment;
  final home = env['HOME'] ?? env['USERPROFILE'];
  if (home == null || home.isEmpty) return null;
  return Platform.isMacOS ? '$home/Library/Application Support/FlexPlayer' : '$home/.flexplayer';
}
