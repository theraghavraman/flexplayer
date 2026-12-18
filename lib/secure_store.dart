import 'native_bridge.dart';

/// Secrets (the OpenSubtitles API key and sign-in token) kept in the Mac
/// Keychain or encrypted with an Android Keystore key, instead of plain
/// preferences. Every call returns null/false where the platform side is
/// missing (tests), so callers can fall back.
class SecureStore {
  const SecureStore._();

  static Future<String?> read(String key) async {
    try {
      return await kNative.invokeMethod<String>('secureRead', {'key': key});
    } catch (_) {
      return null;
    }
  }

  static Future<bool> write(String key, String value) async {
    try {
      return await kNative.invokeMethod<bool>('secureWrite', {'key': key, 'value': value}) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> delete(String key) async {
    try {
      return await kNative.invokeMethod<bool>('secureDelete', {'key': key}) ?? false;
    } catch (_) {
      return false;
    }
  }
}
