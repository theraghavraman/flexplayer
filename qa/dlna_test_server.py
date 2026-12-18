#!/usr/bin/env python3
"""A tiny DLNA/UPnP media server for testing FlexPlayer's network browser.

Serves the video and audio files of one folder as "Videos" and "Music",
answers SSDP searches, the ContentDirectory Browse call and HTTP range
requests (so seeking works). Standard library only. Not for real use.

    python3 qa/dlna_test_server.py --media /path/to/clips --port 8399
"""
import argparse
import html
import os
import re
import socket
import struct
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import quote, unquote

VIDEO = {'.mkv': 'video/x-matroska', '.mp4': 'video/mp4', '.mov': 'video/quicktime', '.webm': 'video/webm', '.avi': 'video/x-msvideo'}
AUDIO = {'.mp3': 'audio/mpeg', '.flac': 'audio/flac', '.m4a': 'audio/mp4', '.ogg': 'audio/ogg', '.wav': 'audio/wav'}


def local_ip_for(peer):
    if peer.startswith('127.'):
        return '127.0.0.1'
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.connect((peer, 9))
        return s.getsockname()[0]
    finally:
        s.close()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--media', required=True)
    ap.add_argument('--port', type=int, default=8399)
    ap.add_argument('--name', default='FlexPlayer QA NAS')
    args = ap.parse_args()
    media = os.path.abspath(args.media)
    files = sorted(f for f in os.listdir(media) if os.path.splitext(f)[1].lower() in {**VIDEO, **AUDIO})

    description = f'''<?xml version="1.0"?>
<root xmlns="urn:schemas-upnp-org:device-1-0"><specVersion><major>1</major><minor>0</minor></specVersion>
<device><deviceType>urn:schemas-upnp-org:device:MediaServer:1</deviceType><friendlyName>{html.escape(args.name)}</friendlyName>
<manufacturer>FlexPlayer QA</manufacturer><modelName>Test media server</modelName><UDN>uuid:flexplayer-qa-nas</UDN>
<serviceList><service><serviceType>urn:schemas-upnp-org:service:ContentDirectory:1</serviceType>
<serviceId>urn:upnp-org:serviceId:ContentDirectory</serviceId><controlURL>/cd/control</controlURL>
<eventSubURL>/cd/event</eventSubURL><SCPDURL>/cd/scpd.xml</SCPDURL></service></serviceList></device></root>'''

    def didl(object_id, host):
        ns = 'xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/"'
        if object_id == '0':
            nv = sum(1 for f in files if os.path.splitext(f)[1].lower() in VIDEO)
            na = len(files) - nv
            body = (f'<container id="videos" parentID="0" childCount="{nv}"><dc:title>Videos</dc:title><upnp:class>object.container</upnp:class></container>'
                    f'<container id="music" parentID="0" childCount="{na}"><dc:title>Music</dc:title><upnp:class>object.container</upnp:class></container>')
            return f'<DIDL-Lite {ns}>{body}</DIDL-Lite>', 2
        kinds = VIDEO if object_id == 'videos' else AUDIO
        items = []
        for f in files:
            ext = os.path.splitext(f)[1].lower()
            if ext not in kinds:
                continue
            size = os.path.getsize(os.path.join(media, f))
            cls = 'object.item.videoItem' if kinds is VIDEO else 'object.item.audioItem.musicTrack'
            url = f'http://{host}/media/{quote(f)}'
            items.append(f'<item id="{html.escape(f)}" parentID="{object_id}"><dc:title>{html.escape(os.path.splitext(f)[0])}</dc:title>'
                         f'<upnp:class>{cls}</upnp:class><res protocolInfo="http-get:*:{kinds[ext]}:*" size="{size}">{html.escape(url)}</res></item>')
        return f'<DIDL-Lite {ns}>{"".join(items)}</DIDL-Lite>', len(items)

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *a):
            pass

        def _send(self, code, body, ctype='text/xml; charset="utf-8"'):
            data = body.encode() if isinstance(body, str) else body
            self.send_response(code)
            self.send_header('Content-Type', ctype)
            self.send_header('Content-Length', str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def do_GET(self):
            if self.path == '/description.xml':
                return self._send(200, description)
            if self.path.startswith('/media/'):
                name = unquote(self.path[len('/media/'):])
                if name not in files:
                    return self._send(404, 'not found', 'text/plain')
                path = os.path.join(media, name)
                size = os.path.getsize(path)
                start, end = 0, size - 1
                m = re.match(r'bytes=(\d*)-(\d*)', self.headers.get('Range', ''))
                if m:
                    if m.group(1):
                        start = int(m.group(1))
                    if m.group(2):
                        end = min(int(m.group(2)), size - 1)
                self.send_response(206 if m else 200)
                ext = os.path.splitext(name)[1].lower()
                self.send_header('Content-Type', {**VIDEO, **AUDIO}.get(ext, 'application/octet-stream'))
                self.send_header('Accept-Ranges', 'bytes')
                self.send_header('Content-Length', str(end - start + 1))
                if m:
                    self.send_header('Content-Range', f'bytes {start}-{end}/{size}')
                self.end_headers()
                with open(path, 'rb') as fh:
                    fh.seek(start)
                    left = end - start + 1
                    try:
                        while left > 0:
                            chunk = fh.read(min(1 << 16, left))
                            if not chunk:
                                break
                            self.wfile.write(chunk)
                            left -= len(chunk)
                    except (BrokenPipeError, ConnectionResetError):
                        pass
                return
            self._send(404, 'not found', 'text/plain')

        def do_POST(self):
            body = self.rfile.read(int(self.headers.get('Content-Length', 0))).decode('utf-8', 'replace')
            if self.path != '/cd/control' or 'Browse' not in self.headers.get('SOAPACTION', ''):
                return self._send(404, 'not found', 'text/plain')
            object_id = (re.search(r'<ObjectID>(.*?)</ObjectID>', body) or [None, '0'])[1]
            host = self.headers.get('Host', f'127.0.0.1:{args.port}')
            result, n = didl(html.unescape(object_id), host)
            envelope = ('<?xml version="1.0"?><s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" '
                        's:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body>'
                        '<u:BrowseResponse xmlns:u="urn:schemas-upnp-org:service:ContentDirectory:1">'
                        f'<Result>{html.escape(result)}</Result><NumberReturned>{n}</NumberReturned>'
                        f'<TotalMatches>{n}</TotalMatches><UpdateID>1</UpdateID></u:BrowseResponse></s:Body></s:Envelope>')
            self._send(200, envelope)

    def ssdp():
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM, socket.IPPROTO_UDP)
        s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        if hasattr(socket, 'SO_REUSEPORT'):
            s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEPORT, 1)
        s.bind(('', 1900))
        s.setsockopt(socket.IPPROTO_IP, socket.IP_ADD_MEMBERSHIP, struct.pack('4sl', socket.inet_aton('239.255.255.250'), socket.INADDR_ANY))
        while True:
            data, peer = s.recvfrom(4096)
            text = data.decode('latin-1')
            if text.startswith('M-SEARCH') and ('MediaServer' in text or 'ssdp:all' in text):
                ip = local_ip_for(peer[0])
                reply = ('HTTP/1.1 200 OK\r\nCACHE-CONTROL: max-age=1800\r\nEXT:\r\n'
                         'ST: urn:schemas-upnp-org:device:MediaServer:1\r\n'
                         'USN: uuid:flexplayer-qa-nas::urn:schemas-upnp-org:device:MediaServer:1\r\n'
                         f'LOCATION: http://{ip}:{args.port}/description.xml\r\n\r\n')
                s.sendto(reply.encode('latin-1'), peer)

    threading.Thread(target=ssdp, daemon=True).start()
    print(f'Serving {len(files)} files from {media} on port {args.port}', flush=True)
    ThreadingHTTPServer(('0.0.0.0', args.port), Handler).serve_forever()


if __name__ == '__main__':
    main()
