#!/usr/bin/env python3
"""Validate source packaging and simulate the shell scaffold step (no Flutter compilation)."""
import pathlib, plistlib, subprocess, tempfile, shutil, os, re, base64, xml.etree.ElementTree as ET
import yaml
root=pathlib.Path(__file__).resolve().parents[1]
def check(name, condition):
    assert condition,name
    print('PASS',name)
pub=yaml.safe_load((root/'pubspec.yaml').read_text())
check('pubspec application/version/test SDK declarations',pub['name']=='flexplayer' and pub['version']=='1.5.0+8' and all(pub['dev_dependencies'][x]['sdk']=='flutter' for x in ('flutter_test','integration_test')))
for name in ['build','deep-test']:
    doc=yaml.load((root/f'.github/workflows/{name}.yml').read_text(),Loader=yaml.BaseLoader)
    check(f'{name} workflow YAML and triggers','workflow_dispatch' in doc['on'] and set(doc['jobs'])=={'android','macos'})
    if name=='deep-test':
        check('Android API matrix 24-37',list(map(int,doc['jobs']['android']['strategy']['matrix']['api']))==list(range(24,38)))
        check('macOS matrix includes Intel and Apple Silicon',len(doc['jobs']['macos']['strategy']['matrix']['runner'])==4)
manifest=ET.parse(root/'native/android/app/src/main/AndroidManifest.xml').getroot()
ns='{http://schemas.android.com/apk/res/android}'
activity=manifest.find('application/activity')
check('manifest launch activity and Flutter metadata',activity.get(ns+'name')=='.MainActivity' and activity.get(ns+'exported')=='true' and any(x.get(ns+'name')=='flutter_deeplinking_enabled' and x.get(ns+'value')=='false' for x in activity.findall('meta-data')))
for p in (root/'native/macos/Runner').glob('*.plist'):
    check(f'Apple plist {p.name}',isinstance(plistlib.loads(p.read_bytes()),dict))
for p in (root/'native/macos/Runner').glob('*.entitlements'):
    check(f'Apple entitlements {p.name}',isinstance(plistlib.loads(p.read_bytes()),dict))
for name in ['lib/native_bridge.dart','native/macos/Runner/MainFlutterWindow.swift','native/android/app/src/main/kotlin/com/flexplayer/flexplayer/MainActivity.kt']:
    check(f'channel consistency: {name}', 'flexplayer/native' in (root/name).read_text())
subprocess.run(['bash','-n',str(root/'scripts/prepare.sh')],check=True); check('Bash syntax',True)
if shutil.which('swiftc'):
    subprocess.run(['swiftc','-frontend','-parse',*map(str,(root/'native/macos/Runner').glob('*.swift'))],check=True); check('Swift syntax parse (not Cocoa typechecking)',True)
# Validate generated test-only base64 data matches the host-tested binary fixtures exactly.
s=(root/'integration_test/fixtures.g.dart').read_text(); fixtures={}
for name,data in re.findall(r"  '([^']+)':\n((?:    '[A-Za-z0-9+/=]+'[,]?\n)+)",s):
    fixtures[name]=base64.b64decode(''.join(re.findall(r"'([^']+)'",data)),validate=True)
check('all 14 test-only media payloads match binary samples',len(fixtures)==14 and all((root/'qa/fixtures'/n).read_bytes()==v for n,v in fixtures.items()))
with tempfile.TemporaryDirectory() as d:
    tmp=pathlib.Path(d); project=tmp/'project'; project.mkdir()
    for name in ['scripts','lib','native']:
        shutil.copytree(root/name,project/name)
    shutil.copy(root/'pubspec.yaml',project/'pubspec.yaml')
    stub=tmp/'flutter'; stub.write_text('''#!/bin/bash
set -eu
if [[ "$1" == create ]]; then
  dest="${@: -1}"
  mkdir -p "$dest/android/app/src/main"
  echo generated > "$dest/.metadata"
  echo generated > "$dest/android/app/src/main/AndroidManifest.xml"
elif [[ "$1 $2" != "pub get" ]]; then
  exit 99
fi
'''); stub.chmod(0o755)
    env=dict(os.environ,PATH=str(tmp)+':'+os.environ['PATH'])
    main=(project/'lib/main.dart').read_bytes(); pubspec=(project/'pubspec.yaml').read_bytes()
    for _ in range(2): subprocess.run(['bash','scripts/prepare.sh','android'],cwd=project,env=env,check=True,capture_output=True)
    check('mock scaffold and re-run preserve Dart/pubspec',main==(project/'lib/main.dart').read_bytes() and pubspec==(project/'pubspec.yaml').read_bytes())
    native=project/'native/android/app/src/main/AndroidManifest.xml'
    check('mock scaffold receives native overlay',native.read_bytes()==(project/'android/app/src/main/AndroidManifest.xml').read_bytes())
    check('invalid platform rejected',subprocess.run(['bash','scripts/prepare.sh','unknown'],cwd=project,env=env,capture_output=True).returncode==2)
