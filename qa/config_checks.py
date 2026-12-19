#!/usr/bin/env python3
"""Validate source packaging and simulate the shell scaffold step (no Flutter compilation)."""
import pathlib, plistlib, subprocess, tempfile, shutil, os, re, base64, xml.etree.ElementTree as ET
import yaml
root=pathlib.Path(__file__).resolve().parents[1]
def check(name, condition):
    assert condition,name
    print('PASS',name)
pub=yaml.safe_load((root/'pubspec.yaml').read_text())
check('pubspec application/version/test SDK declarations',pub['name']=='flexplayer' and re.fullmatch(r'\d+\.\d+\.\d+\+\d+',pub['version']) and all(pub['dev_dependencies'][x]['sdk']=='flutter' for x in ('flutter_test','integration_test')))
check('one release identity: lib/version.dart matches pubspec.yaml',f"kVersion = '{pub['version'].split('+')[0]}'" in (root/'lib/version.dart').read_text())
check('release notes exist for this version',(root/f"RELEASE_NOTES_{pub['version'].split('+')[0]}.md").is_file())
for name in ['build','deep-test']:
    doc=yaml.load((root/f'.github/workflows/{name}.yml').read_text(),Loader=yaml.BaseLoader)
    jobs={'android','macos','windows','release'} if name=='build' else {'android','macos'}
    check(f'{name} workflow YAML and triggers','workflow_dispatch' in doc['on'] and set(doc['jobs'])==jobs)
    if name=='build':
        check('workflow token read-only by default',doc['permissions']=={'contents':'read'})
        rel=doc['jobs']['release']
        check('only the tag-gated release job can write',rel['if']=="startsWith(github.ref, 'refs/tags/v')" and rel['permissions']=={'contents':'write'} and all('permissions' not in doc['jobs'][j] for j in ('android','macos','windows')))
        check('release waits for all three platforms',set(rel['needs'])=={'android','macos','windows'})
    if name=='deep-test':
        check('Android API matrix 24-37',list(map(int,doc['jobs']['android']['strategy']['matrix']['api']))==list(range(24,38)))
        check('macOS matrix includes Intel and Apple Silicon',len(doc['jobs']['macos']['strategy']['matrix']['runner'])==4)
manifest=ET.parse(root/'native/android/app/src/main/AndroidManifest.xml').getroot()
ns='{http://schemas.android.com/apk/res/android}'
activity=manifest.find('application/activity')
app=manifest.find('application')
check('security audit: cleartext traffic disabled',app.get(ns+'usesCleartextTraffic')=='false')
check('security audit: Sentry not auto-initialised (consent first)',any(m.get(ns+'name')=='io.sentry.auto-init' and m.get(ns+'value')=='false' for m in app.findall('meta-data')))
check('security audit: no HLS playlist intent filters','mpegurl' not in (root/'native/android/app/src/main/AndroidManifest.xml').read_text())
check('security audit: app not debuggable in manifest',app.get(ns+'debuggable') in (None,'false'))
check('privacy: no Android cloud backup or device transfer of settings',app.get(ns+'allowBackup')=='false' and app.get(ns+'dataExtractionRules')=='@xml/data_extraction_rules' and (root/'native/android/app/src/main/res/xml/data_extraction_rules.xml').is_file())
check('manifest launch activity and Flutter metadata',activity.get(ns+'name')=='.MainActivity' and activity.get(ns+'exported')=='true' and any(x.get(ns+'name')=='flutter_deeplinking_enabled' and x.get(ns+'value')=='false' for x in activity.findall('meta-data')))
for p in (root/'native/macos/Runner').glob('*.plist'):
    check(f'Apple plist {p.name}',isinstance(plistlib.loads(p.read_bytes()),dict))
for p in (root/'native/macos/Runner').glob('*.entitlements'):
    check(f'Apple entitlements {p.name}',isinstance(plistlib.loads(p.read_bytes()),dict))
for name in ['lib/native_bridge.dart','native/macos/Runner/MainFlutterWindow.swift','native/windows/runner/flutter_window.cpp','native/android/app/src/main/kotlin/com/flexplayer/flexplayer/MainActivity.kt']:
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
  mkdir -p "$dest/android/app/src/main" "$dest/windows/runner"
  echo generated > "$dest/.metadata"
  echo generated > "$dest/android/app/src/main/AndroidManifest.xml"
  echo 'android { }' > "$dest/android/app/build.gradle.kts"
  echo 'set(BINARY_NAME "flexplayer")' > "$dest/windows/CMakeLists.txt"
  echo 'window.Create(L"flexplayer", origin, size)' > "$dest/windows/runner/main.cpp"
  printf '%s\n' 'VALUE "CompanyName", "com.flexplayer"' 'VALUE "ProductName", "flexplayer"' 'VALUE "OriginalFilename", "flexplayer.exe"' > "$dest/windows/runner/Runner.rc"
elif [[ "$1 $2" != "pub get" ]]; then
  exit 99
fi
'''); stub.chmod(0o755)
    # Start without the CI signing variables, so the unsigned path is tested too.
    env={k:v for k,v in os.environ.items() if not k.startswith('FLEXPLAYER_')}
    env['PATH']=str(tmp)+':'+os.environ['PATH']
    main=(project/'lib/main.dart').read_bytes(); pubspec=(project/'pubspec.yaml').read_bytes()
    for _ in range(2): subprocess.run(['bash','scripts/prepare.sh','android'],cwd=project,env=env,check=True,capture_output=True)
    check('mock scaffold and re-run preserve Dart/pubspec',main==(project/'lib/main.dart').read_bytes() and pubspec==(project/'pubspec.yaml').read_bytes())
    native=project/'native/android/app/src/main/AndroidManifest.xml'
    check('mock scaffold receives native overlay',native.read_bytes()==(project/'android/app/src/main/AndroidManifest.xml').read_bytes())
    gradle=project/'android/app/build.gradle.kts'
    check('unsigned build leaves Gradle untouched',gradle.read_text().strip()=='android { }')
    shutil.rmtree(project/'android')
    signed=dict(env,FLEXPLAYER_KEYSTORE='/tmp/k.p12',FLEXPLAYER_KEYSTORE_PASSWORD='x')
    for _ in range(2): subprocess.run(['bash','scripts/prepare.sh','android'],cwd=project,env=signed,check=True,capture_output=True)
    g=gradle.read_text()
    check('release signing added once, secrets read from env not file',g.count('create("flexplayerRelease")')==1 and 'System.getenv("FLEXPLAYER_KEYSTORE_PASSWORD")' in g)
    for _ in range(2): subprocess.run(['bash','scripts/prepare.sh','windows'],cwd=project,env=env,check=True,capture_output=True)
    w=project/'windows'
    check('Windows scaffold named FlexPlayer',(w/'CMakeLists.txt').read_text().strip()=='set(BINARY_NAME "FlexPlayer")' and 'L"FlexPlayer"' in (w/'runner/main.cpp').read_text() and 'flexplayer' not in (w/'runner/Runner.rc').read_text().replace('FlexPlayer',''))
    check('Windows scaffold receives native overlay',(w/'runner/flutter_window.cpp').read_bytes()==(project/'native/windows/runner/flutter_window.cpp').read_bytes() and (w/'runner/resources/app_icon.ico').exists())
    check('invalid platform rejected',subprocess.run(['bash','scripts/prepare.sh','unknown'],cwd=project,env=env,capture_output=True).returncode==2)
