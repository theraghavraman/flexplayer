import 'dart:convert';
import 'dart:io';

/// Removes what should not end up in a pasted bug report: passwords in
/// addresses, query strings (signed links, tokens), the private loopback
/// stream address, and the user's home or storage folder.
String scrubLogText(String text) => text
    .replaceAllMapped(RegExp(r'([a-z][a-z0-9+.-]*://)[^\s/@?#]*@', caseSensitive: false), (m) => '${m[1]}•••@')
    .replaceAllMapped(RegExp(r'([a-z][a-z0-9+.-]*://[^\s?#]*)\?[^\s#]*', caseSensitive: false), (m) => '${m[1]}?•••')
    .replaceAll(RegExp(r'127\.0\.0\.1:\d+/[A-Za-z0-9_-]{16,}'), '127.0.0.1/<stream>')
    .replaceAll(RegExp(r'(?<![\w.:/~])/storage/emulated/\d+'), '<storage>')
    .replaceAll(RegExp(r'(?<![\w.:/~])/(?:Users|home)/[^/\s]+'), '~')
    .replaceAll(RegExp(r'[A-Za-z]:\\Users\\[^\\\s]+'), '~');

/// An opt-in log of errors, kept only on this device (nothing is sent
/// anywhere). Settings can copy it, e.g. to paste into a bug report.
class ErrorLog {
  ErrorLog._();
  static final ErrorLog instance = ErrorLog._();

  bool enabled = false;
  String? directory;

  static const int maxBytes = 256 * 1024;

  File? get _file => directory == null ? null : File('$directory/errors.log');

  /// Appends one entry when the log is on; keeps the newest ~256 KB.
  void record(Object error, StackTrace? stack, {String context = ''}) {
    final file = _file;
    if (!enabled || file == null) return;
    try {
      final stamp = DateTime.now().toIso8601String();
      final trace = stack?.toString().split('\n').take(12).join('\n') ?? '';
      file.parent.createSync(recursive: true);
      final entry = scrubLogText('${context.isEmpty ? '' : '$context: '}$error\n$trace');
      file.writeAsStringSync('[$stamp] $entry\n\n', mode: FileMode.append, flush: true);
      if (file.lengthSync() > maxBytes) _trim(file);
    } catch (_) {
      // Logging must never break the app.
    }
  }

  /// Keeps roughly the newest half of the log. Sizes are in bytes, so the
  /// cut is made on the bytes (not on characters, which differ for non-ASCII
  /// text) and then moved to the next entry so no entry is left half-cut.
  static void _trim(File file) {
    final bytes = file.readAsBytesSync();
    var start = bytes.length - maxBytes ~/ 2;
    if (start <= 0) return;
    // Skip UTF-8 continuation bytes so the kept text decodes cleanly.
    while (start < bytes.length && (bytes[start] & 0xC0) == 0x80) {
      start++;
    }
    var text = utf8.decode(bytes.sublist(start), allowMalformed: true);
    final entry = text.indexOf('\n[');
    if (entry >= 0) text = text.substring(entry + 1);
    file.writeAsStringSync(text, flush: true);
  }

  Future<String> read() async {
    try {
      return await _file?.readAsString() ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<void> clear() async {
    try {
      await _file?.delete();
    } catch (_) {}
  }
}
