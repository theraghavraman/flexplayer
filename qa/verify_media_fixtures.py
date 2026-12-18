#!/usr/bin/env python3
"""Decode the existing test fixtures on host FFmpeg; does not run FlexPlayer."""
import json
from pathlib import Path
import subprocess

root = Path(__file__).resolve().parents[1]
expected = json.loads((root / 'qa/media_results.json').read_text())
for item in expected:
    name = item['file']
    path = root / 'qa/fixtures' / name
    decode = subprocess.run(
        ['ffmpeg', '-v', 'error', '-xerror', '-threads', '1', '-i', str(path),
         '-map', '0:v?', '-map', '0:a?', '-f', 'null', '-'], capture_output=True, timeout=60,
    )
    if name == 'corrupt.mp4':
        assert decode.returncode != 0, 'Corrupt file accepted'
    else:
        assert decode.returncode == 0, (name, decode.stderr.decode())
        probe = subprocess.check_output(['ffprobe', '-v', 'error', '-show_streams', '-of', 'json', str(path)], timeout=30)
        actual = {s['codec_type']: s['codec_name'] for s in json.loads(probe)['streams']}
        assert actual.get('video') == item.get('video') and actual.get('audio') == item.get('audio'), (name, actual)
    print('PASS', name, flush=True)
