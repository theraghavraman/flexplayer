import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flexplayer/network/dlna.dart';

const _didlRoot = '''<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">
<container id="v" parentID="0" childCount="2"><dc:title>Videos</dc:title><upnp:class>object.container</upnp:class></container>
<container id="m" parentID="0" childCount="1"><dc:title>Music</dc:title><upnp:class>object.container</upnp:class></container>
</DIDL-Lite>''';

String _didlVideos(String base) => '''<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">
<item id="v1" parentID="v"><dc:title>Vol. 2 &amp; More</dc:title><upnp:class>object.item.videoItem.movie</upnp:class>
<res protocolInfo="http-get:*:image/jpeg:*">$base/art.jpg</res>
<res protocolInfo="http-get:*:video/x-matroska:*" duration="1:02:03.500" size="123456" resolution="1920x1080">$base/media/v1.mkv</res></item>
<item id="v2" parentID="v"><dc:title>Clip</dc:title><upnp:class>object.item.videoItem</upnp:class>
<res protocolInfo="http-get:*:video/mp4:*" duration="0:00:30">$base/media/stream?id=2</res></item>
<item id="p1" parentID="v"><dc:title>Photo</dc:title><upnp:class>object.item.imageItem</upnp:class>
<res protocolInfo="http-get:*:image/jpeg:*">$base/p.jpg</res></item>
</DIDL-Lite>''';

String _description(int port) => '''<?xml version="1.0"?>
<root xmlns="urn:schemas-upnp-org:device-1-0"><specVersion><major>1</major><minor>0</minor></specVersion>
<device><deviceType>urn:schemas-upnp-org:device:MediaServer:1</deviceType><friendlyName>Test NAS</friendlyName>
<manufacturer>FlexPlayer QA</manufacturer><modelName>Fake DMS</modelName><UDN>uuid:test-nas-1</UDN>
<serviceList>
<service><serviceType>urn:schemas-upnp-org:service:ConnectionManager:1</serviceType><controlURL>/cm</controlURL></service>
<service><serviceType>urn:schemas-upnp-org:service:ContentDirectory:1</serviceType><controlURL>/cd/control</controlURL></service>
</serviceList></device></root>''';

String _soap(String didl, int total) => '''<?xml version="1.0"?><s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body>
<u:BrowseResponse xmlns:u="urn:schemas-upnp-org:service:ContentDirectory:1"><Result>${const HtmlEscape(HtmlEscapeMode.element).convert(didl)}</Result>
<NumberReturned>$total</NumberReturned><TotalMatches>$total</TotalMatches><UpdateID>1</UpdateID></u:BrowseResponse></s:Body></s:Envelope>''';

void main() {
  test('durations', () {
    expect(parseDlnaDuration('1:02:03.500'), 3723500);
    expect(parseDlnaDuration('0:00:30'), 30000);
    expect(parseDlnaDuration(''), 0);
    expect(parseDlnaDuration('garbage'), 0);
  });

  test('DIDL items: video/audio resources preferred, images skipped, titles kept whole', () {
    final entries = parseDidl(_didlVideos('http://nas:8200'));
    expect(entries.length, 3);
    final movie = entries.first;
    expect((movie.title, movie.url, movie.durationMs, movie.size, movie.width, movie.height),
        ('Vol. 2 & More', 'http://nas:8200/media/v1.mkv', 3723500, 123456, 1920, 1080));
    expect(entries.where((e) => e.playable).length, 2, reason: 'the photo is not playable');
    final loc = Uri.parse('http://nas:8200/description.xml');
    final server = DlnaServer(name: 'NAS', location: loc, controlUrl: loc, serviceType: 's', udn: 'u');
    final item = movie.toItem(server, 'Videos');
    expect((item.name, item.title, item.isAudio, item.folderName), ('Vol. 2 & More.mkv', 'Vol. 2 & More', false, 'NAS · Videos'));
    expect(entries[1].toItem(server, 'Videos').name, 'Clip.mp4', reason: 'extension from the MIME type when the address has none');
  });

  group('against a fake media server', () {
    late HttpServer http;
    late RawDatagramSocket ssdp;
    late int port;
    final browsed = <String>[];

    setUp(() async {
      http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      port = http.port;
      http.listen((request) async {
        final base = 'http://127.0.0.1:$port';
        if (request.method == 'GET' && request.uri.path == '/description.xml') {
          request.response.headers.contentType = ContentType('text', 'xml', charset: 'utf-8');
          request.response.write(_description(port));
        } else if (request.method == 'POST' && request.uri.path == '/cd/control') {
          // Like minidlna: a request without Content-Length counts as empty.
          final body = request.contentLength > 0 ? await utf8.decodeStream(request) : '';
          final id = RegExp('<ObjectID>(.*?)</ObjectID>').firstMatch(body)?.group(1) ?? '';
          browsed.add('${request.headers.value('SOAPACTION')} $id');
          request.response.write(id == '0' ? _soap(_didlRoot, 2) : _soap(_didlVideos(base), 3));
        } else {
          request.response.statusCode = 404;
        }
        await request.response.close();
      });
      // Exercise SSDP on loopback without depending on a multicast route.
      ssdp = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      ssdp.listen((event) {
        if (event != RawSocketEvent.read) return;
        final packet = ssdp.receive();
        if (packet == null) return;
        final text = latin1.decode(packet.data);
        if (!text.startsWith('M-SEARCH') || !text.contains('MediaServer')) return;
        final reply = 'HTTP/1.1 200 OK\r\nCACHE-CONTROL: max-age=1800\r\nST: urn:schemas-upnp-org:device:MediaServer:1\r\n'
            'USN: uuid:test-nas-1::urn:schemas-upnp-org:device:MediaServer:1\r\nLOCATION: http://127.0.0.1:$port/description.xml\r\n\r\n';
        ssdp.send(latin1.encode(reply), packet.address, packet.port);
      });
    });

    tearDown(() async {
      ssdp.close();
      await http.close(force: true);
    });

    test('add by address, browse folders and items', () async {
      final client = DlnaClient(allowHttp: true);
      addTearDown(client.close);
      expect(await client.connect('127.0.0.1:$port'), isNull, reason: 'requires HTTPS when the scheme is omitted');
      final server = await client.connect('http://127.0.0.1:$port');
      expect(server, isNotNull, reason: 'found via /description.xml');
      expect((server!.name, server.udn, server.model), ('Test NAS', 'uuid:test-nas-1', 'FlexPlayer QA Fake DMS'));
      expect(server.controlUrl.toString(), 'http://127.0.0.1:$port/cd/control');
      final root = await client.browseAll(server, '0');
      expect(root.map((e) => (e.title, e.isContainer, e.childCount)), [('Videos', true, 2), ('Music', true, 1)]);
      final videos = await client.browseAll(server, 'v');
      expect(videos.where((e) => e.playable).map((e) => e.url), ['http://127.0.0.1:$port/media/v1.mkv', 'http://127.0.0.1:$port/media/stream?id=2']);
      expect(browsed.first, '"urn:schemas-upnp-org:service:ContentDirectory:1#Browse" 0');
    });

    test('SSDP discovery finds the server', () async {
      final client = DlnaClient(allowHttp: true);
      addTearDown(client.close);
      final names = <String>[];
      final found = await client.discover(timeout: const Duration(milliseconds: 100), target: (InternetAddress.loopbackIPv4, ssdp.port), onFound: (s) => names.add(s.name));
      expect(found.map((s) => s.name), contains('Test NAS'));
      expect(names, contains('Test NAS'));
    });
  });
}
