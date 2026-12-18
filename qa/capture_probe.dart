// QA probe, not part of the app: plays every video in FLEX_PROBE_FIXTURES,
// captures the paused frame with the app's own capture code (native mpv PNG
// and the older raw 8-bit grab) and writes the results as JSON to
// FLEX_PROBE_OUT, then quits. Build it as a separate Mac app with this file
// as the target (see qa/README_capture_probe.md).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:flexplayer/frame_grab.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  runApp(const MaterialApp(home: _Probe()));
}

class _Probe extends StatefulWidget {
  const _Probe();
  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  final Player player = Player(configuration: const PlayerConfiguration(logLevel: MPVLogLevel.warn));
  final List<String> mpvLog = [];
  late final VideoController controller = VideoController(player);
  String status = 'starting';

  @override
  void initState() {
    super.initState();
    player.stream.log.listen((l) => mpvLog.add('${l.prefix}: ${l.text}'.trim()));
    _run();
  }

  Future<String> _prop(String name) async {
    try {
      return await (player.platform as NativePlayer).getProperty(name);
    } catch (_) {
      return '';
    }
  }

  Future<void> _run() async {
    final env = Platform.environment;
    final dir = Directory(env['FLEX_PROBE_FIXTURES'] ?? '');
    final out = File(env['FLEX_PROBE_OUT'] ?? '${Directory.systemTemp.path}/flex_probe.json');
    final shots = Directory('${out.parent.path}/probe_shots')..createSync(recursive: true);
    final results = <Map<String, Object?>>[];
    final files = dir.listSync().whereType<File>().toList()..sort((a, b) => a.path.compareTo(b.path));
    for (final f in files) {
      final name = f.uri.pathSegments.last;
      setState(() => status = name);
      final r = <String, Object?>{'file': name};
      try {
        await player.open(Media(f.path));
        // Let a few frames decode, then hold still for the capture.
        final deadline = DateTime.now().add(const Duration(seconds: 20));
        while ((player.state.width ?? 0) == 0 && DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        await Future<void>.delayed(const Duration(milliseconds: 700));
        await player.pause();
        await Future<void>.delayed(const Duration(milliseconds: 300));
        r['source'] = {
          'w': await _prop('video-params/w'),
          'h': await _prop('video-params/h'),
          'pixelformat': await _prop('video-params/pixelformat'),
          'gamma': await _prop('video-params/gamma'),
          'primaries': await _prop('video-params/primaries'),
          'rotate': await _prop('video-params/rotate'),
        };
        r['displayed'] = {
          'dw': await _prop('video-out-params/dw'),
          'dh': await _prop('video-out-params/dh'),
          'rotate': await _prop('video-out-params/rotate'),
        };
        final path = '${shots.path}/${name.split('.').first}.png';
        final t0 = DateTime.now();
        final info = await captureFrameToFile(player, path, subtitles: false);
        r['native'] = info == null
            ? null
            : {
                'w': info.width,
                'h': info.height,
                'bitDepth': info.bitDepth,
                'colorType': info.colorType,
                'ms': DateTime.now().difference(t0).inMilliseconds,
                'bytes': File(path).lengthSync(),
                'path': path,
              };
        final t1 = DateTime.now();
        final raw = await grabFrame(player, subtitles: false);
        r['raw8bit'] = raw == null
            ? null
            : {'w': raw.width, 'h': raw.height, 'ms': DateTime.now().difference(t1).inMilliseconds};
        if (raw != null) File('${shots.path}/${name.split('.').first}_raw.png').writeAsBytesSync(raw.png);
      } catch (e) {
        r['error'] = e.toString();
      }
      results.add(r);
    }
    // Missing file and stopped player: native capture must return null and leave no file.
    await player.stop();
    final none = '${shots.path}/nothing_loaded.png';
    final empty = await captureFrameToFile(player, none, subtitles: false);
    results.add({'file': '(nothing loaded)', 'native': empty == null ? null : 'unexpected', 'leftFile': File(none).existsSync()});
    out.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(results));
    await player.dispose();
    exit(0);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        body: Stack(children: [
          Video(controller: controller, controls: NoVideoControls),
          Text(status, style: const TextStyle(color: Colors.white)),
        ]),
      );
}
