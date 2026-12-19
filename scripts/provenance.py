#!/usr/bin/env python3
"""Writes <dist>/provenance-<platform>.json: what was built, from which commit,
with which toolchain, and each file's SHA-256 and size. Used by the build
workflow; the release job checks that every platform came from the tagged commit.

Usage: python3 scripts/provenance.py <platform> <dist-dir> [signing-status]
"""
import datetime
import hashlib
import json
import os
import pathlib
import platform
import subprocess
import sys


def sha256(path):
    h = hashlib.sha256()
    with open(path, 'rb') as f:
        for block in iter(lambda: f.read(1 << 20), b''):
            h.update(block)
    return h.hexdigest()


def flutter_version():
    try:
        out = subprocess.run(['flutter', '--version', '--machine'], capture_output=True, text=True,
                             timeout=120, shell=os.name == 'nt').stdout
        info = json.loads(out[out.index('{'):])
        return {k: info.get(k) for k in ('frameworkVersion', 'frameworkRevision', 'dartSdkVersion', 'channel')}
    except Exception as e:  # recorded, not fatal
        return {'error': str(e)[:200]}


def main(target, dist, signing='unknown'):
    dist = pathlib.Path(dist)
    files = sorted(p for p in dist.iterdir() if p.is_file() and not p.name.startswith('provenance-'))
    root = pathlib.Path(__file__).resolve().parents[1]
    version = next(l.split(':', 1)[1].strip() for l in (root / 'pubspec.yaml').read_text().splitlines()
                   if l.startswith('version:'))
    record = {
        'platform': target,
        'version': version,
        'commit': os.environ.get('GITHUB_SHA', 'local'),
        'ref': os.environ.get('GITHUB_REF', ''),
        'workflow_run': os.environ.get('GITHUB_RUN_ID', ''),
        'runner': {'os': os.environ.get('RUNNER_OS', platform.system()),
                   'arch': os.environ.get('RUNNER_ARCH', platform.machine())},
        'built_at': datetime.datetime.now(datetime.timezone.utc).isoformat(timespec='seconds'),
        'flutter': flutter_version(),
        'signing': signing,
        'files': [{'name': p.name, 'sha256': sha256(p), 'bytes': p.stat().st_size} for p in files],
    }
    out = dist / f'provenance-{target}.json'
    out.write_text(json.dumps(record, indent=2) + '\n')
    print(out.read_text())


if __name__ == '__main__':
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    main(*sys.argv[1:4])
