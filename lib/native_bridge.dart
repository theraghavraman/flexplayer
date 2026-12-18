import 'dart:io';

import 'package:flutter/services.dart';

/// Talks to MainActivity.kt / MainFlutterWindow.swift: file pickers,
/// "Open with", drag & drop, saving screenshots and, on Android, the video
/// library (MediaStore scan, thumbnails, permission) and file hashing.
const MethodChannel kNative = MethodChannel('flexplayer/native');

/// The user's home folder: HOME on macOS and Linux, USERPROFILE on Windows.
String? userHome() {
  final env = Platform.environment;
  final home = env['HOME'] ?? env['USERPROFILE'];
  return home == null || home.isEmpty ? null : home;
}

/// Per-user folder for FlexPlayer's own files on desktop: Application Support
/// on the Mac, %APPDATA%\FlexPlayer on Windows, ~/.flexplayer elsewhere.
String? desktopDataDir() {
  if (Platform.isWindows) {
    final appData = Platform.environment['APPDATA'];
    if (appData != null && appData.isNotEmpty) return '$appData\\FlexPlayer';
  }
  final home = userHome();
  if (home == null) return null;
  return Platform.isMacOS ? '$home/Library/Application Support/FlexPlayer' : '$home/.flexplayer';
}
