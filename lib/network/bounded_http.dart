import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// One consent period. Cancelling it also prevents new operations.
class HttpCancellation {
  final Set<HttpClient> _clients = {};
  bool _cancelled = false;
  bool get cancelled => _cancelled;

  void cancel() {
    _cancelled = true;
    for (final client in _clients) {
      client.close(force: true);
    }
    _clients.clear();
  }
}

/// A single deadline covers connection, headers, redirects and the body.
/// Closing this operation's client also cancels any work on timeout.
Future<T> boundedHttp<T>(
  Future<T> Function(HttpClient client) run, {
  HttpCancellation? cancellation,
  Duration timeout = const Duration(seconds: 25),
}) async {
  if (cancellation?.cancelled == true)
    throw const HttpException('Network access was turned off.');
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  cancellation?._clients.add(client);
  try {
    return await run(client).timeout(timeout);
  } finally {
    cancellation?._clients.remove(client);
    client.close(force: true);
  }
}

/// Count bytes after HttpClient decompression, including for chunked bodies.
Future<Uint8List> readBoundedBody(
  HttpClientResponse response,
  int limit,
) async {
  const tooLarge = HttpException('The response is too large.');
  if (response.contentLength > limit) throw tooLarge;
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in response) {
    if (chunk.length > limit - bytes.length) throw tooLarge;
    bytes.add(chunk);
  }
  return bytes.takeBytes();
}

bool isHttpRedirect(int status) =>
    const {301, 302, 303, 307, 308}.contains(status);
