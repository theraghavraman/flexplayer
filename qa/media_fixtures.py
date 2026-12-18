#!/usr/bin/env python3
"""Generate synthetic media, probe/decode on host FFmpeg, and emit test-only Dart data.
No copyrighted media or production assets are included. Host decode != app playback.
"""
import base64, concurrent.futures, json, pathlib, subprocess, sys, tempfile
root = pathlib.Path(__file__).resolve().parents[1]
video = ['-f','lavfi','-i','testsrc2=size=128x96:rate=12:duration=3']
audio = ['-f','lavfi','-i','sine=frequency=440:sample_rate=48000:duration=3']
# Name, type, expected video/audio codec, encoding arguments.
CASES = [
 ('h264.mp4','video','h264','aac', ['-c:v','libx264','-preset','ultrafast','-c:a','aac']),
 ('hevc.mkv','video','hevc','aac', ['-c:v','libx265','-preset','ultrafast','-x265-params','pools=1:frame-threads=1:log-level=error','-c:a','aac']),
 ('vp9.webm','video','vp9','opus', ['-c:v','libvpx-vp9','-deadline','realtime','-cpu-used','8','-c:a','libopus']),
 ('av1.mkv','video','av1','opus', ['-c:v','libaom-av1','-cpu-used','8','-c:a','libopus']),
 ('mpeg4.avi','video','mpeg4','mp3',['-c:v','mpeg4','-c:a','libmp3lame']),
 ('mpeg2.ts','video','mpeg2video','mp2',['-c:v','mpeg2video','-c:a','mp2']),
 ('wmv.wmv','video','wmv2','wmav2',['-c:v','wmv2','-c:a','wmav2']),
 ('prores.mov','video','prores','pcm_s16le',['-c:v','prores','-pix_fmt','yuv422p10le','-c:a','pcm_s16le']),
 ('mp3.mp3','audio',None,'mp3',['-c:a','libmp3lame']),
 ('flac.flac','audio',None,'flac',['-c:a','flac']),
 ('opus.ogg','audio',None,'opus',['-c:a','libopus']),
 ('pcm.wav','audio',None,'pcm_s16le',['-c:a','pcm_s16le']),
 ('dts.mka','audio',None,'dts',['-c:a','dca','-strict','-2']),
 ('truehd.mka','audio',None,'truehd',['-c:a','truehd','-strict','-2']),
]

def run(args):
    p=subprocess.run(args,capture_output=True,text=True,timeout=60)
    if p.returncode: raise RuntimeError(p.stderr[-1000:])
    return p.stdout

def make(case, directory):
    name, typ, vc, ac, opts=case
    p=directory/name
    run(['ffmpeg','-y','-v','error','-filter_threads','1']+(video+audio if typ=='video' else audio)+['-threads','1']+opts+['-t','3',str(p)])
    streams=json.loads(run(['ffprobe','-v','error','-show_streams','-of','json',str(p)]))['streams']
    actual={x['codec_type']:x['codec_name'] for x in streams}
    assert actual.get('video')==vc and actual.get('audio')==ac, actual
    run(['ffmpeg','-v','error','-xerror','-threads','1','-i',str(p),'-map','0:v?','-map','0:a?','-f','null','-'])
    return {'file':name,'kind':typ,'video':vc,'audio':ac,'size':p.stat().st_size,'result':'PASS'}

with tempfile.TemporaryDirectory() as tmp:
    d=pathlib.Path(tmp)
    results=[]
    with concurrent.futures.ThreadPoolExecutor(max_workers=3) as pool:
        futures=[pool.submit(make,c,d) for c in CASES]
        for c,f in zip(CASES,futures):
            try: r=f.result()
            except Exception as e: r={'file':c[0],'result':'FAIL','error':str(e)}
            results.append(r); print(json.dumps(r),flush=True)
    # Verify malformed input is rejected by host FFmpeg.
    bad=d/'corrupt.mp4'; bad.write_bytes(b'not a real media file')
    proc=subprocess.run(['ffmpeg','-v','error','-xerror','-i',str(bad),'-f','null','-'],capture_output=True)
    results.append({'file':'corrupt.mp4','result':'PASS' if proc.returncode else 'FAIL','expected':'decode rejection'})
    print(json.dumps(results[-1]),flush=True)
    if any(x['result']!='PASS' for x in results): sys.exit(1)
    # Test-only data compiled into integration test target, not the production application.
    lines=['// Generated from synthetic FFmpeg fixtures by qa/media_fixtures.py.', 'const mediaFixtures = <String, String>{']
    for name,*_ in CASES:
        lines.append(f"  '{name}':")
        encoded=base64.b64encode((d/name).read_bytes()).decode()
        lines.extend("    '"+encoded[i:i+120]+"'" for i in range(0,len(encoded),120))
        lines[-1]+=','
    lines.append('};')
    lines.append('const audioOnlyFixtures = <String>{'+', '.join(repr(x[0]) for x in CASES if x[1]=='audio')+'};')
    (root/'integration_test/fixtures.g.dart').write_text('\n'.join(lines)+'\n')
    # Make fixtures available separately for manual real-device tests.
    output=root/'qa/fixtures'; output.mkdir(exist_ok=True)
    for c in CASES:
        (output/c[0]).write_bytes((d/c[0]).read_bytes())
    (output/'corrupt.mp4').write_bytes(bad.read_bytes())
    (root/'qa/media_results.json').write_text(json.dumps(results,indent=2)+'\n')
