#!/usr/bin/env python3
"""Sets the release identity in its one source, pubspec.yaml, and the copies
that must match it (lib/version.dart). Android versionName/versionCode, the Mac
CFBundleShortVersionString/CFBundleVersion and the Windows version resource all
come from pubspec.yaml through Flutter; the Windows installer gets it from the
workflow. The build number must grow with every release, or Android will not
install the update.

Usage: python3 scripts/set_version.py 1.7.1+12
"""
import pathlib
import re
import sys

root = pathlib.Path(__file__).resolve().parents[1]


def current():
    m = re.search(r'^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$', (root / 'pubspec.yaml').read_text(), re.M)
    if not m:
        sys.exit('pubspec.yaml has no version: X.Y.Z+N line')
    return m.group(1), int(m.group(2))


def main(arg):
    m = re.fullmatch(r'(\d+\.\d+\.\d+)\+(\d+)', arg or '')
    if not m:
        sys.exit(__doc__)
    name, build = m.group(1), int(m.group(2))
    _, old_build = current()
    if build <= old_build:
        sys.exit(f'Build number {build} must be greater than the current {old_build}.')
    pub = root / 'pubspec.yaml'
    pub.write_text(re.sub(r'^version:.*$', f'version: {name}+{build}', pub.read_text(), count=1, flags=re.M))
    ver = root / 'lib/version.dart'
    ver.write_text(re.sub(r"const String kVersion = '[^']*';", f"const String kVersion = '{name}';", ver.read_text()))
    print(f'version {name}+{build}')


if __name__ == '__main__':
    main(sys.argv[1] if len(sys.argv) > 1 else '')
