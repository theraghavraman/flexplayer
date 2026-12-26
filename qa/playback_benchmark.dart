// QA probe, not part of the app: plays clips in a real window and records how
// well they play. FLEX_BENCH_PLAN is a JSON list of runs:
//   {"file": "/x.mp4", "label": "base", "seconds": 8, "size": "source",
//    "props": {"hwdec": "auto"}, "hwdec": null, "shot": "/x.png"}
// "size" is source (media_kit's default), display (window pixels) or WxH.
// Results go to FLEX_BENCH_OUT, one JSON object per line, then the app quits.
// See qa/README_playback_benchmark.md.
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ffi/ffi.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:flexplayer/frame_grab.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  runApp(const MaterialApp(debugShowCheckedModeBanner: false, home: _Bench()));
}

class _Bench extends StatefulWidget {
  const _Bench();
  @override
  State<_Bench> createState() => _BenchState();
}

class _BenchState extends State<_Bench> {
  final GlobalKey _key = GlobalKey();
  Player? player;
  VideoController? controller;
  int _frames = 0;
  final List<int> _rasterUs = [];

  @override
  void initState() {
    super.initState();
    SchedulerBinding.instance.addTimingsCallback((t) {
      _frames += t.length;
      _rasterUs.addAll(t.map((f) => f.rasterDuration.inMicroseconds));
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  /// Frames Flutter really picked up, from the optional counter library (see
  /// the README): count, median/p95/longest gap in ms, gaps over 25 and 42 ms.
  List<double>? _shown({bool reset = false}) {
    try {
      final f = ffi.DynamicLibrary.process().lookupFunction<ffi.Void Function(ffi.Pointer<ffi.Double>, ffi.Int),
          void Function(ffi.Pointer<ffi.Double>, int)>('flexbench_stats');
      final o = calloc<ffi.Double>(7);
      f(o, reset ? 1 : 0);
      final r = List<double>.of(o.asTypedList(7));
      calloc.free(o);
      return r[6] == 1 ? r : null;
    } catch (_) {
      return null;
    }
  }

  Future<int> _gpu() async {
    if (!Platform.isMacOS) return 0;
    final r = await Process.run('/usr/sbin/ioreg', ['-r', '-d', '1', '-c', 'IOAccelerator']);
    return int.tryParse(RegExp(r'"Device Utilization %"=(\d+)').firstMatch('${r.stdout}')?.group(1) ?? '') ?? 0;
  }

  Future<String> _prop(String name) async {
    try {
      return await (player!.platform as NativePlayer).getProperty(name);
    } catch (_) {
      return '';
    }
  }

  Future<double> _num(String name) async => double.tryParse(await _prop(name)) ?? 0;

  Future<double> _cpuSeconds() async {
    final r = await Process.run('/bin/ps', ['-o', 'cputime=', '-p', '$pid']);
    final parts = r.stdout.toString().trim().split(RegExp('[:-]')).map(double.parse).toList();
    return parts.fold<double>(0, (a, b) => a * 60 + b);
  }

  Future<bool> _until(Future<bool> Function() test, int ms) async {
    final end = Stopwatch()..start();
    while (end.elapsedMilliseconds < ms) {
      if (await test()) return true;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    return false;
  }

  Future<void> _run() async {
    final plan = (jsonDecode(File(Platform.environment['FLEX_BENCH_PLAN']!).readAsStringSync()) as List).cast<Map<String, dynamic>>();
    final out = File(Platform.environment['FLEX_BENCH_OUT']!);
    await Future<void>.delayed(const Duration(seconds: 1));
    for (final run in plan) {
      Map<String, Object?> r;
      try {
        r = await _one(run).timeout(const Duration(seconds: 60));
      } catch (e) {
        r = {'error': '$e'};
      }
      out.writeAsStringSync('${jsonEncode({'file': (run['file'] as String).split('/').last, 'label': run['label'], ...r})}\n', mode: FileMode.append, flush: true);
      await player?.dispose();
      setState(() => controller = player = null);
      await Future<void>.delayed(const Duration(milliseconds: 700));
    }
    exit(0);
  }

  Future<Map<String, Object?>> _one(Map<String, dynamic> run) async {
    final log = <String>{};
    final p = Player(configuration: const PlayerConfiguration(libass: true, bufferSize: 64 * 1024 * 1024, logLevel: MPVLogLevel.warn));
    p.stream.log.listen((l) => log.length < 6 ? log.add('${l.prefix}: ${l.text}'.trim()) : null);
    player = p;
    final size = run['size'] as String? ?? 'source';
    final view = View.of(context);
    int? w, h;
    if (size.contains('x')) {
      w = int.parse(size.split('x')[0]);
      h = int.parse(size.split('x')[1]);
    }
    setState(() => controller = VideoController(p, configuration: VideoControllerConfiguration(enableHardwareAcceleration: true, hwdec: run['hwdec'] as String?, width: w, height: h)));
    final native = p.platform as NativePlayer;
    await controller!.platform.future;
    for (final e in ((run['props'] as Map?) ?? {}).entries) {
      await native.setProperty('${e.key}', '${e.value}');
    }
    final clock = Stopwatch()..start();
    await p.open(Media(run['file'] as String));
    await _until(() async => await _num('time-pos') > 0.02, 20000);
    final startMs = clock.elapsedMilliseconds;
    if (size == 'display') {
      final sw = await _num('video-params/dw'), sh = await _num('video-params/dh');
      final box = view.physicalSize;
      final k = [box.width / sw, box.height / sh, 1.0].reduce((a, b) => a < b ? a : b);
      await controller!.setSize(width: (sw * k).round(), height: (sh * k).round());
    }
    await Future<void>.delayed(const Duration(milliseconds: 1500)); // settle
    final seconds = (run['seconds'] as num? ?? 8).toDouble();
    final drop0 = await _num('frame-drop-count'), dec0 = await _num('decoder-frame-drop-count');
    final delay0 = await _num('vo-delayed-frame-count'), pos0 = await _num('time-pos');
    final cpu0 = await _cpuSeconds();
    _shown(reset: true);
    _frames = 0;
    _rasterUs.clear();
    final gpu = <int>[];
    final watch = Stopwatch()..start();
    var worst = 0.0, sum = 0.0, n = 0;
    while (watch.elapsedMilliseconds < seconds * 1000) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final a = (await _num('avsync')).abs();
      if (a > worst) worst = a;
      sum += a;
      if (n++ % 4 == 1) gpu.add(await _gpu());
    }
    final wall = watch.elapsedMicroseconds / 1e6;
    final frames = _frames;
    final shown = _shown();
    final raster = [..._rasterUs]..sort();
    final r = <String, Object?>{
      'win': '${view.physicalSize.width.round()}x${view.physicalSize.height.round()}@${view.devicePixelRatio}',
      'codec': await _prop('video-codec-name'),
      'src': '${await _prop('video-params/w')}x${await _prop('video-params/h')}',
      'pix': await _prop('video-params/hw-pixelformat'),
      'gamma': await _prop('video-params/gamma'),
      'hwdec': await _prop('hwdec-current'),
      'fps': double.parse((await _num('container-fps')).toStringAsFixed(2)),
      'speed': double.parse((((await _num('time-pos')) - pos0) / wall).toStringAsFixed(3)),
      'drawn': shown == null ? null : double.parse((shown[0] / wall).toStringAsFixed(1)),
      'gapP95': shown?[2].round(),
      'gapMax': shown?[3].round(),
      'late': shown?[4].round(),
      'uiFrames': frames,
      'gpuPct': gpu.isEmpty ? null : gpu.reduce((a, b) => a + b) ~/ gpu.length,
      'voDrop': (await _num('frame-drop-count')) - drop0,
      'decDrop': (await _num('decoder-frame-drop-count')) - dec0,
      'delayed': (await _num('vo-delayed-frame-count')) - delay0,
      'avAvgMs': (sum / n * 1000).round(),
      'avMaxMs': (worst * 1000).round(),
      'cpuPct': (((await _cpuSeconds()) - cpu0) / wall * 100).round(),
      'rssMB': ProcessInfo.currentRss ~/ 1048576,
      'rasterMs': raster.isEmpty ? null : raster[raster.length ~/ 2] / 1000,
      'startMs': startMs,
    };
    if (run['seek'] != false) {
      final times = <int>[];
      for (final t in [2.0, 9.0, 5.0]) {
        final s = Stopwatch()..start();
        await native.command(['seek', '$t', 'absolute']);
        await Future<void>.delayed(const Duration(milliseconds: 15));
        await _until(() async => await _prop('seeking') == 'no' && (await _num('time-pos') - t).abs() < 1.5, 8000);
        times.add(s.elapsedMilliseconds);
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      r['seekMs'] = times;
    }
    if (run['shot'] != null) {
      await p.pause();
      await native.command(['seek', '${run['shotAt'] ?? 5}', 'absolute+exact']);
      await Future<void>.delayed(const Duration(milliseconds: 900));
      final image = await (_key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: view.devicePixelRatio);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File(run['shot'] as String).writeAsBytesSync(png!.buffer.asUint8List());
    }
    if (run['capture'] != null) {
      final info = await captureFrameToFile(p, run['capture'] as String, subtitles: run['captureSubtitles'] == true);
      if (info != null) {
        r['capture'] = '${info.width}x${info.height} ${info.bitDepth}-bit';
      } else {
        // The app's fallback for engines without a PNG encoder (the Mac's).
        final raw = await grabFrame(p, subtitles: run['captureSubtitles'] == true);
        if (raw != null) File(run['capture'] as String).writeAsBytesSync(raw.png);
        r['capture'] = raw == null ? 'failed' : '${raw.width}x${raw.height} raw';
      }
    }
    r['log'] = log.toList();
    return r;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        body: RepaintBoundary(
          key: _key,
          child: controller == null ? const SizedBox.expand() : Video(controller: controller!, controls: NoVideoControls),
        ),
      );
}
