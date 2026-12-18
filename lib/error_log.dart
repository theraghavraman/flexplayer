import 'dart:io';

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
      file.writeAsStringSync('[$stamp] ${context.isEmpty ? '' : '$context: '}$error\n$trace\n\n', mode: FileMode.append, flush: true);
      final size = file.lengthSync();
      if (size > maxBytes) {
        final text = file.readAsStringSync();
        file.writeAsStringSync(text.substring(text.length - maxBytes ~/ 2), flush: true);
      }
    } catch (_) {
      // Logging must never break the app.
    }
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
