// Browsing media servers on the local network (DLNA / UPnP AV): routers and
// NAS drives, Plex, Jellyfin, Emby, Kodi, Windows Media Player, minidlna…
// Discovery is SSDP (a UDP multicast search); browsing is the standard
// ContentDirectory "Browse" SOAP call. Media is played straight from the
// server's HTTP address. Pure Dart, no plugins.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:xml/xml.dart';

import '../library/library_model.dart';
import '../playback_policy.dart';
import 'bounded_http.dart';

class DlnaServer {
  const DlnaServer({required this.name, required this.location, required this.controlUrl, required this.serviceType, this.udn = '', this.model = ''});
  final String name;

  /// Address of the device description (what "Add by address" stores).
  final Uri location;
  final Uri controlUrl;
  final String serviceType;
  final String udn;
  final String model;
}

class DlnaEntry {
  const DlnaEntry({
    required this.id,
    required this.title,
    required this.isContainer,
    this.childCount,
    this.url,
    this.mime = '',
    this.durationMs = 0,
    this.size = 0,
    this.width = 0,
    this.height = 0,
    this.art,
    this.upnpClass = '',
  });

  final String id;
  final String title;
  final bool isContainer;
  final int? childCount;
  final String? url;
  final String mime;
  final int durationMs;
  final int size;
  final int width;
  final int height;
  final String? art;
  final String upnpClass;

  bool get isAudio => upnpClass.contains('audioItem') || mime.startsWith('audio/');
  bool get isVideo => upnpClass.contains('videoItem') || mime.startsWith('video/');
  bool get playable => !isContainer && url != null && (isAudio || isVideo);

  /// A library item for the player and playlists; the extension comes from
  /// the address or the MIME type so titles with dots stay whole.
  VideoItem toItem(DlnaServer server, String folder) {
    final path = Uri.tryParse(url ?? '')?.path ?? '';
    var ext = path.contains('.') ? path.substring(path.lastIndexOf('.') + 1).toLowerCase() : '';
    if (ext.isEmpty || ext.length > 5) ext = mime.contains('/') ? mime.split('/').last.replaceAll(RegExp('[^a-z0-9]'), '') : 'media';
    return VideoItem(
      uri: url!,
      name: '$title.$ext',
      folderKey: 'dlna:${server.udn}:$folder',
      folderName: '${server.name} · $folder',
      folderPath: server.name,
      durationMs: durationMs,
      size: size,
      width: width,
      height: height,
      isAudio: isAudio && !isVideo,
    );
  }
}

/// "1:02:03.500" → milliseconds.
int parseDlnaDuration(String? text) {
  if (text == null || text.isEmpty) return 0;
  final parts = text.split(':');
  if (parts.length != 3) return 0;
  final h = int.tryParse(parts[0]) ?? 0, m = int.tryParse(parts[1]) ?? 0;
  final s = double.tryParse(parts[2]) ?? 0;
  // NaN, Infinity or a negative value would throw in round() or make no sense.
  if (!s.isFinite || s < 0 || h < 0 || m < 0) return 0;
  return ((h * 3600 + m * 60) * 1000 + s * 1000).round();
}

/// Containers and items of a DIDL-Lite document (the Browse result).
List<DlnaEntry> parseDidl(String didl) {
  final doc = XmlDocument.parse(didl);
  String? child(XmlElement e, String local) {
    for (final c in e.childElements) {
      if (c.name.local == local) return c.innerText.trim();
    }
    return null;
  }

  final out = <DlnaEntry>[];
  for (final e in doc.rootElement.childElements) {
    final kind = e.name.local;
    if (kind != 'container' && kind != 'item') continue;
    final id = e.getAttribute('id');
    if (id == null) continue;
    final title = child(e, 'title') ?? 'Untitled';
    if (kind == 'container') {
      out.add(DlnaEntry(id: id, title: title, isContainer: true, childCount: int.tryParse(e.getAttribute('childCount') ?? '')));
      continue;
    }
    final upnpClass = child(e, 'class') ?? '';
    XmlElement? res;
    for (final r in e.childElements.where((c) => c.name.local == 'res')) {
      final info = r.getAttribute('protocolInfo') ?? '';
      if (!info.startsWith('http-get:') || webUri(r.innerText.trim(), allowHttp: true) == null) continue;
      final mime = info.split(':').length > 2 ? info.split(':')[2] : '';
      if (mime.startsWith('video/') || mime.startsWith('audio/') || res == null) res = r;
      if (mime.startsWith('video/') || mime.startsWith('audio/')) break;
    }
    final info = res?.getAttribute('protocolInfo') ?? '';
    final resolution = res?.getAttribute('resolution')?.split('x');
    out.add(DlnaEntry(
      id: id,
      title: title,
      isContainer: false,
      url: res?.innerText.trim(),
      mime: info.split(':').length > 2 ? info.split(':')[2] : '',
      durationMs: parseDlnaDuration(res?.getAttribute('duration')),
      size: int.tryParse(res?.getAttribute('size') ?? '') ?? 0,
      width: resolution != null && resolution.length == 2 ? int.tryParse(resolution[0]) ?? 0 : 0,
      height: resolution != null && resolution.length == 2 ? int.tryParse(resolution[1]) ?? 0 : 0,
      art: child(e, 'albumArtURI'),
      upnpClass: upnpClass,
    ));
  }
  return out;
}

/// Reads a device description; null when it is not a media server.
DlnaServer? parseDeviceDescription(String xml, Uri location) {
  final doc = XmlDocument.parse(xml);
  final all = doc.descendants.whereType<XmlElement>();
  Uri base = location;
  for (final e in all) {
    if (e.name.local == 'URLBase' && e.innerText.trim().isNotEmpty) base = Uri.parse(e.innerText.trim());
  }
  for (final device in all.where((e) => e.name.local == 'device')) {
    String? field(String local) {
      for (final c in device.childElements) {
        if (c.name.local == local) return c.innerText.trim();
      }
      return null;
    }

    for (final service in device.descendants.whereType<XmlElement>().where((e) => e.name.local == 'service')) {
      String? sfield(String local) {
        for (final c in service.childElements) {
          if (c.name.local == local) return c.innerText.trim();
        }
        return null;
      }

      final type = sfield('serviceType') ?? '';
      final control = sfield('controlURL');
      if (!RegExp(r'^urn:schemas-upnp-org:service:ContentDirectory:[0-9]+$').hasMatch(type) || control == null) continue;
      return DlnaServer(
        name: field('friendlyName') ?? location.host,
        location: location,
        controlUrl: base.resolve(control),
        serviceType: type,
        udn: field('UDN') ?? location.toString(),
        model: [field('manufacturer'), field('modelName')].whereType<String>().where((s) => s.isNotEmpty).join(' '),
      );
    }
  }
  return null;
}

String _escape(String text) => text
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

class DlnaClient {
  DlnaClient({bool allowHttp = false, bool Function()? allowHttpNow})
      : _allowHttp = allowHttpNow ?? (() => allowHttp);
  final bool Function() _allowHttp;
  final _cancellation = HttpCancellation();

  bool permits(String address) => webUri(address, allowHttp: _allowHttp()) != null;

  static const int _maxBody = 8 * 1024 * 1024;

  void close() => _cancellation.cancel();

  Future<String> _request(Uri url, {String? soapAction, String? body}) {
    if (!permits(url.toString())) throw const HttpException('This media server needs a permitted HTTPS or HTTP address.');
    return boundedHttp((http) async {
      final request = await http.openUrl(body == null ? 'GET' : 'POST', url);
      request.followRedirects = false;
      if (body != null) {
        final bytes = utf8.encode(body);
        request.headers.set(HttpHeaders.contentTypeHeader, 'text/xml; charset="utf-8"');
        request.headers.set('SOAPACTION', soapAction!);
        request.contentLength = bytes.length;
        request.add(bytes);
      }
      final response = await request.close();
      if (response.statusCode != 200) throw HttpException('The media server returned HTTP ${response.statusCode}.');
      return utf8.decode(await readBoundedBody(response, _maxBody), allowMalformed: true);
    }, timeout: const Duration(seconds: 15), cancellation: _cancellation);
  }

  /// Sends an SSDP search and returns the media servers that answer within
  /// [timeout]. [onFound] is called as each one is described.
  Future<List<DlnaServer>> discover({
    Duration timeout = const Duration(seconds: 3),
    void Function(DlnaServer)? onFound,
    (InternetAddress, int)? target,
  }) async {
    if (_cancellation.cancelled) return const [];
    final found = <String, DlnaServer>{};
    final pending = <Future<void>>[];
    final seenLocations = <String>{};
    RawDatagramSocket socket;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    } catch (_) {
      return const [];
    }
    socket.multicastHops = 1;
    final sub = socket.listen((event) {
      if (event != RawSocketEvent.read || _cancellation.cancelled || pending.length >= 64) return;
      final packet = socket.receive();
      if (packet == null) return;
      final text = latin1.decode(packet.data, allowInvalid: true);
      final match = RegExp(r'^location:\s*(\S+)', multiLine: true, caseSensitive: false).firstMatch(text);
      final location = match?.group(1);
      if (location == null || !seenLocations.add(location)) return;
      final uri = webUri(location, allowHttp: _allowHttp());
      // Only descriptions on the device that answered, or on the local
      // network: any host can answer a search, and must not be able to send
      // the app to an arbitrary internet address.
      if (uri == null || !ssdpLocationAllowed(uri.host, packet.address.address)) return;
      pending.add(describe(uri).then((server) {
        if (server != null && !_cancellation.cancelled && !found.containsKey(server.udn)) {
          found[server.udn] = server;
          onFound?.call(server);
        }
      }).catchError((Object _) {}));
    }, onError: (Object _) {});
    const search = 'M-SEARCH * HTTP/1.1\r\n'
        'HOST: 239.255.255.250:1900\r\n'
        'MAN: "ssdp:discover"\r\n'
        'MX: 2\r\n'
        'ST: urn:schemas-upnp-org:device:MediaServer:1\r\n'
        'USER-AGENT: FlexPlayer UPnP/1.1\r\n\r\n';
    final (address, port) = target ?? (InternetAddress('239.255.255.250'), 1900);
    for (var i = 0; i < 2; i++) {
      if (_cancellation.cancelled) break;
      try {
        socket.send(latin1.encode(search), address, port);
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    await Future<void>.delayed(timeout);
    await sub.cancel();
    socket.close();
    await Future.wait(pending).timeout(const Duration(seconds: 8), onTimeout: () => const []);
    return found.values.toList();
  }

  Future<DlnaServer?> describe(Uri location) async {
    final server = parseDeviceDescription(await _request(location), location);
    if (server == null || !permits(server.controlUrl.toString()) ||
        server.controlUrl.host != location.host ||
        (location.scheme == 'https' && server.controlUrl.scheme != 'https')) return null;
    return server;
  }

  /// "Add by address": a description URL, or host[:port] tried with the
  /// paths common servers use.
  Future<DlnaServer?> connect(String address) async {
    final text = address.trim();
    final withScheme = text.contains('://') ? text : 'https://$text';
    final uri = webUri(withScheme, allowHttp: _allowHttp());
    if (uri == null) return null;
    if (uri.path.length > 1) return describe(uri);
    for (final path in const ['/description.xml', '/rootDesc.xml', '/DeviceDescription.xml', '/dms/description.xml', '/upnp/desc.xml']) {
      try {
        final server = await describe(uri.replace(path: path));
        if (server != null) return server;
      } catch (_) {}
    }
    return null;
  }

  /// One page of the children of [objectId] ('0' is the server's root), and
  /// how many there are in all.
  Future<(List<DlnaEntry>, int)> browse(DlnaServer server, String objectId, {int start = 0, int count = 200}) async {
    final body = '<?xml version="1.0" encoding="utf-8"?>'
        '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">'
        '<s:Body><u:Browse xmlns:u="${server.serviceType}">'
        '<ObjectID>${_escape(objectId)}</ObjectID><BrowseFlag>BrowseDirectChildren</BrowseFlag><Filter>*</Filter>'
        '<StartingIndex>$start</StartingIndex><RequestedCount>$count</RequestedCount><SortCriteria></SortCriteria>'
        '</u:Browse></s:Body></s:Envelope>';
    final text = await _request(server.controlUrl, body: body, soapAction: '"${server.serviceType}#Browse"');
    final envelope = XmlDocument.parse(text);
    String? field(String local) {
      for (final e in envelope.descendants.whereType<XmlElement>()) {
        if (e.name.local == local) return e.innerText;
      }
      return null;
    }

    final result = field('Result') ?? '';
    final total = int.tryParse(field('TotalMatches') ?? '') ?? 0;
    return (result.trim().isEmpty ? const <DlnaEntry>[] : parseDidl(result), total);
  }

  /// All children of [objectId], page by page, up to [max]. Stops early when
  /// [cancelled] returns true (the folder was closed).
  Future<List<DlnaEntry>> browseAll(DlnaServer server, String objectId,
      {int max = 5000, bool Function()? cancelled}) async {
    final out = <DlnaEntry>[];
    while (out.length < max && !(cancelled?.call() ?? false)) {
      final (page, total) = await browse(server, objectId, start: out.length);
      if (page.isEmpty) break;
      out.addAll(page.take(max - out.length));
      if (out.length >= total) break;
    }
    return out;
  }
}

/// Whether an SSDP answer from [responder] may point the app at [host]: the
/// responder itself, or a private, link-local or loopback IPv4 address.
bool ssdpLocationAllowed(String host, String responder) {
  if (host == responder) return true;
  final parts = host.split('.');
  if (parts.length != 4) return false;
  final b = [for (final p in parts) int.tryParse(p)];
  if (b.any((v) => v == null || v < 0 || v > 255)) return false;
  final a0 = b[0]!, a1 = b[1]!;
  return a0 == 10 ||
      a0 == 127 ||
      (a0 == 172 && a1 >= 16 && a1 <= 31) ||
      (a0 == 192 && a1 == 168) ||
      (a0 == 169 && a1 == 254);
}
