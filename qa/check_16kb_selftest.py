#!/usr/bin/env python3
"""Self-test for qa/check_16kb.py with synthetic APKs (no Android SDK needed)."""
import pathlib
import struct
import sys
import tempfile
import zipfile

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import check_16kb  # noqa: E402


def elf(align: int) -> bytes:
    header = bytearray(64)
    header[:4] = b'\x7fELF'
    header[4] = 2  # 64-bit
    header[5] = 1  # little endian
    struct.pack_into('<Q', header, 0x20, 64)      # e_phoff
    struct.pack_into('<HH', header, 0x36, 56, 1)  # e_phentsize, e_phnum
    ph = bytearray(56)
    struct.pack_into('<I', ph, 0, 1)              # PT_LOAD
    struct.pack_into('<Q', ph, 48, align)         # p_align
    return bytes(header + ph)


def apk(path, libs, stored_offset_pad=None):
    with zipfile.ZipFile(path, 'w') as z:
        z.writestr('AndroidManifest.xml', b'x', compress_type=zipfile.ZIP_DEFLATED)
        for name, data, stored in libs:
            info = zipfile.ZipInfo(name)
            info.compress_type = zipfile.ZIP_STORED if stored else zipfile.ZIP_DEFLATED
            if stored and stored_offset_pad is not None:
                # Pad the local header's extra field so the data lands on a boundary.
                here = z.fp.tell()
                base = here + 30 + len(name.encode())
                pad = (-base) % stored_offset_pad
                if pad and pad < 4:
                    pad += stored_offset_pad
                info.extra = (struct.pack('<HH', 0xD935, pad - 4) + b'\0' * (pad - 4)) if pad else b''
            z.writestr(info, data)


def expect(label, cond):
    print(('PASS ' if cond else 'FAIL ') + label)
    if not cond:
        sys.exit(1)


with tempfile.TemporaryDirectory() as tmp:
    t = pathlib.Path(tmp)
    good = t / 'good.apk'
    apk(good, [('lib/arm64-v8a/libmpv.so', elf(16384), False), ('lib/armeabi-v7a/libold.so', b'\x7fELF\x01', False)])
    n, problems = check_16kb.check_apk(str(good))
    expect('16 KB ELF segments pass; 32-bit libraries are not checked', n == 1 and not problems)

    bad = t / 'bad.apk'
    apk(bad, [('lib/x86_64/libavcodec.so', elf(4096), False)])
    _, problems = check_16kb.check_apk(str(bad))
    expect('4 KB ELF segment alignment fails', len(problems) == 1 and '4096' in problems[0][1])

    stored_bad = t / 'stored_bad.apk'
    apk(stored_bad, [('lib/arm64-v8a/libflutter.so', elf(16384), True)])
    _, problems = check_16kb.check_apk(str(stored_bad))
    expect('uncompressed library off a 16 KB boundary fails', any('offset' in p[1] for p in problems))

    stored_good = t / 'stored_good.apk'
    apk(stored_good, [('lib/arm64-v8a/libflutter.so', elf(16384), True)], stored_offset_pad=16384)
    _, problems = check_16kb.check_apk(str(stored_good))
    expect('uncompressed library on a 16 KB boundary passes', not problems)

    aab = t / 'bundle.aab'
    apk(aab, [('base/lib/arm64-v8a/libmpv.so', elf(4096), True), ('base/lib/x86_64/libok.so', elf(16384), True)])
    n, problems = check_16kb.check_apk(str(aab))
    expect('App Bundle libraries are found under base/lib; only ELF alignment counts',
           n == 2 and len(problems) == 1 and '4096' in problems[0][1])

    expect('command line exit codes', check_16kb.main([str(good)]) == 0 and check_16kb.main([str(bad)]) == 1)
print('check_16kb self-test passed')
