#!/usr/bin/env python3
"""Inventory of native libraries in built artifacts, for license review.

Accepts APKs, App Bundles, zips, folders (a .app bundle or the Windows Release
folder) and single library files. For each .so / .dylib / .dll / Mach-O or
ELF file it records name, architecture, size and SHA-256, and searches the
bytes for build facts that decide the license: FFmpeg's configure line
(--enable-gpl / --enable-nonfree / --enable-version3), FFmpeg library
versions, mpv's version, and GPL-only components (x264, x265, libfdk-aac).

Usage: python3 qa/inventory_native.py <artifact>... [--json out.json]
"""
import hashlib
import json
import os
import pathlib
import re
import struct
import sys
import zipfile

LIB_RE = re.compile(r'\.(so(\.\d+)*|dylib|dll)$', re.I)
MARKERS = {
    'ffmpeg_configuration': re.compile(rb'--prefix=[^\x00]{0,4000}?(?=\x00)'),
    'ffmpeg_version': re.compile(rb'FFmpeg version (?:n)?[0-9][0-9A-Za-z.\-_]{1,40}'),
    'mpv_version': re.compile(rb'mpv (?:v)?0\.[0-9]+\.[0-9]+[0-9A-Za-z.\-_]{0,30}'),
    'libavcodec_license': re.compile(rb'(?:GPL|LGPL) version [0-9.]+ or later'),
}
GPL_FLAGS = ('--enable-gpl', '--enable-nonfree', '--enable-version3', '--enable-libx264', '--enable-libx265',
             '--enable-libfdk-aac')


def arch(data: bytes) -> str:
    if data[:4] == b'\x7fELF':
        machine = struct.unpack_from('<H' if data[5] == 1 else '>H', data, 18)[0]
        return {3: 'x86', 40: 'arm', 62: 'x86_64', 183: 'arm64'}.get(machine, f'elf-{machine}')
    if data[:2] == b'MZ':
        pe = struct.unpack_from('<I', data, 0x3C)[0]
        machine = struct.unpack_from('<H', data, pe + 4)[0] if data[pe:pe + 4] == b'PE\0\0' else 0
        return {0x8664: 'x86_64', 0xAA64: 'arm64', 0x14C: 'x86'}.get(machine, f'pe-{machine:#x}')
    magic = data[:4]
    if magic in (b'\xcf\xfa\xed\xfe', b'\xce\xfa\xed\xfe'):
        cpu = struct.unpack_from('<I', data, 4)[0]
        return {0x01000007: 'x86_64', 0x0100000C: 'arm64'}.get(cpu, f'macho-{cpu:#x}')
    if magic in (b'\xca\xfe\xba\xbe', b'\xbe\xba\xfe\xca'):
        return 'universal'
    return 'unknown'


def inspect(name: str, data: bytes) -> dict:
    found = {}
    for key, rx in MARKERS.items():
        hits = sorted({m.group(0).decode('latin1')[:4000] for m in rx.finditer(data)})
        if key == 'ffmpeg_configuration':
            hits = [h for h in hits if '--enable' in h or '--disable' in h]
        if hits:
            found[key] = hits[:3]
    config = ' '.join(found.get('ffmpeg_configuration', []))
    flags = [f for f in GPL_FLAGS if f in config]
    return {'file': name, 'arch': arch(data), 'bytes': len(data), 'sha256': hashlib.sha256(data).hexdigest(),
            'license_flags': flags, **found}


def is_binary_lib(path: str, data_head: bytes) -> bool:
    return bool(LIB_RE.search(path)) or data_head[:4] in (b'\xcf\xfa\xed\xfe', b'\xca\xfe\xba\xbe')


def walk(artifact: str):
    p = pathlib.Path(artifact)
    if p.is_dir():
        for f in sorted(p.rglob('*')):
            if f.is_file() and not f.is_symlink():
                with open(f, 'rb') as h:
                    head = h.read(4)
                if is_binary_lib(str(f), head) or (f.parent.name == 'MacOS'):
                    yield str(f.relative_to(p)), f.read_bytes()
    elif zipfile.is_zipfile(p):
        with zipfile.ZipFile(p) as z:
            for info in z.infolist():
                if info.is_dir():
                    continue
                if LIB_RE.search(info.filename) or '/Contents/MacOS/' in info.filename:
                    yield info.filename, z.read(info)
    else:
        yield p.name, p.read_bytes()


def main(argv):
    out_json = None
    if '--json' in argv:
        i = argv.index('--json')
        out_json = argv[i + 1]
        argv = argv[:i] + argv[i + 2:]
    report = []
    for artifact in argv:
        for name, data in walk(artifact):
            entry = inspect(name, data)
            entry['artifact'] = os.path.basename(artifact)
            report.append(entry)
            flags = ','.join(entry['license_flags']) or '-'
            ver = (entry.get('ffmpeg_version') or entry.get('mpv_version') or ['-'])[0]
            print(f"{entry['artifact']}: {name} [{entry['arch']}] {entry['bytes']} B  version={ver}  gpl-flags={flags}")
    gpl = [e for e in report if e['license_flags']]
    print(f'\n{len(report)} native files; {len(gpl)} carry GPL/nonfree/version3 build flags.')
    if any('--enable-nonfree' in e['license_flags'] for e in report):
        print('WARNING: --enable-nonfree found: such a build cannot be distributed.')
    if out_json:
        pathlib.Path(out_json).write_text(json.dumps(report, indent=2))
    return 0


if __name__ == '__main__':
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    sys.exit(main(sys.argv[1:]))
