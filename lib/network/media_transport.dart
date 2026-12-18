import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../playback_policy.dart';
import 'bounded_http.dart';

/// Serves only URLs explicitly approved for this playback queue. The native
/// engine sees a loopback URL, while Dart controls every upstream redirect and
/// verifies HTTPS certificates. The capability path is private to this queue.
class MediaTransport {
  final Map<String, Uri> _sources = {};
  final Set<HttpClient> _clients = {};
  HttpServer? _server;
  Future<HttpServer>? _binding;
  bool _closed = false;

  Future<String> add(Uri upstream, {bool allowHttp = false}) async {
    if (webUri(
          upstream.toString(),
          allowHttp: allowHttp,
          allowCredentials: true,
        ) ==
        null) {
      throw ArgumentError(
        'This stream requires HTTPS or an explicit HTTP opt-in.',
      );
    }
    final server = await (_binding ??= _bind());
    if (_closed) throw StateError('This playback queue has closed.');
    final random = Random.secure();
    final key = base64Url.encode(List.generate(24, (_) => random.nextInt(256)));
    _sources['/$key'] = upstream;
    return 'http://127.0.0.1:${server.port}/$key';
  }

  Future<HttpServer> _bind() async {
    final server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
      shared: false,
    );
    if (_closed) {
      await server.close(force: true);
      throw StateError('This playback queue has closed.');
    }
    _server = server;
    server.listen((request) => unawaited(_serve(request)));
    return server;
  }

  Future<void> _serve(HttpRequest incoming) async {
    final output = incoming.response;
    final source = _sources[incoming.uri.path];
    if (source == null ||
        incoming.headers.value(HttpHeaders.hostHeader) !=
            '127.0.0.1:${_server?.port}' ||
        (incoming.method != 'GET' && incoming.method != 'HEAD')) {
      output.statusCode = HttpStatus.notFound;
      try {
        await output.close();
      } catch (_) {}
      return;
    }
    final client = HttpClient()
      ..autoUncompress = false
      ..connectionTimeout = const Duration(seconds: 10)
      ..findProxy = ((_) => 'DIRECT');
    _clients.add(client);
    unawaited(
      output.done.then<void>(
        (_) => client.close(force: true),
        onError: (Object _) => client.close(force: true),
      ),
    );
    try {
      final response = await _upstream(
        client,
        incoming,
        source,
      ).timeout(const Duration(seconds: 30));
      output.statusCode = response.statusCode;
      output.bufferOutput = false;
      for (final name in const [
        HttpHeaders.contentTypeHeader,
        HttpHeaders.contentEncodingHeader,
        HttpHeaders.contentRangeHeader,
        HttpHeaders.acceptRangesHeader,
        'icy-metaint',
        'icy-name',
        'icy-genre',
      ]) {
        final value = response.headers[name];
        if (value != null) output.headers.set(name, value);
      }
      if (response.contentLength >= 0)
        output.contentLength = response.contentLength;
      if (incoming.method == 'GET') await output.addStream(response);
    } catch (_) {
      // Once the headers have been written, closing ends the failed stream.
      try {
        output.statusCode = HttpStatus.badGateway;
      } on StateError {
        // The response had already started.
      }
    } finally {
      _clients.remove(client);
      client.close(force: true);
      try {
        await output.close();
      } catch (_) {
        // The player can disconnect while seeking or closing the queue.
      }
    }
  }

  Future<HttpClientResponse> _upstream(
    HttpClient client,
    HttpRequest incoming,
    Uri source,
  ) async {
    var url = source.replace(userInfo: '');
    final range = incoming.headers.value(HttpHeaders.rangeHeader);
    for (var redirects = 0; redirects <= 5; redirects++) {
      final request = await client.openUrl(incoming.method, url);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      if (range != null) request.headers.set(HttpHeaders.rangeHeader, range);
      final icy = incoming.headers.value('icy-metadata');
      if (icy != null) request.headers.set('icy-metadata', icy);
      if (source.origin == url.origin && source.userInfo.isNotEmpty) {
        final credentials = source.userInfo
            .split(':')
            .map(Uri.decodeComponent)
            .join(':');
        final basic = credentials.contains(':') ? credentials : '$credentials:';
        request.headers.set(
          HttpHeaders.authorizationHeader,
          'Basic ${base64.encode(utf8.encode(basic))}',
        );
      }
      final response = await request.close();
      if (!isHttpRedirect(response.statusCode)) return response;
      final location = response.headers.value(HttpHeaders.locationHeader);
      final next = location == null
          ? null
          : webUri(
              url.resolve(location).toString(),
              allowHttp: url.scheme == 'http',
              allowCredentials: false,
            );
      if (next == null || redirects == 5) break;
      await readBoundedBody(response, 64 * 1024);
      url = next;
    }
    throw const HttpException(
      'The stream redirected to an unsupported or insecure address.',
    );
  }

  Future<void> close() async {
    _closed = true;
    _sources.clear();
    for (final client in _clients) {
      client.close(force: true);
    }
    await _server?.close(force: true);
  }
}
