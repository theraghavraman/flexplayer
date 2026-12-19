#!/usr/bin/env python3
"""16 KB page-size checks for release APKs (static only).

For every 64-bit native library (arm64-v8a, x86_64), including libraries that
come in through dependencies (libmpv, FFmpeg, Sentry, Flutter):
  * ELF: every PT_LOAD segment has p_align >= 16384;
  * ZIP: a library stored uncompressed starts at a 16384-byte boundary in the
    APK (compressed libraries are extracted at install and need no alignment).

This proves the files are laid out for 16 KB devices. It is not a runtime
test: playback on a 16 KB device or emulator is still needed.
See https://developer.android.com/guide/practices/page-sizes

Usage: python3 qa/check_16kb.py app-arm64-v8a-release.apk [...]
Exit code 1 if any 64-bit library fails.
"""
import struct
import sys
import zipfile

PAGE = 16384
ABIS_64 = ('arm64-v8a', 'x86_64')


def load_alignments(data: bytes):
    """p_align of each PT_LOAD segment, or None if this is not a 64-bit ELF."""
    if len(data) < 64 or data[:4] != b'\x7fELF' or data[4] != 2:
        return None
    endian = '<' if data[5] == 1 else '>'
    phoff, = struct.unpack_from(endian + 'Q', data, 0x20)
    phentsize, phnum = struct.unpack_from(endian + 'HH', data, 0x36)
    out = []
    for i in range(phnum):
        off = phoff + i * phentsize
        if off + 56 > len(data):
            break
        p_type, = struct.unpack_from(endian + 'I', data, off)
        if p_type == 1:  # PT_LOAD
            p_align, = struct.unpack_from(endian + 'Q', data, off + 48)
            out.append(p_align)
    return out


def check_apk(path: str):
    """Returns a list of (library, problem) for 64-bit libraries in [path]."""
    problems = []
    checked = 0
    with zipfile.ZipFile(path) as z:
        for info in z.infolist():
            parts = info.filename.split('/')
            # APK: lib/<abi>/x.so; App Bundle: <module>/lib/<abi>/x.so
            if parts[:1] != ['lib'] and parts[1:2] == ['lib']:
                parts = parts[1:]
            if len(parts) != 3 or parts[0] != 'lib' or parts[1] not in ABIS_64 or not parts[2].endswith('.so'):
                continue
            checked += 1
            aligns = load_alignments(z.read(info))
            if aligns is None:
                problems.append((info.filename, 'not a 64-bit ELF file'))
                continue
            low = [a for a in aligns if a < PAGE]
            if not aligns or low:
                problems.append((info.filename, f'LOAD segment alignment {min(aligns) if aligns else "none"} < {PAGE}'))
            # Offsets matter in an APK only; Play builds the APKs from a bundle.
            if info.compress_type == zipfile.ZIP_STORED and not path.endswith('.aab'):
                # Local header: 30 bytes + name + extra, then the data.
                with open(path, 'rb') as f:
                    f.seek(info.header_offset)
                    header = f.read(30)
                name_len, extra_len = struct.unpack_from('<HH', header, 26)
                data_offset = info.header_offset + 30 + name_len + extra_len
                if data_offset % PAGE:
                    problems.append((info.filename, f'stored uncompressed at offset {data_offset}, not 16 KB aligned'))
    return checked, problems


def main(paths):
    failed = False
    for path in paths:
        checked, problems = check_apk(path)
        for lib, why in problems:
            print(f'FAIL {path}: {lib}: {why}')
        if problems:
            failed = True
        else:
            print(f'PASS {path}: {checked} 64-bit libraries 16 KB aligned (static check)')
    return 1 if failed else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
