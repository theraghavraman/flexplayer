import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flexplayer/network/bounded_http.dart';
import 'package:flexplayer/network/dlna.dart';
import 'package:flexplayer/network/media_transport.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late HttpServer server;
  late Uri origin;

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    origin = Uri.parse('http://127.0.0.1:${server.port}/');
  });
  tearDown(() async => server.close(force: true));

  test('response cap applies to decompressed bytes', () async {
    final zipped = gzip.encode(List<int>.filled(4096, 65));
    server.listen((request) {
      request.response.headers.set(HttpHeaders.contentEncodingHeader, 'gzip');
      request.response.contentLength = zipped.length;
      request.response.add(zipped);
      unawaited(request.response.close());
    });
    await expectLater(
      boundedHttp(
        (client) async =>
            readBoundedBody(await (await client.getUrl(origin)).close(), 512),
      ),
      throwsA(isA<HttpException>()),
    );
  });

  test(
    'a response that keeps sending data still hits the total deadline',
    () async {
      late Timer drip;
      server.listen((request) {
        final response = request.response..bufferOutput = false;
        response.write('started');
        drip = Timer.periodic(
          const Duration(milliseconds: 15),
          (_) => response.write('.'),
        );
        unawaited(
          response.done.then<void>(
            (_) => drip.cancel(),
            onError: (Object _) => drip.cancel(),
          ),
        );
      });
      try {
        await expectLater(
          boundedHttp(
            (client) async => readBoundedBody(
              await (await client.getUrl(origin)).close(),
              1024,
            ),
            timeout: const Duration(milliseconds: 180),
          ),
          throwsA(isA<TimeoutException>()),
        );
      } finally {
        drip.cancel();
      }
    },
  );

  test(
    'DLNA rejects plain HTTP before sending a request without opt-in',
    () async {
      var requests = 0;
      server.listen((request) {
        requests++;
        unawaited(request.response.close());
      });
      final client = DlnaClient();
      addTearDown(client.close);
      await expectLater(client.describe(origin), throwsA(isA<HttpException>()));
      expect(requests, 0);
    },
  );

  test(
    'media transport carries byte ranges after an approved redirect',
    () async {
      server.listen((request) {
        if (request.uri.path == '/') {
          request.response.statusCode = HttpStatus.temporaryRedirect;
          request.response.headers.set(HttpHeaders.locationHeader, '/video');
        } else {
          expect(request.headers.value(HttpHeaders.rangeHeader), 'bytes=2-4');
          request.response.statusCode = HttpStatus.partialContent;
          request.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes 2-4/5',
          );
          request.response.write('cde');
        }
        unawaited(request.response.close());
      });
      final transport = MediaTransport();
      final client = HttpClient();
      addTearDown(transport.close);
      addTearDown(() => client.close(force: true));
      await expectLater(transport.add(origin), throwsArgumentError);
      final approved = Uri.parse(await transport.add(origin, allowHttp: true));
      final unregistered = await (await client.getUrl(
        approved.replace(path: '/other'),
      )).close();
      expect(unregistered.statusCode, HttpStatus.notFound);
      await unregistered.drain<void>();
      final request = await client.getUrl(approved);
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=2-4');
      final response = await request.close();
      expect(response.statusCode, HttpStatus.partialContent);
      expect(
        response.headers.value(HttpHeaders.contentRangeHeader),
        'bytes 2-4/5',
      );
      expect(await utf8.decoder.bind(response).join(), 'cde');
    },
  );
}
