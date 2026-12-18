#!/usr/bin/env python3
"""Post-build integrity and ELF architecture checks for split APKs."""
from pathlib import Path
import zipfile, struct, sys
root=Path(sys.argv[1]) if len(sys.argv)>1 else Path('build/app/outputs/flutter-apk')
for abi,machine in [('armeabi-v7a',40),('arm64-v8a',183),('x86_64',62)]:
    p=root/f'app-{abi}-release.apk'
    with zipfile.ZipFile(p) as z:
        assert z.testzip() is None, p
        names=z.namelist()
        assert 'AndroidManifest.xml' in names and 'classes.dex' in names, p
        libs=[n for n in names if n.startswith('lib/') and n.endswith('.so')]
        assert libs and all(n.split('/')[1]==abi for n in libs), (p,libs)
        for name in ('libapp.so','libflutter.so'):
            assert f'lib/{abi}/{name}' in libs, (p,name)
        assert any('mpv' in n.lower() for n in libs), (p,'missing native mpv library')
        for name in libs:
            header=z.read(name)[:20]
            assert header[:4]==b'\x7fELF' and header[5]==1 and struct.unpack('<H',header[18:20])[0]==machine,(p,name)
        print('PASS',p.name,len(libs),'matching native libraries')
