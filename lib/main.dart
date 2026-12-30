import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'app_theme.dart';
import 'action_queue.dart';
import 'crash_reporting.dart';
import 'dolby_vision.dart';
import 'error_log.dart';
import 'frame_grab.dart';
import 'library/library_model.dart';
import 'library/library_store.dart';
import 'library/library_view.dart';
import 'library/playlist_dialog.dart';
import 'network/media_transport.dart';
import 'network/network_page.dart';
import 'library/media_source.dart';
import 'native_bridge.dart';
import 'playback_extras.dart';
import 'play_pause_orb.dart';
import 'playback_policy.dart';
import 'safe_playback.dart';
import 'seek_bar.dart';
import 'settings_page.dart';
import 'subtitles/online_subtitles.dart';
import 'subtitles/subtitle_query.dart';
import 'version.dart';
import 'video_performance.dart';

const String kAppName = 'FlexPlayer';
const Color kAccent = FlexTheme.accent;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  // Errors go to the on-device log when the user turned it on in Settings.
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    previous?.call(details);
    ErrorLog.instance.record(details.exception, details.stack, context: details.context?.toString() ?? 'flutter');
  };
  ui.PlatformDispatcher.instance.onError = (error, stack) {
    ErrorLog.instance.record(error, stack, context: 'uncaught');
    return false;
  };
  if (Platform.isAndroid) {
    // Draw behind transparent system bars so the black library runs edge to edge.
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle.light.copyWith(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
    ));
  }
  SharedPreferences? prefs;
  try {
    prefs = await SharedPreferences.getInstance();
  } catch (_) {
    // Launch without crash reporting if the consent preference is unreadable.
  }
  await CrashReporting.instance.start(prefs, kVersion);
  runApp(const FlexPlayerApp());
}

class FlexPlayerApp extends StatelessWidget {
  const FlexPlayerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: kAppName,
      debugShowCheckedModeBanner: false,
      theme: FlexTheme.dark,
      home: const PlayerScreen(),
    );
  }
}

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key});

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> with WidgetsBindingObserver {
  static final bool _desktop = Platform.isMacOS || Platform.isWindows || Platform.isLinux;

  // libass renders styled ASS/SSA and picture subtitles (Blu-ray PGS, DVD VobSub)
  // inside the video. On Android it needs a bundled font file, so Flutter draws
  // text subtitles there instead.
  static final bool _libass = !Platform.isAndroid;

  late final Player player = Player(
    configuration: PlayerConfiguration(
      title: kAppName,
      libass: _libass,
      bufferSize: 64 * 1024 * 1024,
      protocolWhitelist: const ['file', 'fd', 'content', 'http', 'tcp', 'tls', 'udp', 'rtp', 'rtsp', 'rtmp', 'rtmps', 'srt', 'ftp'],
    ),
  );

  late final VideoController controller = VideoController(
    player,
    configuration: const VideoControllerConfiguration(enableHardwareAcceleration: true),
  );

  final List<StreamSubscription<dynamic>> _subs = [];
  SharedPreferences? _prefs;
  bool _preferencesReady = false;
  bool _playbackPolicyApplied = false;
  MediaTransport? _mediaTransport;
  String? _resumeCheckedFor;
  DateTime _lastSave = DateTime.fromMillisecondsSinceEpoch(0);
  ({String source, String message})? _lastError;
  bool _engineIdle = false;
  bool _closing = false;

  /// Open, close and add-to-playlist run one at a time; the latest open or
  /// close wins over ones still waiting (see ActionQueue).
  final ActionQueue _actions = ActionQueue();

  /// Goes up on every open and close, so a screenshot started on one video is
  /// never saved under another.
  int _mediaGeneration = 0;

  double _subDelay = 0;
  double _audioDelay = 0;
  bool _hwdec = true;
  bool _deinterlace = false;
  bool _shuffle = false;
  String _aspect = 'Auto';
  int _rotation = 0;

  /// Wraps the player screen so it can be captured when there is no video frame.
  final GlobalKey _screenKey = GlobalKey();
  bool _capturing = false;
  bool _flash = false;

  /// The folder library is the home screen; the player covers it while a
  /// video is open, and Back returns to it.
  final MediaSource _mediaSource = MediaSource.forPlatform();
  final GlobalKey<LibraryViewState> _libraryKey = GlobalKey<LibraryViewState>();
  bool _libraryVisible = true;

  /// Online subtitles (OpenSubtitles.com): settings, searches, downloads.
  final OnlineSubtitles _online = OnlineSubtitles();
  String? _subtitleCheckedFor;

  // Remembered settings and daily-playback tools (1.4).
  PlayerSettings _settings = PlayerSettings(null);

  /// Favorites, playlists, streams and privacy choices (1.5).
  LibraryStore _store = LibraryStore(null);
  BookmarkStore _bookmarkStore = BookmarkStore(null);
  List<Bookmark> _bookmarks = const [];
  List<Chapter> _chapters = const [];
  AbLoop _loop = const AbLoop();
  late final SleepTimer _sleep = SleepTimer(onExpire: _onSleep);
  final SeekPreview _seekPreview = SeekPreview();
  SubtitleStyle _subStyle = const SubtitleStyle();
  String _eqPreset = 'Flat';
  List<double> _eqGains = List.of(kEqPresets['Flat']!);
  bool _locked = false;
  bool _inPip = false;
  bool _keepOnTop = false;

  /// The video the bookmarks and chapters above belong to.
  String? _extrasFor;
  DateTime _lastSessionUpdate = DateTime.fromMillisecondsSinceEpoch(0);

  /// Pinch zoom: mpv's video-zoom is log2 of the magnification (0 = 1×, 2 = 4×).
  double _zoom = 0;
  double? _pinchStartZoom;
  double? _pinchStartDistance;
  bool _pinching = false;
  final Map<int, Offset> _pointers = {};

  Timer? _resizeTimer;
  Timer? _smoothTimer;
  String? _smoothMedia;
  bool _checkingSmoothness = false;
  final SmoothnessMonitor _smoothness = SmoothnessMonitor();
  final Stopwatch _sinceSmoothCheck = Stopwatch();

  /// Chapter and bookmark marks, the A-B range and the sleep indicator, for
  /// the seek bar inside the player controls (see SeekBarData).
  final ValueNotifier<SeekBarData> _bar = ValueNotifier(const SeekBarData());

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _bar.value = SeekBarData(
      markers: [
        for (final c in _chapters)
          if (c.start > Duration.zero) SeekMarker(c.start, Colors.white),
        for (final b in _bookmarks) SeekMarker(b.position, const Color(0xFF4FC3F7), tall: true),
      ],
      loop: _loop,
      chapters: _chapters,
      sleepOn: _sleep.active,
    );
  }

  // ------------------------------------------------------------------ setup
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_desktop) HardwareKeyboard.instance.addHandler(_onKey);
    kNative.setMethodCallHandler(_onNativeCall);
    _subs.add(player.stream.duration.listen(_onDuration));
    _subs.add(player.stream.position.listen(_savePosition));
    _subs.add(player.stream.position.listen(_onPositionExtras));
    _subs.add(player.stream.playing.listen((_) => _updateMediaSession()));
    _subs.add(player.stream.playlist.listen((_) {
      _flushPreviousPosition();
      _updateMediaSession();
    }));
    // Lock screen and Now Playing extrapolate from the rate: keep it current.
    _subs.add(player.stream.rate.listen((_) => _updateMediaSession()));
    _subs.add(player.stream.videoParams.listen((_) => _syncRenderSize()));
    _smoothTimer = Timer.periodic(const Duration(seconds: 2), (_) => _checkSmoothness());
    _subs.add(player.stream.width.listen((_) {
      if (_settings.orientation == 'video') _applyOrientation();
      _updatePip();
    }));
    _subs.add(player.stream.error.listen((e) {
      final error = (source: _captureToken(), message: e);
      if (!mounted || error == _lastError) return;
      setState(() => _lastError = error);
      ErrorLog.instance.record(e, null, context: 'player');
      _toast(e);
    }));
    _init();
  }

  Future<void> _init() async {
    try {
      _prefs = await SharedPreferences.getInstance();
    } catch (e) {
      _toast('Playback history unavailable: $e');
    }
    if (!mounted) return;
    _online.attach(_prefs);
    _preferencesReady = true;
    _settings = PlayerSettings(_prefs);
    _bookmarkStore = BookmarkStore(_prefs);
    _store = LibraryStore(_prefs);
    ErrorLog.instance.enabled = _store.errorLog;
    _dataDir().then((dir) => ErrorLog.instance.directory = dir);
    _applySettings();
    if (!_showingLibrary) _onDuration(player.state.duration);
    try {
      final initial = await kNative.invokeListMethod<dynamic>('getInitialMedia');
      if (initial != null && initial.isNotEmpty) await _openItems(initial);
    } on MissingPluginException {
      // Platform without the native bridge.
    } catch (e) {
      _toast('Could not open initial media: $e');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _resizeTimer?.cancel();
    _smoothTimer?.cancel();
    if (_desktop) HardwareKeyboard.instance.removeHandler(_onKey);
    kNative.setMethodCallHandler(null);
    for (final s in _subs) {
      s.cancel();
    }
    _sleep.cancel();
    _seekPreview.close();
    _bar.dispose();
    _native('mediaSession', {'active': false});
    player.dispose();
    unawaited(_mediaTransport?.close());
    _online.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _savePosition(player.state.position, force: true);
      // Keep going in picture-in-picture, or with "Play in background" on.
      if (Platform.isAndroid && !_inPip && !_settings.backgroundPlay) player.pause();
    } else if (state == AppLifecycleState.resumed) {
      _updateMediaSession();
      if (_showingLibrary) {
        _libraryKey.currentState?.onAppResumed();
      } else {
        _setImmersive(true);
      }
    }
  }

  bool get _showingLibrary => _libraryVisible || player.state.playlist.medias.isEmpty;

  /// Hides the status and navigation bars while a video plays on Android.
  void _setImmersive(bool on) {
    if (!Platform.isAndroid) return;
    SystemChrome.setEnabledSystemUIMode(on ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
  }

  Future<dynamic> _onNativeCall(MethodCall call) async {
    if (call.method == 'mediaCommand' && call.arguments is String) {
      _mediaCommand(call.arguments as String);
      return null;
    }
    if (call.method == 'pipChanged') {
      final on = call.arguments == true;
      if (mounted) setState(() => _inPip = on);
      if (!on) {
        // The PiP window was closed (not expanded): stop like leaving the app.
        Future<void>.delayed(const Duration(milliseconds: 400), () {
          if (mounted &&
              WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed &&
              !_settings.backgroundPlay) {
            player.pause();
          }
        });
      }
      return null;
    }
    if (call.method == 'openMedia' && call.arguments is List) {
      try {
        await _openItems(call.arguments as List<dynamic>);
      } catch (e) {
        _toast('Could not open incoming media: $e');
      }
    }
    return null;
  }

  // ---------------------------------------------------------------- opening
  /// Opens (or, with [append], adds) [items]. While another open or close is
  /// running this waits for it; a newer open or close replaces it if it has
  /// not started yet.
  Future<void> _openItems(List<dynamic> items, {bool append = false, int startIndex = 0, bool fromStart = false}) async {
    await _actions.run(
      () => _openNow(items, append: append, startIndex: startIndex, fromStart: fromStart),
      replaces: !append,
    );
  }

  Future<void> _openNow(List<dynamic> items, {required bool append, required int startIndex, required bool fromStart}) async {
    if (!mounted) return;
    final sources = <({String url, String title, bool audio, Uri? remote})>[];
    var approvedIndex = 0;
    var skipped = 0;
    for (final (index, raw) in items.indexed) {
      if (raw is! Map || raw['url'] == null) continue;
      final original = raw['url'].toString();
      final url = isLocalMedia(original) ? original : original.trim();
      if (url.isEmpty) continue;
      final remote = networkMediaUri(url, allowHttp: _store.allowHttp);
      final externalPlaylist = isExternalPlaylist(url);
      if (externalPlaylist || (remote == null && !isLocalMedia(url))) {
        if (index != startIndex) {
          skipped++;
          continue;
        }
        _toast(externalPlaylist
            ? 'External playlists need a direct media file or stream address.'
            : networkMediaUri(url, allowHttp: true)?.scheme == 'http'
                ? 'Plain HTTP is off. Enable it in Settings → Network and privacy.'
                : 'The media source uses an unsupported address.');
        return;
      }
      if (index == startIndex) approvedIndex = sources.length;
      sources.add((url: url, title: redactUrl((raw['name'] ?? url).toString()), audio: raw['audio'] == true, remote: remote));
    }
    if (sources.isEmpty) return;
    final remoteUrls = sources.map((item) => item.remote).whereType<Uri>().toList();
    if (remoteUrls.isNotEmpty) {
      final consent = await _confirmPlaybackNetwork(remoteUrls);
      if (!mounted || !consent || (!_store.allowHttp && remoteUrls.any((url) => url.scheme == 'http'))) return;
    }
    final native = player.platform;
    if (native is! NativePlayer) throw StateError('Safe playback needs the native media engine.');
    if (!_playbackPolicyApplied) {
      await applyPlaybackSafety(native);
      if (Platform.isMacOS) {
        for (final option in macVideoTuning.entries) {
          await _mpvQuiet(option.key, option.value);
        }
        // A file can fail to open without media_kit clearing its buffering
        // flag. mpv goes idle after that failure, even though the playlist remains.
        await native.observeProperty('idle-active', (value) async {
          final idle = value == 'yes';
          if (mounted && _engineIdle != idle) setState(() => _engineIdle = idle);
        });
      }
      _playbackPolicyApplied = true;
    }
    if (!mounted) return;
    if (fromStart) await _prefs?.remove('resume:${sources[approvedIndex].url}');
    final appending = append && !_showingLibrary && player.state.playlist.medias.isNotEmpty;
    final previous = _mediaTransport;
    final transport = appending ? previous ?? MediaTransport() : MediaTransport();
    final medias = <Media>[];
    final wasLibrary = _libraryVisible;
    try {
      for (final item in sources) {
        final remote = item.remote;
        final uri = remote != null && (remote.scheme == 'http' || remote.scheme == 'https')
            ? await transport.add(remote, allowHttp: _store.allowHttp)
            : item.url;
        medias.add(Media(uri, extras: {
          'title': item.title,
          'resumeId': item.url,
          if (item.audio) 'audio': true,
        }));
      }
      if (!mounted) {
        if (transport != previous) await transport.close();
        return;
      }
      _mediaTransport = transport;
      if (appending) {
        for (final m in medias) {
          await player.add(m);
          if (!mounted) return;
        }
        _toast('Added ${medias.length} to the playlist');
      } else {
        if (!wasLibrary) _savePosition(player.state.position, force: true);
        _mediaGeneration++;
        _resumeCheckedFor = null;
        _subtitleCheckedFor = null;
        _playedMarkedFor = null;
        _lastError = null;
        FocusManager.instance.primaryFocus?.unfocus();
        // A-B repeat, zoom, chapters and bookmarks belong to the previous
        // file. They are also reset when a duration arrives, but a live
        // stream never reports one, so clear them here as well.
        _extrasFor = null;
        setState(() {
          _libraryVisible = false;
          _bookmarks = const [];
          _chapters = const [];
          _loop = const AbLoop();
          _zoom = 0;
        });
        _mpvQuiet('ab-loop-a', 'no');
        _mpvQuiet('ab-loop-b', 'no');
        _mpvQuiet('video-zoom', '0');
        _setImmersive(true);
        try {
          await loadApprovedQueue(native, medias, approvedIndex);
        } finally {
          await previous?.close();
        }
      }
      if (skipped > 0) _toast('Skipped $skipped unavailable media ${skipped == 1 ? 'item' : 'items'}.');
    } catch (_) {
      if (transport != previous) {
        await transport.close();
        if (_mediaTransport == transport) _mediaTransport = null;
      }
      if (mounted) {
        setState(() => _libraryVisible = wasLibrary || player.state.playlist.medias.isEmpty);
        if (_showingLibrary) {
          _setImmersive(false);
          try {
            await player.stop();
          } catch (_) {
            // Preserve the original open error.
          }
        }
      }
      rethrow;
    }
  }

  Future<bool> _confirmPlaybackNetwork(List<Uri> urls) async {
    final hosts = urls.map((url) => url.host).toSet();
    final summary = hosts.take(3).join(', ');
    final more = hosts.length > 3 ? ' and ${hosts.length - 3} more' : '';
    final legacy = urls.any((url) => !const {'https', 'rtmps'}.contains(url.scheme));
    return await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Connect for playback?'),
        content: Text('FlexPlayer will request media from $summary$more. Servers can see the requested address and your IP address.'
            '${legacy ? ' This queue includes an unencrypted connection.' : ''}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Connect and play')),
        ],
      ),
    ) ?? false;
  }

  /// Plays videos picked in the library. Very large folders are trimmed to a
  /// window around the chosen video so opening stays quick.
  Future<void> _playLibrary(List<VideoItem> videos, int index, bool fromStart) async {
    if (videos.isEmpty) return;
    final chosen = index < 0 ? 0 : (index >= videos.length ? videos.length - 1 : index);
    final (start, end, at) = playlistWindow(videos.length, chosen);
    try {
      await _openItems([
        for (final v in videos.sublist(start, end)) {'url': v.uri, 'name': v.name, if (v.isAudio) 'audio': true},
      ], startIndex: at, fromStart: fromStart);
    } catch (e) {
      _toast('Could not open ${videos[chosen].name}: $e');
    }
  }

  /// Stops playback and shows the library again, keeping the saved position.
  Future<void> _closePlayer() async {
    try {
      await _actions.run(_closeNow);
    } catch (_) {
      // _closeNow handles its own errors.
    }
  }

  Future<void> _closeNow() async {
    if (!mounted || _showingLibrary) return;
    _closing = true;
    _mediaGeneration++;
    _sleep.cancel();
    _seekPreview.close();
    setState(() {
      _locked = false;
      _extrasFor = null;
      _bookmarks = const [];
      _chapters = const [];
      _loop = const AbLoop();
      _zoom = 0;
    });
    // mpv keeps these options across files: reset them with the screen state.
    _mpvQuiet('ab-loop-a', 'no');
    _mpvQuiet('ab-loop-b', 'no');
    _mpvQuiet('video-zoom', '0');
    _savePosition(player.state.position, force: true);
    _resumeCheckedFor = null;
    _subtitleCheckedFor = null;
    _playedMarkedFor = null;
    final wasShuffled = _shuffle;
    setState(() {
      _libraryVisible = true;
      _shuffle = false;
    });
    _setImmersive(false);
    if (Platform.isAndroid) SystemChrome.setPreferredOrientations(const []);
    try {
      await player.stop();
      _updateMediaSession();
      if (wasShuffled && mounted) await player.setShuffle(false);
    } catch (_) {
      // The backend may already have cleared the playlist.
    } finally {
      final transport = _mediaTransport;
      _mediaTransport = null;
      await transport?.close();
      _closing = false;
      if (mounted) _libraryKey.currentState?.refreshProgress();
    }
  }

  Future<void> _pickFiles({bool append = false}) async {
    try {
      final items = await kNative.invokeListMethod<dynamic>('pickMedia');
      if (mounted && items != null && items.isNotEmpty) await _openItems(items, append: append);
    } catch (e) {
      _toast('Could not open the selected file: $e');
    }
  }

  Future<void> _openUrl() async {
    var text = '';
    String streamAddress(String input) {
      final value = input.trim();
      return value.isEmpty || value.contains('://') ? value : 'https://$value';
    }

    final formKey = GlobalKey<FormState>();
    final url = await showDialog<String>(
      context: context,
      builder: (ctx) {
        void submit() {
          if (formKey.currentState?.validate() ?? false) Navigator.pop(ctx, streamAddress(text));
        }

        return StatefulBuilder(builder: (ctx, refreshDialog) => AlertDialog(
          icon: const Icon(Icons.link_rounded, color: kAccent),
          title: const Text('Open network stream'),
          scrollable: true,
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Enter a direct media or live-stream URL.'),
                const SizedBox(height: 16),
                TextFormField(
                  autofocus: true,
                  onChanged: (v) => text = v,
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.go,
                  autocorrect: false,
                  decoration: const InputDecoration(labelText: 'Stream URL', hintText: 'https://example.com/video.mp4'),
                  validator: (value) {
                    final address = streamAddress(value ?? '');
                    if (isExternalPlaylist(address)) return 'Enter a direct media URL instead of a playlist.';
                    if (!_store.allowHttp && networkMediaUri(address, allowHttp: true)?.scheme == 'http') {
                      return 'Enable plain HTTP in Settings to use this address.';
                    }
                    return isSupportedNetworkUrl(address, allowHttp: _store.allowHttp)
                        ? null
                        : 'Enter a valid, supported network URL.';
                  },
                  onFieldSubmitted: (_) => submit(),
                ),
                const SizedBox(height: 10),
                const Text('Addresses without a scheme use HTTPS.',
                    style: TextStyle(color: FlexTheme.muted, fontSize: 12)),
                ..._streamList(ctx, refreshDialog),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton.icon(onPressed: submit, icon: const Icon(Icons.play_arrow_rounded), label: const Text('Play')),
          ],
        ));
      },
    );
    if (!mounted || url == null) return;
    try {
      final saved = _store.savedStreams.where((s) => s.url == url).firstOrNull;
      await _openItems([
        {'url': url, 'name': saved != null && saved.name.isNotEmpty ? saved.name : redactUrl(url)}
      ]);
      if (player.state.playlist.medias.any((media) => media.extras?['resumeId'] == url)) await _store.rememberStream(url);
    } catch (e) {
      _toast('Could not open stream: $e');
    }
  }

  /// Saved and recent streams in the Open stream dialog; tapping one plays it.
  List<Widget> _streamList(BuildContext dialog, StateSetter refresh) {
    final saved = _store.savedStreams;
    final recent = [for (final u in _store.recentStreams) if (!saved.any((s) => s.url == u)) u];
    Widget row(String url, String label, Widget trailing) => ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: label == redactUrl(url) ? null : Text(redactUrl(url), maxLines: 1, overflow: TextOverflow.ellipsis),
          onTap: () => Navigator.pop(dialog, url),
          trailing: trailing,
        );
    return [
      if (saved.isNotEmpty) ...[
        const SizedBox(height: 14),
        const Text('Saved', style: TextStyle(fontWeight: FontWeight.w600)),
        for (final s in saved)
          row(
            s.url,
            s.name.isEmpty ? redactUrl(s.url) : s.name,
            IconButton(
              tooltip: 'Remove from saved',
              icon: const Icon(Icons.star_rounded, color: kAccent),
              onPressed: () async {
                await _store.unsaveStream(s.url);
                refresh(() {});
              },
            ),
          ),
      ],
      if (recent.isNotEmpty) ...[
        const SizedBox(height: 14),
        const Text('Recent', style: TextStyle(fontWeight: FontWeight.w600)),
        for (final url in recent.take(8))
          row(
            url,
            redactUrl(url),
            Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(
                tooltip: 'Save',
                icon: const Icon(Icons.star_outline_rounded),
                onPressed: () async {
                  final name = await askText(dialog, title: 'Save stream', label: 'Name', initial: Uri.tryParse(url)?.host ?? '');
                  if (name == null) return;
                  await _store.saveStream(url, name);
                  refresh(() {});
                },
              ),
              IconButton(
                tooltip: 'Forget',
                icon: const Icon(Icons.close_rounded),
                onPressed: () async {
                  await _store.forgetStream(url);
                  refresh(() {});
                },
              ),
            ]),
          ),
      ],
    ];
  }

  Future<void> _loadSubtitle() async {
    try {
      final item = await kNative.invokeMapMethod<String, dynamic>('pickSubtitle');
      final url = item?['url']?.toString();
      if (!mounted || url == null || !isLocalMedia(url)) return;
      await player.setSubtitleTrack(SubtitleTrack.uri(url, title: item?['name']?.toString()));
      _toast('Subtitles loaded');
    } catch (e) {
      _toast('Could not load subtitles: $e');
    }
  }

  // ----------------------------------------------------------------- resume
  String? _currentKey() {
    final pl = player.state.playlist;
    if (pl.index < 0 || pl.index >= pl.medias.length) return null;
    final media = pl.medias[pl.index];
    return 'resume:${media.extras?['resumeId'] ?? media.uri}';
  }

  Media? _currentMedia() {
    final pl = player.state.playlist;
    if (pl.index < 0 || pl.index >= pl.medias.length) return null;
    return pl.medias[pl.index];
  }

  /// The video online subtitles are for: the one playing now.
  SubtitleTarget? _currentTarget() {
    final media = _currentMedia();
    if (media == null) return null;
    final id = (media.extras?['resumeId'] ?? media.uri).toString();
    final title = media.extras?['title']?.toString();
    return SubtitleTarget(key: id, source: id, name: title != null && title.isNotEmpty ? title : lastSegment(id));
  }

  String? _playedMarkedFor;

  void _onDuration(Duration duration) {
    if (!mounted || !_preferencesReady || _libraryVisible || _closing || duration <= Duration.zero) return;
    _maybeResume(duration);
    final target = _currentTarget();
    if (target == null) return;
    if (target.key != _extrasFor) {
      _extrasFor = target.key;
      _onFileStarted(target.key);
    }
    if (target.key != _playedMarkedFor) {
      _playedMarkedFor = target.key;
      // "Continue watching" and the "new" dots in the library use this.
      if (_store.rememberHistory) _prefs?.setInt('played:${target.key}', DateTime.now().millisecondsSinceEpoch ~/ 1000);
    }
    if (target.key != _subtitleCheckedFor) {
      _subtitleCheckedFor = target.key;
      // Give mpv a moment to list the file's own subtitle tracks first.
      Future<void>.delayed(const Duration(milliseconds: 1500), () => _autoSubtitles(target, duration));
    }
  }

  /// Loads subtitles downloaded earlier for this video. Otherwise, with
  /// automatic downloads on, fetches the OpenSubtitles file made for this
  /// exact video when it has no subtitles in a preferred language.
  Future<void> _autoSubtitles(SubtitleTarget target, Duration duration) async {
    if (!mounted || _libraryVisible || _closing || _currentTarget()?.key != target.key) return;
    final saved = _online.savedFor(target.key);
    if (saved.isNotEmpty) {
      await _applySubtitle(saved.first, announce: false);
      return;
    }
    if (!_online.networkEnabled || !_online.configured || !_online.autoDownload || target.isNetwork) return;
    if (duration < const Duration(minutes: 15) || looksLikePersonalVideo(target.name)) return;
    final own = player.state.tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no');
    if (own.any((t) => _online.languages.any((code) => languageMatches(t.language, code)))) return;

    final search = await _online.search(target);
    if (!mounted || _libraryVisible || _closing || _currentTarget()?.key != target.key) return;
    final pick = automaticPick(search.results, _online.languages);
    if (pick == null) {
      if (search.results.isNotEmpty) {
        _toast(
          'Subtitles for this video are available online',
          action: SnackBarAction(label: 'Choose', onPressed: _showSubtitles),
        );
      }
      return;
    }
    try {
      final file = await _online.download(target, pick);
      if (!mounted || _libraryVisible || _closing || _currentTarget()?.key != target.key) return;
      await _applySubtitle(file);
    } catch (e) {
      _toast('Could not download subtitles: $e');
    }
  }

  Future<void> _applySubtitle(SavedSubtitle subtitle, {bool announce = true}) async {
    try {
      SubtitleTrack? loaded;
      for (final t in player.state.tracks.subtitle) {
        if (t.title == subtitle.trackTitle && t.id != 'auto' && t.id != 'no') loaded = t;
      }
      await player.setSubtitleTrack(
        loaded ?? SubtitleTrack.uri(subtitle.path, title: subtitle.trackTitle, language: subtitle.language),
      );
      if (announce) _toast('${languageName(subtitle.language)} subtitles added');
    } catch (e) {
      _toast('Could not load the subtitles: $e');
    }
  }

  void _maybeResume(Duration duration) {
    final key = _currentKey();
    if (key == null || _prefs == null || duration.inSeconds < 60 || key == _resumeCheckedFor) return;
    _resumeCheckedFor = key;
    final saved = _prefs?.getInt(key) ?? 0;
    if (shouldResume(saved, duration.inSeconds)) {
      player.seek(Duration(seconds: saved));
      _toast('Resumed at ${_fmt(Duration(seconds: saved))}');
    }
  }

  // The last position seen for the file whose resume check ran, unthrottled,
  // so it can be saved when the queue moves on to the next file.
  String? _trackedKey;
  Duration _trackedPos = Duration.zero;
  int _trackedDuration = 0;

  void _savePosition(Duration pos, {bool force = false}) {
    if (_libraryVisible || (_closing && !force) || !_store.rememberHistory) return;
    final current = _currentKey();
    if (current != null && current == _resumeCheckedFor) {
      _trackedKey = current;
      _trackedPos = pos;
      _trackedDuration = player.state.duration.inSeconds;
    }
    final now = DateTime.now();
    if (!force && now.difference(_lastSave).inSeconds < 5) return;
    _lastSave = now;
    final key = _currentKey();
    // Only save after the resume check ran for this file, so a stale position
    // from the previous file never lands under the new one.
    if (key == null || key != _resumeCheckedFor || player.state.duration.inSeconds < 60) return;
    if (shouldClearResume(pos.inSeconds, player.state.duration.inSeconds)) {
      _prefs?.remove(key);
    } else if (pos.inSeconds >= 10) {
      _prefs?.setInt(key, pos.inSeconds);
    }
  }

  /// The queue moved to another file (auto-advance, Next, a seek past the
  /// end): saves the previous file's last position, which the 5-second
  /// throttle may have skipped, so a finished file does not resume near its end.
  void _flushPreviousPosition() {
    final previous = _trackedKey;
    if (previous == null || previous == _currentKey()) return;
    _trackedKey = null;
    if (!_store.rememberHistory || _trackedDuration < 60) return;
    if (shouldClearResume(_trackedPos.inSeconds, _trackedDuration)) {
      _prefs?.remove(previous);
    } else if (_trackedPos.inSeconds >= 10) {
      _prefs?.setInt(previous, _trackedPos.inSeconds);
    }
  }

  // ---------------------------------------------------------------- helpers
  /// Sets a raw mpv property for options media_kit doesn't wrap.
  Future<void> _setMpv(String property, String value) async {
    try {
      await (player.platform as dynamic).setProperty(property, value);
    } catch (e) {
      _toast('Could not apply $property: $e');
    }
  }

  /// Like [_setMpv], without a message on failure.
  Future<void> _mpvQuiet(String property, String value) async {
    try {
      await (player.platform as dynamic).setProperty(property, value);
    } catch (_) {}
  }

  /// Calls the platform side; null when it fails or is not there.
  Future<T?> _native<T>(String method, [Object? arguments]) async {
    try {
      return await kNative.invokeMethod<T>(method, arguments);
    } catch (_) {
      return null;
    }
  }

  // ------------------------------------------------- 1.4 playback extras
  void _applySettings() {
    setState(() {
      _hwdec = _settings.hardwareDecoding;
      _deinterlace = _settings.deinterlace;
      _subStyle = _settings.subtitleStyle;
      _eqPreset = _settings.eqPreset;
      _eqGains = _settings.eqGains;
      _keepOnTop = _settings.keepOnTop;
    });
    if (!_hwdec) _mpvQuiet('hwdec', 'no');
    // Network streams: reconnect after drops instead of stopping.
    _mpvQuiet('stream-lavf-o', 'reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_delay_max=10');
    _mpvQuiet('network-timeout', '20');
    if (_deinterlace) _mpvQuiet('deinterlace', 'yes');
    _applySubtitleStyle();
    _applyEqualizer();
    if ((Platform.isMacOS || Platform.isWindows) && _keepOnTop) _native('setKeepOnTop', {'on': true});
  }

  // --------------------------------------------- 2K, 4K and 8K playback
  @override
  void didChangeMetrics() {
    _resizeTimer?.cancel();
    _resizeTimer = Timer(const Duration(milliseconds: 150), _syncRenderSize);
  }

  /// On the Mac, draws the video at the size of the window (which fills the
  /// screen in fullscreen) when that is smaller than the video. Screenshots
  /// still use the video's own size. Android does the same inside the plugin.
  Future<void> _syncRenderSize() async {
    if (!Platform.isMacOS || !mounted) return;
    final p = player.state.videoParams;
    final turned = p.rotate == 90 || p.rotate == 270;
    final width = (turned ? p.dh : p.dw) ?? 0, height = (turned ? p.dw : p.dh) ?? 0;
    if (width <= 0 || height <= 0) return;
    final window = View.of(context).physicalSize;
    final size = fitVideoSize(width, height, window.width, window.height);
    try {
      await controller.setSize(width: size?.width, height: size?.height);
    } catch (e) {
      ErrorLog.instance.record(e, null, context: 'video size');
    }
  }

  bool _dolbyVision = false;

  /// Corrects the colours of Dolby Vision profile 5 files on the Mac.
  Future<void> _applyDolbyVision() async {
    if (!Platform.isMacOS) return;
    final media = _currentMedia();
    if (media == null) return;
    final uri = media.uri;
    final path = uri.startsWith('file:') ? Uri.parse(uri).toFilePath() : uri;
    final wanted = path.startsWith('/') && await readDolbyVisionProfile(path) == 5;
    if (!mounted || _currentMedia()?.uri != uri || wanted == _dolbyVision) return;
    try {
      var shader = '';
      if (wanted) {
        final dir = await _dataDir();
        if (dir == null) return;
        final file = File('$dir/dolby_vision_p5.glsl');
        await file.parent.create(recursive: true);
        await file.writeAsString(await rootBundle.loadString(dolbyVisionShaderAsset), flush: true);
        shader = file.path;
        if (!mounted || _currentMedia()?.uri != uri) return;
      }
      _dolbyVision = wanted;
      await _mpvQuiet('glsl-shaders', shader);
      await _mpvQuiet('vf', wanted ? dolbyVisionFormat : '');
    } catch (e) {
      ErrorLog.instance.record(e, null, context: 'Dolby Vision');
    }
  }

  /// Tells the viewer once when the device cannot keep up with a video.
  Future<void> _checkSmoothness() async {
    if (_checkingSmoothness) return;
    final media = _captureToken();
    if (media != _smoothMedia) {
      _smoothMedia = media;
      _smoothness.reset();
    }
    final native = player.platform;
    final state = player.state;
    // A covered or minimized window drops frames on purpose.
    final away = const {AppLifecycleState.hidden, AppLifecycleState.paused, AppLifecycleState.detached}
        .contains(WidgetsBinding.instance.lifecycleState);
    if (native is! NativePlayer || away || _showingLibrary || !state.playing || state.buffering || state.rate != 1 || (state.height ?? 0) == 0) {
      _smoothness.skip();
      return;
    }
    Future<double> number(String name) async => double.tryParse(await native.getProperty(name)) ?? 0;
    _checkingSmoothness = true;
    try {
      final drops = await number('frame-drop-count') + await number('decoder-frame-drop-count');
      final fps = await number('container-fps');
      if (!mounted || media != _captureToken()) return;
      final seconds = _sinceSmoothCheck.elapsedMilliseconds / 1000;
      _sinceSmoothCheck
        ..reset()
        ..start();
      if (!_smoothness.check(drops: drops, seconds: seconds, fps: fps)) return;
      final decoder = await native.getProperty('hwdec-current');
      final codec = await native.getProperty('video-codec-name');
      if (!mounted || media != _captureToken() || _showingLibrary) return;
      final software = decoder.isEmpty || decoder == 'no';
      _toast(
        stutterMessage(software: software, hardwareAllowed: _hwdec, codec: codec, height: state.height ?? 0),
        action: software && !_hwdec ? SnackBarAction(label: 'Turn on', onPressed: () => _setHardwareDecoding(true)) : null,
      );
    } catch (_) {
      _smoothness.skip();
    } finally {
      _checkingSmoothness = false;
    }
  }

  void _setHardwareDecoding(bool on) {
    setState(() => _hwdec = on);
    _settings.hardwareDecoding = on;
    _setMpv('hwdec', on ? 'auto-safe' : 'no');
    _smoothness.reset();
  }

  /// Bookmarks, chapters, A-B repeat and zoom for the video that just started.
  Future<void> _onFileStarted(String key) async {
    unawaited(_applyDolbyVision());
    setState(() {
      _bookmarks = _bookmarkStore.load(key);
      _chapters = const [];
      _loop = const AbLoop();
      _zoom = 0;
    });
    _mpvQuiet('ab-loop-a', 'no');
    _mpvQuiet('ab-loop-b', 'no');
    _mpvQuiet('video-zoom', '0');
    _seekPreview.close();
    _applyOrientation();
    final chapters = await _readChapters();
    if (mounted && _extrasFor == key) setState(() => _chapters = chapters);
    _updateMediaSession();
  }

  Future<List<Chapter>> _readChapters() async {
    final native = player.platform;
    if (native is! NativePlayer) return const [];
    try {
      final count = int.tryParse(await native.getProperty('chapter-list/count')) ?? 0;
      return [
        for (var i = 0; i < count && i < 500; i++)
          Chapter(
            Duration(
                milliseconds:
                    ((double.tryParse(await native.getProperty('chapter-list/$i/time')) ?? 0) * 1000).round()),
            await native.getProperty('chapter-list/$i/title'),
          ),
      ];
    } catch (_) {
      return const [];
    }
  }

  Duration _lastPublishedPosition = Duration.zero;

  void _onPositionExtras(Duration position) {
    _sleep.checkEnd(position, player.state.duration);
    // While paused, the only position events are seeks: publish them at once
    // so the lock screen does not keep showing the old position.
    final seekedWhilePaused =
        !player.state.playing && (position - _lastPublishedPosition).abs() > const Duration(seconds: 1);
    if (seekedWhilePaused || DateTime.now().difference(_lastSessionUpdate) > const Duration(seconds: 10)) {
      _updateMediaSession();
    }
  }

  /// Media notification, lock screen and headset (Android); Now Playing and
  /// media keys (Mac).
  void _updateMediaSession() {
    if (!mounted || !(Platform.isAndroid || Platform.isMacOS)) return;
    _lastSessionUpdate = DateTime.now();
    _lastPublishedPosition = player.state.position;
    final pl = player.state.playlist;
    final active = !_showingLibrary && pl.medias.isNotEmpty;
    _native('mediaSession', {
      'active': active,
      if (active) ...{
        'title': _titleOf(pl),
        'playing': player.state.playing,
        'position': player.state.position.inMilliseconds,
        'duration': player.state.duration.inMilliseconds,
        'rate': player.state.rate,
        'hasNext': pl.index < pl.medias.length - 1,
        'hasPrevious': pl.index > 0,
      },
    });
    _updatePip();
  }

  void _mediaCommand(String command) {
    if (!mounted || _showingLibrary) return;
    final position = player.state.position, duration = player.state.duration;
    switch (command) {
      case 'play':
        player.play();
      case 'pause':
        player.pause();
      case 'toggle':
        player.playOrPause();
      case 'next':
        player.next();
      case 'previous':
        player.previous();
      case 'back10':
        player.seek(position > const Duration(seconds: 10) ? position - const Duration(seconds: 10) : Duration.zero);
      case 'forward10':
        final to = position + const Duration(seconds: 10);
        player.seek(duration > Duration.zero && to > duration ? duration : to);
      default:
        if (command.startsWith('seek:')) {
          final ms = int.tryParse(command.substring(5));
          if (ms != null) {
            // A lock-screen or watch scrubber can report past either end.
            var to = Duration(milliseconds: ms < 0 ? 0 : ms);
            if (duration > Duration.zero && to > duration) to = duration;
            player.seek(to);
          }
        }
    }
  }

  /// Tells Android the video's shape and whether Home should shrink it into PiP.
  Future<void> _updatePip() async {
    if (!Platform.isAndroid || !mounted) return;
    var w = player.state.width ?? 16, h = player.state.height ?? 9;
    if ((await displayRotation(player)) % 180 == 90) (w, h) = (h, w);
    final playing = player.state.playing && !_showingLibrary;
    _native('setPip', {'auto': _settings.autoPip && playing, 'playing': playing, 'width': w, 'height': h});
  }

  Future<void> _enterPip() async {
    await _updatePip();
    final ok = await _native<bool>('enterPip');
    if (ok != true) _toast('Picture-in-picture is not available on this device');
  }

  /// Android screen orientation while a video plays.
  Future<void> _applyOrientation() async {
    if (!Platform.isAndroid) return;
    const landscape = [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight];
    const portrait = [DeviceOrientation.portraitUp];
    if (_showingLibrary) return SystemChrome.setPreferredOrientations(const []);
    switch (_settings.orientation) {
      case 'landscape':
        return SystemChrome.setPreferredOrientations(landscape);
      case 'portrait':
        return SystemChrome.setPreferredOrientations(portrait);
      case 'video':
        var w = player.state.width ?? 0, h = player.state.height ?? 0;
        if (w == 0 || h == 0) return;
        if ((await displayRotation(player)) % 180 == 90) (w, h) = (h, w);
        return SystemChrome.setPreferredOrientations(w >= h ? landscape : portrait);
      default:
        return SystemChrome.setPreferredOrientations(const []);
    }
  }

  /// App-private folder for the library cache and the error log.
  Future<String?> _dataDir() async {
    if (Platform.isAndroid) {
      final dirs = await _native<Map<dynamic, dynamic>>('appDirs');
      return dirs?['files']?.toString();
    }
    return desktopDataDir();
  }

  void _openNetwork() {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => NetworkPage(
        prefs: _prefs,
        store: _store,
        onPlay: (items, index) {
          Navigator.of(context).popUntil((route) => route.isFirst);
          _playLibrary(items, index, false);
        },
      ),
    ));
  }

  void _openSettings() {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => SettingsPage(
        store: _store,
        version: kVersion,
        onHttpDisabled: () async {
          if (player.state.playlist.medias.any((media) => networkMediaUri(_mediaSourceOf(media), allowHttp: true)?.scheme == 'http')) {
            await _closePlayer();
          }
        },
        onLibraryChanged: () => _libraryKey.currentState?.reloadPreferences(),
        onPlaybackSettings: _showPlayerSettings,
        onOnlineSubtitles: _showOnlineSettings,
        onClearCache: () async {
          final dir = await _dataDir();
          if (dir != null) await LibraryCache(dir).clear();
          final source = _mediaSource;
          if (source is DesktopMediaSource) source.resetIndex();
        },
      ),
    ));
  }

  /// The playing file as a library item, for favorites and playlists.
  VideoItem? _currentItem() {
    final media = _currentMedia();
    if (media == null) return null;
    return _itemOf(media, withPlayerState: true);
  }

  String _mediaSourceOf(Media media) => (media.extras?['resumeId'] ?? media.uri).toString();

  VideoItem _itemOf(Media media, {bool withPlayerState = false}) {
    final uri = _mediaSourceOf(media);
    final title = media.extras?['title']?.toString() ?? lastSegment(uri);
    final windowsPath = Platform.isWindows && RegExp(r'^[A-Za-z]:[\\/]').hasMatch(uri);
    final slash = windowsPath ? uri.lastIndexOf(RegExp(r'[\\/]')) : uri.lastIndexOf('/');
    final folder = (uri.startsWith('/') || windowsPath) && slash > 0 ? uri.substring(0, slash) : '';
    return VideoItem(
      uri: uri,
      name: title.contains('.') ? title : '$title.media',
      folderKey: folder,
      folderName: folder.isEmpty ? '' : lastSegment(folder),
      folderPath: folder,
      durationMs: withPlayerState ? player.state.duration.inMilliseconds : 0,
      width: withPlayerState ? player.state.width ?? 0 : 0,
      height: withPlayerState ? player.state.height ?? 0 : 0,
      isAudio: media.extras?['audio'] == true,
    );
  }

  Future<void> _favoriteCurrent() async {
    final item = _currentItem();
    if (item == null) return;
    final on = await _store.toggleFavorite(item);
    _libraryKey.currentState?.refreshProgress();
    _toast(on ? 'Added to favorites' : 'Removed from favorites');
  }

  Future<void> _addCurrentToPlaylist({bool wholeQueue = false}) async {
    final item = _currentItem();
    if (item == null) return;
    final items = wholeQueue ? [for (final m in player.state.playlist.medias) _itemOf(m)] : [item];
    final message = await addToPlaylistDialog(context, _store, items);
    if (message != null) {
      _libraryKey.currentState?.refreshProgress();
      _toast(message);
    }
  }

  void _onSleep() {
    if (!mounted) return;
    player.pause();
    setState(() {});
    _toast('Sleep timer: playback paused');
  }

  Future<void> _addBookmark() async {
    final key = _currentTarget()?.key;
    if (key == null || _showingLibrary) return;
    final position = player.state.position;
    final chapter = chapterAt(_chapters, position);
    final list = await _bookmarkStore.add(key, Bookmark(position, chapter >= 0 ? _chapters[chapter].title : ''));
    if (!mounted) return;
    setState(() => _bookmarks = list);
    _toast('Bookmarked ${_fmt(position)}');
  }

  void _toggleAbLoop() {
    if (_showingLibrary) return;
    final next = _loop.next(player.state.position);
    setState(() => _loop = next);
    // mpv loops from A to the end when only A is set, so it gets both or neither.
    String seconds(Duration? d) => d == null || !next.active ? 'no' : (d.inMilliseconds / 1000).toStringAsFixed(3);
    _mpvQuiet('ab-loop-a', seconds(next.a));
    _mpvQuiet('ab-loop-b', seconds(next.b));
    _toast(next.a == null
        ? 'A-B repeat off'
        : next.b == null
            ? 'A set at ${_fmt(next.a!)}. Again at the end point to start repeating'
            : 'Repeating ${_fmt(next.a!)} to ${_fmt(next.b!)}');
  }

  void _jumpChapter(int by) {
    if (_chapters.isEmpty || _showingLibrary) return;
    final position = player.state.position;
    var i = chapterAt(_chapters, position);
    // "Previous" restarts the current chapter unless it only just began.
    if (by < 0 && i >= 0 && position - _chapters[i].start > const Duration(seconds: 3)) {
      by = 0;
    }
    i = (i + by).clamp(0, _chapters.length - 1);
    player.seek(_chapters[i].start);
    final title = _chapters[i].title;
    _toast(title.isEmpty ? 'Chapter ${i + 1}' : title);
  }

  void _applySubtitleStyle() {
    if (_libass) {
      for (final e in _subStyle.mpvProperties().entries) {
        _mpvQuiet(e.key, e.value);
      }
    } else if (mounted) {
      setState(() {});
    }
  }

  /// Applies the equalizer; [report] shows a message if mpv rejects it.
  void _applyEqualizer({bool report = false}) =>
      (report ? _setMpv : _mpvQuiet)('af', equalizerFilter(_eqGains));

  void _setEqualizer(String preset, List<double> gains, {bool apply = true}) {
    setState(() {
      _eqPreset = preset;
      _eqGains = gains;
    });
    _settings.setEqualizer(preset, gains);
    if (apply) _applyEqualizer(report: true);
  }

  void _setKeepOnTop(bool on) {
    setState(() => _keepOnTop = on);
    _settings.keepOnTop = on;
    _native('setKeepOnTop', {'on': on});
    _toast(on ? 'The window stays on top of other windows' : 'Keep on top is off');
  }

  void _lockScreen() {
    if (_showingLibrary) return;
    setState(() => _locked = true);
    _toast('Screen locked. Tap the screen, then the lock, to unlock');
  }

  void _setZoom(double zoom) {
    final z = zoom.clamp(0.0, 2.0).toDouble();
    if ((z - _zoom).abs() < 0.005) return;
    setState(() => _zoom = z);
    _mpvQuiet('video-zoom', z.toStringAsFixed(3));
  }

  String get _zoomLabel => '${(math.pow(2, _zoom) as double).toStringAsFixed(1)}×';

  void _shiftDelay({required bool subtitle, required double by}) {
    setState(() {
      if (subtitle) {
        _subDelay = double.parse((_subDelay + by).toStringAsFixed(1));
      } else {
        _audioDelay = double.parse((_audioDelay + by).toStringAsFixed(1));
      }
    });
    _setMpv(subtitle ? 'sub-delay' : 'audio-delay', (subtitle ? _subDelay : _audioDelay).toString());
  }

  void _nudgeSpeed(double by) {
    final r = (player.state.rate + by).clamp(0.25, 4.0).toDouble();
    player.setRate(r);
    _toast('Speed ${_trim(r)}×');
  }

  /// The route this screen is on, so Space does nothing while a dialog or
  /// sheet is in front of the player.
  ModalRoute<Object?>? _route;

  /// Desktop keys that work wherever focus is, unless a text field has it:
  /// S takes a screenshot (in the window and in fullscreen) and Space plays
  /// or pauses.
  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent || !mounted) return false;
    final key = event.logicalKey;
    final focused = FocusManager.instance.primaryFocus?.context;
    final typing = focused != null &&
        (focused.widget is EditableText || focused.findAncestorWidgetOfExactType<EditableText>() != null);
    if (!Platform.isMacOS && !typing && _ctrlShortcut(key)) return true;
    if (key != LogicalKeyboardKey.keyS && key != LogicalKeyboardKey.space) return false;
    if (_showingLibrary) return false;
    final keys = HardwareKeyboard.instance;
    if (keys.isMetaPressed || keys.isControlPressed || keys.isAltPressed) return false;
    if (typing) return false;
    if (key == LogicalKeyboardKey.keyS) {
      _screenshot();
      return true;
    }
    // Inside the video (its controls, or fullscreen) the player's own
    // shortcut handles Space; anywhere else (after picking from the library,
    // or after clicking a button outside the video) it is handled here.
    if (focused != null && (focused.widget is Video || focused.findAncestorWidgetOfExactType<Video>() != null)) {
      return false;
    }
    if (keys.isShiftPressed || _route?.isCurrent == false) return false;
    player.playOrPause();
    return true;
  }

  /// Windows and Linux have no menu bar, so the Mac menu shortcuts work
  /// there with Ctrl in place of Command. Returns true when [key] was used.
  bool _ctrlShortcut(LogicalKeyboardKey key) {
    final keys = HardwareKeyboard.instance;
    if (!keys.isControlPressed || keys.isMetaPressed || keys.isAltPressed) return false;
    if (_route?.isCurrent == false) return false;
    final shift = keys.isShiftPressed;
    final inPlayer = !_showingLibrary;
    final VoidCallback? action = switch ((key, shift)) {
      (LogicalKeyboardKey.comma, false) => _openSettings,
      (LogicalKeyboardKey.keyL, true) => inPlayer ? () => _closePlayer() : null,
      (LogicalKeyboardKey.keyO, false) => () => _pickFiles(),
      (LogicalKeyboardKey.keyO, true) => () => _pickFiles(append: true),
      (LogicalKeyboardKey.keyN, false) => _openUrl,
      (LogicalKeyboardKey.keyN, true) => _openNetwork,
      (LogicalKeyboardKey.keyP, false) => inPlayer ? () => player.playOrPause() : null,
      (LogicalKeyboardKey.arrowRight, false) => inPlayer ? () => player.next() : null,
      (LogicalKeyboardKey.arrowLeft, false) => inPlayer ? () => player.previous() : null,
      (LogicalKeyboardKey.arrowRight, true) => inPlayer ? () => _jumpChapter(1) : null,
      (LogicalKeyboardKey.arrowLeft, true) => inPlayer ? () => _jumpChapter(-1) : null,
      (LogicalKeyboardKey.bracketRight, false) => inPlayer ? () => _nudgeSpeed(0.25) : null,
      (LogicalKeyboardKey.bracketLeft, false) => inPlayer ? () => _nudgeSpeed(-0.25) : null,
      (LogicalKeyboardKey.digit0, false) => inPlayer ? () => player.setRate(1.0) : null,
      (LogicalKeyboardKey.keyL, false) => inPlayer ? _showPlaylist : null,
      (LogicalKeyboardKey.keyD, false) => inPlayer ? _addBookmark : null,
      (LogicalKeyboardKey.keyD, true) => inPlayer ? _showBookmarks : null,
      (LogicalKeyboardKey.keyR, false) => inPlayer ? _toggleAbLoop : null,
      (LogicalKeyboardKey.keyE, true) => inPlayer ? _screenshot : null,
      (LogicalKeyboardKey.keyT, false) => Platform.isWindows ? () => _setKeepOnTop(!_keepOnTop) : null,
      _ => null,
    };
    if (action == null) return false;
    action();
    return true;
  }

  /// Jumps [seconds] forward (or back, when negative), staying inside the video.
  void _skip(int seconds) {
    final state = player.state;
    var to = state.position + Duration(seconds: seconds);
    if (to < Duration.zero) to = Duration.zero;
    if (state.duration > Duration.zero && to > state.duration) to = state.duration;
    player.seek(to);
  }

  /// Saves a lossless PNG of what is on screen right now.
  ///
  /// While a video is loaded (playing or paused) this is the current frame at
  /// the video's own resolution, with subtitles on the Mac. Otherwise (nothing
  /// loaded, audio only, or no decoded frame) it captures the player screen
  /// at twice the display density.
  Future<void> _screenshot() async {
    if (_capturing) return;
    if (_actions.busy) {
      _toast('The video is still opening. Try again in a moment.');
      return;
    }
    _capturing = true;
    final token = _captureToken();
    final hasMedia = player.state.playlist.medias.isNotEmpty;
    String? tempPath;
    try {
      final title = _titleOf(player.state.playlist);
      final name = screenshotFileName(title == kAppName ? '' : title, player.state.position, DateTime.now());
      // On the Mac the screenshot folder is known up front, so mpv can write
      // straight into it and the file only needs renaming.
      final home = userHome();
      Directory? folder;
      if (!Platform.isAndroid) {
        final pictures = Directory('$home/Pictures');
        folder = home != null && pictures.existsSync() ? Directory('${pictures.path}/$kAppName') : Directory.systemTemp;
        await folder.create(recursive: true);
      }

      String? nativeFile; // PNG written by mpv itself (8 or 16 bit)
      Uint8List? bytes; // PNG encoded here (8 bit)
      var width = 0, height = 0, depth = 8;
      var screenFallback = false;
      var subtitlesLeftOut = false;
      if (hasMedia) {
        final temp =
            '${(folder ?? Directory.systemTemp).path}/.flexplayer-capture-${DateTime.now().microsecondsSinceEpoch}.png';
        tempPath = temp;
        PngInfo? info;
        // mpv's own PNG writer cannot turn the frame, so rotated videos use
        // the 8-bit grab below, which does.
        final rotation = await displayRotation(player);
        final nativeTried = rotation == 0;
        // mpv draws subtitles onto the frame before it is turned, so on a
        // rotated video they would come out sideways: leave them out there.
        final withSubtitles = _libass && rotation == 0;
        if (_libass && rotation != 0) subtitlesLeftOut = await _subtitleShowing();
        if (nativeTried) {
          try {
            info = await captureFrameToFile(player, temp, subtitles: _libass);
          } catch (_) {
            info = null;
          }
        }
        if (info != null) {
          nativeFile = temp;
          (width, height, depth) = (info.width, info.height, info.bitDepth);
        } else {
          FrameShot? shot;
          try {
            shot = await grabFrame(player, subtitles: withSubtitles);
          } catch (_) {
            shot = null;
          }
          if (shot == null) {
            try {
              final png = await player.screenshot(format: 'image/png', includeLibassSubtitles: withSubtitles);
              final size = png == null ? null : pngSize(png);
              if (png != null && size != null) shot = FrameShot(png, size.$1, size.$2);
            } catch (_) {
              shot = null;
            }
          }
          if (shot != null) {
            // A frame exists, so the native writer itself is unavailable.
            if (nativeTried) markNativeCaptureUnsupported(player);
            (bytes, width, height) = (shot.png, shot.width, shot.height);
          }
        }
      }
      if (nativeFile == null && bytes == null) {
        // Nothing loaded, audio only, or no decoded frame: capture the screen,
        // and say so when a video was loaded.
        screenFallback = hasMedia;
        final shot = await _captureScreen();
        if (shot == null) {
          _toast('Nothing to capture yet');
          return;
        }
        (bytes, width, height) = (shot.png, shot.width, shot.height);
      }
      if (!mounted || token != _captureToken()) {
        if (mounted) _toast('The video changed during the capture, so the screenshot was not saved');
        return;
      }
      _flashScreen();

      String where;
      String? localPath;
      if (Platform.isAndroid) {
        final data = bytes ?? await File(nativeFile!).readAsBytes();
        where = await kNative.invokeMethod<String>('saveImage', {'bytes': data, 'name': name}) ?? name;
      } else {
        final dir = folder!;
        final unique = uniqueScreenshotName(name, (n) => File('${dir.path}/$n').existsSync());
        final file = File('${dir.path}/$unique');
        if (nativeFile != null) {
          await File(nativeFile).rename(file.path);
          tempPath = null;
        } else {
          // Write to a temporary name, then rename, so a half-written file
          // never appears under the final name.
          final partial = File('${dir.path}/.$unique.part');
          await partial.writeAsBytes(bytes!, flush: true);
          await partial.rename(file.path);
        }
        where = file.path.replaceFirst(home ?? '\u0000', '~');
        localPath = file.path;
      }
      final bits = depth > 8 ? ' $depth-bit' : '';
      _toast(
        screenFallback
            ? 'Video frame unavailable, saved a $width×$height screen capture to $where'
            : 'Saved $width×$height$bits screenshot${subtitlesLeftOut ? ' (subtitles left out on rotated video)' : ''} to $where',
        action: localPath == null
            ? null
            : Platform.isMacOS
                ? SnackBarAction(label: 'Show in Finder', onPressed: () => Process.run('open', ['-R', localPath!]))
                : Platform.isWindows
                    ? SnackBarAction(
                        label: 'Show in Explorer',
                        onPressed: () => Process.run('explorer', ['/select,', localPath!.replaceAll('/', '\\')]))
                    : null,
      );
    } catch (e) {
      if (mounted) _toast('Could not save the screenshot: $e');
    } finally {
      _capturing = false;
      if (tempPath != null) {
        try {
          File(tempPath).deleteSync();
        } catch (_) {
          // Already moved or never written.
        }
      }
    }
  }

  /// Whether mpv is showing a subtitle track right now.
  Future<bool> _subtitleShowing() async {
    final native = player.platform;
    if (native is! NativePlayer) return false;
    try {
      final sid = await native.getProperty('sid');
      return sid.isNotEmpty && sid != 'no' && sid != 'auto';
    } catch (_) {
      return false;
    }
  }

  /// Which video (and which playlist entry) is showing now.
  String _captureToken() {
    final playlist = player.state.playlist;
    final i = playlist.index;
    final uri = i >= 0 && i < playlist.medias.length ? playlist.medias[i].uri : '';
    return '$_mediaGeneration|$i|$uri';
  }

  /// Renders the player screen (controls included) at 2× the display density,
  /// with the longest side capped at 3840 px.
  Future<FrameShot?> _captureScreen() async {
    final boundary = _screenKey.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary || !boundary.hasSize || boundary.size.isEmpty) return null;
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    final longest = math.max(boundary.size.width, boundary.size.height);
    // Slightly under 3840 so rounding up to whole pixels never gives 3841.
    final ratio = math.min(math.max(dpr, math.min(dpr * 2, 3840 / longest)), 3839.5 / longest);
    final image = await boundary.toImage(pixelRatio: ratio);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) return null;
      return FrameShot(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes), image.width, image.height);
    } finally {
      image.dispose();
    }
  }

  void _flashScreen() {
    if (!mounted) return;
    setState(() => _flash = true);
    Future<void>.delayed(const Duration(milliseconds: 90), () {
      if (mounted) setState(() => _flash = false);
    });
  }

  String _mediaTitle(Media m) {
    final t = m.extras?['title'];
    if (t != null && t.toString().isNotEmpty) return t.toString();
    return m.uri.split(RegExp(r'[/\\]')).last;
  }

  String _titleOf(Playlist? pl) {
    if (pl == null || pl.index < 0 || pl.index >= pl.medias.length) return kAppName;
    return _mediaTitle(pl.medias[pl.index]);
  }

  String _trackLabel(String id, String? title, String? lang) {
    final parts = <String>['#$id'];
    if (lang != null && lang.isNotEmpty) parts.add('[$lang]');
    if (title != null && title.isNotEmpty) parts.add(title);
    return parts.join('  ');
  }

  String _fmt(Duration d) {
    final mm = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final ss = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return d.inHours > 0 ? '${d.inHours}:$mm:$ss' : '$mm:$ss';
  }

  String _trim(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();

  String _repeatLabel(PlaylistMode m) {
    if (m == PlaylistMode.single) return 'Repeat one';
    if (m == PlaylistMode.loop) return 'Repeat all';
    return 'Repeat off';
  }

  PlaylistMode _nextRepeat(PlaylistMode m) {
    if (m == PlaylistMode.none) return PlaylistMode.loop;
    if (m == PlaylistMode.loop) return PlaylistMode.single;
    return PlaylistMode.none;
  }

  void _toast(String msg, {SnackBarAction? action}) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg), action: action, behavior: SnackBarBehavior.floating));
  }

  // ----------------------------------------------------------------- sheets
  Future<void> _sheet(String title, List<Widget> Function(StateSetter refresh) content) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      backgroundColor: FlexTheme.surface,
      constraints: const BoxConstraints(maxWidth: 620),
      builder: (sheetContext) => StatefulBuilder(
        builder: (localContext, refresh) {
          void safeRefresh(VoidCallback change) {
            if (localContext.mounted && mounted) refresh(change);
          }

          return Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(localContext).bottom),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(localContext).height * 0.76),
              child: SafeArea(
                top: false,
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 4, 8),
                      child: Row(children: [
                        Expanded(
                            child: Text(title,
                                style: Theme.of(localContext)
                                    .textTheme
                                    .titleLarge
                                    ?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.3))),
                        IconButton(
                            tooltip: 'Close',
                            onPressed: () => Navigator.of(localContext).pop(),
                            icon: const Icon(Icons.close_rounded)),
                      ]),
                    ),
                    ...content(safeRefresh),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _choice(String label, bool selected, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 4),
        child: ListTile(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          selected: selected,
          selectedTileColor: const Color(0x1FFFA33B),
          selectedColor: kAccent,
          leading: Icon(selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
              color: selected ? kAccent : FlexTheme.secondary),
          title: Text(label),
          onTap: onTap,
        ),
      );

  /// A sheet row that closes the sheet, then runs [run].
  Widget _action(IconData icon, String label, VoidCallback run) => ListTile(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        leading: Icon(icon),
        title: Text(label),
        trailing: const Icon(Icons.chevron_right_rounded, size: 19, color: FlexTheme.secondary),
        onTap: () {
          Navigator.of(context).pop();
          run();
        },
      );

  Widget _delayRow(String label, double value, void Function(double by) shift) => ListTile(
        title: Text(label),
        subtitle: Text('${(value * 1000).round()} ms'),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(icon: const Icon(Icons.remove), tooltip: '-100 ms', onPressed: () => shift(-0.1)),
          IconButton(icon: const Icon(Icons.restart_alt), tooltip: 'Reset', onPressed: () => shift(-value)),
          IconButton(icon: const Icon(Icons.add), tooltip: '+100 ms', onPressed: () => shift(0.1)),
        ]),
      );

  Widget _chipRow(String label, List<String> options, String selected, ValueChanged<String> onPick) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: const TextStyle(color: FlexTheme.muted, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final o in options) ChoiceChip(label: Text(o), selected: o == selected, onSelected: (_) => onPick(o)),
          ]),
        ]),
      );

  void _showOpenMenu() => _sheet(
      'Open',
      (refresh) => [
            _action(Icons.video_library_outlined, _desktop ? 'Open files or folder' : 'Open files', () => _pickFiles()),
            _action(Icons.playlist_add, 'Add to playlist', () => _pickFiles(append: true)),
            _action(Icons.link, 'Open network stream', _openUrl),
            _action(Icons.subtitles_outlined, 'Load subtitle file', _loadSubtitle),
          ]);

  void _showMore() => _sheet(
      'Playback settings',
      (refresh) => [
            _action(Icons.audiotrack, 'Audio', _showAudio),
            _action(Icons.subtitles, 'Subtitles', _showSubtitles),
            _action(Icons.speed, 'Playback speed', _showSpeed),
            _action(Icons.tune, 'Video settings', _showVideoSettings),
            _action(Icons.equalizer_rounded, 'Equalizer', _showEqualizer),
            const Divider(),
            _action(Icons.bookmarks_outlined, 'Bookmarks', _showBookmarks),
        _action(
            _store.isFavorite(_currentItem()?.uri ?? '') ? Icons.star_rounded : Icons.star_outline_rounded,
            _store.isFavorite(_currentItem()?.uri ?? '') ? 'Remove from favorites' : 'Add to favorites',
            _favoriteCurrent),
        _action(Icons.playlist_add_rounded, 'Add to a playlist', _addCurrentToPlaylist),
        if (player.state.playlist.medias.length > 1)
          _action(Icons.queue_music_rounded, 'Save the queue as a playlist', () => _addCurrentToPlaylist(wholeQueue: true)),
            _action(
                Icons.repeat_rounded,
                _loop.active
                    ? 'A-B repeat: on, tap to turn off'
                    : (_loop.a != null ? 'A-B repeat: set B here' : 'A-B repeat: set A here'),
                _toggleAbLoop),
            if (_chapters.isNotEmpty) _action(Icons.list_rounded, 'Chapters', _showChapters),
            _action(Icons.bedtime_outlined, _sleep.active ? 'Sleep timer (on)' : 'Sleep timer', _showSleepTimer),
            if (Platform.isAndroid) ...[
              _action(Icons.picture_in_picture_alt_rounded, 'Picture-in-picture', _enterPip),
              _action(Icons.lock_outline_rounded, 'Lock screen', _lockScreen),
            ],
            _action(Icons.settings_outlined, 'Player settings', _showPlayerSettings),
            const Divider(),
            _action(Icons.playlist_play_rounded, 'Playlist', _showPlaylist),
            _action(Icons.photo_camera_outlined, 'Take screenshot', _screenshot),
            _action(Icons.folder_open_rounded, 'Open media', _showOpenMenu),
          ]);

  /// mpv's own choice ('aid'/'sid'), read when media_kit only reports "auto":
  /// mpv picks the default tracks itself, so without this no track looks selected.
  final Map<String, String> _mpvTrack = {};

  Future<void> _readMpvTrack(String property) async {
    final native = player.platform;
    if (native is! NativePlayer) return;
    try {
      _mpvTrack[property] = await native.getProperty(property);
    } catch (_) {
      _mpvTrack.remove(property);
    }
  }

  bool _isActive(String id, String currentId, String property) =>
      id == currentId || (currentId == 'auto' && id == _mpvTrack[property]);

  Future<void> _showAudio() async {
    await _readMpvTrack('aid');
    if (!mounted) return;
    await _showAudioSheet();
  }

  Future<void> _showAudioSheet() => _sheet('Audio', (refresh) {
        final current = player.state.track.audio;
        final tracks = player.state.tracks.audio.where((t) => t.id != 'auto' && t.id != 'no').toList();
        return [
          if (tracks.isEmpty) const ListTile(title: Text('No audio tracks')),
          for (final t in tracks)
            _choice(_trackLabel(t.id, t.title, t.language), _isActive(t.id, current.id, 'aid'), () async {
              await player.setAudioTrack(t);
              refresh(() {});
            }),
          const Divider(),
          _delayRow('Audio delay', _audioDelay, (by) {
            _shiftDelay(subtitle: false, by: by);
            refresh(() {});
          }),
          _action(Icons.equalizer_rounded, 'Equalizer: $_eqPreset', _showEqualizer),
        ];
      });

  Future<void> _showSubtitles() async {
    await _readMpvTrack('sid');
    if (!mounted) return;
    await _showSubtitleSheet();
  }

  Future<void> _showSubtitleSheet() => _sheet('Subtitles', (refresh) {
        final current = player.state.track.subtitle;
        final tracks = player.state.tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no').toList();
        // A file loaded by URI shows up in the track list under its numeric id
        // and the title it was given.
        bool selected(SubtitleTrack t) =>
            _isActive(t.id, current.id, 'sid') || (current.uri && current.title != null && t.title == current.title);
        final target = _currentTarget();
        return [
          _choice('Off', current.id == 'no' || (current.id == 'auto' && _mpvTrack['sid'] == 'no'), () async {
            await player.setSubtitleTrack(SubtitleTrack.no());
            refresh(() {});
          }),
          for (final t in tracks)
            _choice(_trackLabel(t.id, t.title, t.language), selected(t), () async {
              await player.setSubtitleTrack(t);
              refresh(() {});
            }),
          _action(Icons.file_open_outlined, 'Load subtitle file…', _loadSubtitle),
          _action(Icons.format_size_rounded, 'Subtitle style…', _showSubtitleStyle),
          const Divider(),
          _delayRow('Subtitle delay', _subDelay, (by) {
            _shiftDelay(subtitle: true, by: by);
            refresh(() {});
          }),
          const Divider(),
          OnlineSubtitlesSection(
            key: ValueKey<String>('online:${target?.key}'),
            service: _online,
            target: target,
            onApply: (subtitle) async {
              if (!mounted || _libraryVisible || target == null || _currentTarget()?.key != target.key) return;
              await _applySubtitle(subtitle);
              // The track list updates once mpv has read the file.
              await Future<void>.delayed(const Duration(milliseconds: 400));
              refresh(() {});
            },
            onOpenSettings: _showOnlineSettings,
          ),
        ];
      });

  void _showOnlineSettings() => showOnlineSubtitleSettings(context, _online);

  void _showSpeed() => _sheet('Playback speed', (refresh) {
        final rate = player.state.rate;
        return [
          for (final s in const [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 3.0, 4.0])
            _choice('${_trim(s)}×', (rate - s).abs() < 0.001, () async {
              await player.setRate(s);
              refresh(() {});
            }),
        ];
      });

  void _showVideoSettings() => _sheet(
      'Video',
      (refresh) => [
            _chipRow('Aspect ratio', const ['Auto', '16:9', '4:3', '21:9', '2.35:1', '1:1'], _aspect, (a) {
              setState(() => _aspect = a);
              _setMpv('video-aspect-override', a == 'Auto' ? '-1' : (a == '2.35:1' ? '2.35' : a));
              refresh(() {});
            }),
            _chipRow('Rotation', const ['0°', '90°', '180°', '270°'], '$_rotation°', (r) {
              final deg = int.parse(r.replaceAll('°', ''));
              setState(() => _rotation = deg);
              _setMpv('video-rotate', '$deg');
              refresh(() {});
            }),
            SwitchListTile(
              title: const Text('Hardware decoding'),
              subtitle: const Text('Turn off if a video shows glitches or a green screen'),
              value: _hwdec,
              onChanged: (v) {
                _setHardwareDecoding(v);
                refresh(() {});
              },
            ),
            SwitchListTile(
              title: const Text('Deinterlace'),
              subtitle: const Text('For old TV and DVD recordings'),
              value: _deinterlace,
              onChanged: (v) {
                setState(() => _deinterlace = v);
                _settings.deinterlace = v;
                _setMpv('deinterlace', v ? 'yes' : 'no');
                refresh(() {});
              },
            ),
            ListTile(
              title: Text(_zoom > 0 ? 'Zoom $_zoomLabel' : 'Zoom'),
              subtitle:
                  Text(_desktop ? 'Pinch on the trackpad to zoom in' : 'Pinch the video with two fingers to zoom in'),
              trailing: _zoom > 0
                  ? TextButton(
                      onPressed: () {
                        _setZoom(0);
                        refresh(() {});
                      },
                      child: const Text('Reset'))
                  : null,
            ),
            _action(Icons.photo_camera_outlined, 'Take screenshot', _screenshot),
          ]);

  void _showPlaylist() => _sheet(
      'Playlist',
      (refresh) => [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(spacing: 8, runSpacing: 4, children: [
                ActionChip(
                  avatar: const Icon(Icons.add, size: 18),
                  label: const Text('Add files'),
                  onPressed: () => _pickFiles(append: true),
                ),
                FilterChip(
                  label: const Text('Shuffle'),
                  selected: _shuffle,
                  onSelected: (v) async {
                    await player.setShuffle(v);
                    if (!mounted) return;
                    setState(() => _shuffle = v);
                    refresh(() {});
                  },
                ),
                StreamBuilder<PlaylistMode>(
                  stream: player.stream.playlistMode,
                  initialData: player.state.playlistMode,
                  builder: (context, snap) {
                    final mode = snap.data ?? PlaylistMode.none;
                    return ActionChip(
                      avatar: Icon(
                        mode == PlaylistMode.single ? Icons.repeat_one : Icons.repeat,
                        size: 18,
                        color: mode == PlaylistMode.none ? null : kAccent,
                      ),
                      label: Text(_repeatLabel(mode)),
                      onPressed: () => player.setPlaylistMode(_nextRepeat(mode)),
                    );
                  },
                ),
              ]),
            ),
            StreamBuilder<Playlist>(
              stream: player.stream.playlist,
              initialData: player.state.playlist,
              builder: (context, snap) {
                final pl = snap.data;
                if (pl == null || pl.medias.isEmpty) {
                  return const ListTile(title: Text('The playlist is empty'));
                }
                return Column(children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    child: Row(children: [
                      Expanded(
                          child: Text('${pl.medias.length} ${pl.medias.length == 1 ? 'item' : 'items'}',
                              style: const TextStyle(color: FlexTheme.muted))),
                      if (pl.index >= 0 && pl.index < pl.medias.length)
                        Text('${pl.index + 1} of ${pl.medias.length}',
                            style: const TextStyle(color: kAccent, fontWeight: FontWeight.w600)),
                    ]),
                  ),
                  for (var i = 0; i < pl.medias.length; i++)
                    ListTile(
                      selected: i == pl.index,
                      selectedTileColor: FlexTheme.elevated,
                      selectedColor: kAccent,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      leading: SizedBox(
                        width: 28,
                        child: Center(
                          child: i == pl.index ? const Icon(Icons.play_arrow, color: kAccent) : Text('${i + 1}'),
                        ),
                      ),
                      title: Text(_mediaTitle(pl.medias[i]), maxLines: 2, overflow: TextOverflow.ellipsis),
                      onTap: () => player.jump(i),
                      trailing: IconButton(
                        icon: const Icon(Icons.close),
                        tooltip: 'Remove',
                        onPressed: () => player.remove(i),
                      ),
                    ),
                ]);
              },
            ),
          ]);

  void _showSleepTimer() => _sheet('Sleep timer', (refresh) {
        void done() {
          setState(() {});
          refresh(() {});
        }

        final left = _sleep.remaining;
        return [
          if (_sleep.active)
            ListTile(
              leading: const Icon(Icons.bedtime_rounded, color: kAccent),
              title: Text(_sleep.endOfVideo
                  ? 'Pausing at the end of this video'
                  : 'Pausing in ${formatCountdown(left ?? Duration.zero)}'),
              trailing: TextButton(
                  onPressed: () {
                    _sleep.cancel();
                    done();
                    _toast('Sleep timer off');
                  },
                  child: const Text('Turn off')),
            ),
          for (final m in SleepTimer.minuteChoices)
            _choice('$m minutes', false, () {
              _sleep.start(Duration(minutes: m));
              done();
              _toast('Playback pauses in $m minutes');
            }),
          _choice('End of this video', _sleep.endOfVideo, () {
            _sleep.startEndOfVideo();
            done();
            _toast('Playback pauses at the end of this video');
          }),
        ];
      });

  void _showBookmarks() => _sheet('Bookmarks', (refresh) {
        final key = _currentTarget()?.key;
        return [
          ListTile(
            leading: const Icon(Icons.bookmark_add_outlined, color: kAccent),
            title: Text('Bookmark ${_fmt(player.state.position)}'),
            subtitle: _desktop ? Text('Shortcut: ${Platform.isMacOS ? '⌘D' : 'Ctrl+D'}') : null,
            onTap: () async {
              await _addBookmark();
              refresh(() {});
            },
          ),
          if (_bookmarks.isEmpty) const ListTile(title: Text('No bookmarks in this video yet')),
          for (final b in _bookmarks)
            ListTile(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              leading: const Icon(Icons.bookmark_rounded, color: Color(0xFF4FC3F7)),
              title: Text(_fmt(b.position)),
              subtitle: b.label.isEmpty ? null : Text(b.label, maxLines: 1, overflow: TextOverflow.ellipsis),
              onTap: () {
                Navigator.of(context).pop();
                player.seek(b.position);
              },
              trailing: IconButton(
                tooltip: 'Remove',
                icon: const Icon(Icons.close_rounded),
                onPressed: key == null
                    ? null
                    : () async {
                        final list = await _bookmarkStore.remove(key, b.position);
                        if (!mounted) return;
                        setState(() => _bookmarks = list);
                        refresh(() {});
                      },
              ),
            ),
        ];
      });

  void _showChapters() => _sheet('Chapters', (refresh) {
        final current = chapterAt(_chapters, player.state.position);
        return [
          if (_chapters.isEmpty) const ListTile(title: Text('This video has no chapters')),
          for (var i = 0; i < _chapters.length; i++)
            _choice(
                '${_fmt(_chapters[i].start)}   ${_chapters[i].title.isEmpty ? 'Chapter ${i + 1}' : _chapters[i].title}',
                i == current, () {
              Navigator.of(context).pop();
              player.seek(_chapters[i].start);
            }),
        ];
      });

  static const List<String> _bandLabels = ['60 Hz', '230 Hz', '910 Hz', '3.6 kHz', '14 kHz'];

  void _showEqualizer() => _sheet(
      'Equalizer',
      (refresh) => [
            _chipRow('Preset', [...kEqPresets.keys, if (_eqPreset == 'Custom') 'Custom'], _eqPreset, (p) {
              if (p == 'Custom') return;
              _setEqualizer(p, List.of(kEqPresets[p]!));
              refresh(() {});
            }),
            for (var i = 0; i < kEqBands.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(children: [
                  SizedBox(width: 64, child: Text(_bandLabels[i], style: const TextStyle(color: Colors.white70))),
                  Expanded(
                    child: Slider(
                      min: -12,
                      max: 12,
                      divisions: 24,
                      value: _eqGains[i].clamp(-12.0, 12.0).toDouble(),
                      label: '${_eqGains[i] > 0 ? '+' : ''}${_eqGains[i].round()} dB',
                      onChanged: (v) {
                        _setEqualizer('Custom', List.of(_eqGains)..[i] = v.roundToDouble(), apply: false);
                        refresh(() {});
                      },
                      onChangeEnd: (_) => _applyEqualizer(report: true),
                    ),
                  ),
                  SizedBox(
                      width: 48,
                      child: Text('${_eqGains[i] > 0 ? '+' : ''}${_eqGains[i].round()} dB', textAlign: TextAlign.end)),
                ]),
              ),
          ]);

  void _showSubtitleStyle() => _sheet('Subtitle style', (refresh) {
        void set(SubtitleStyle style) {
          setState(() => _subStyle = style);
          _settings.subtitleStyle = style;
          _applySubtitleStyle();
          refresh(() {});
        }

        return [
          ListTile(
            title: Text('Size: ${(_subStyle.scale * 100).round()}%'),
            subtitle: Slider(
              min: 0.5,
              max: 2.5,
              divisions: 20,
              value: _subStyle.scale,
              onChanged: (v) => set(_subStyle.copyWith(scale: v)),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Row(children: [
              const Expanded(child: Text('Colour')),
              for (final c in SubtitleStyle.colors)
                Padding(
                  padding: const EdgeInsets.only(left: 10),
                  child: Semantics(
                    button: true,
                    selected: _subStyle.color == c,
                    label: 'Subtitle colour',
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () => set(_subStyle.copyWith(color: c)),
                      child: Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: Color(c),
                          shape: BoxShape.circle,
                          border: Border.all(color: _subStyle.color == c ? kAccent : Colors.white24, width: 3),
                        ),
                      ),
                    ),
                  ),
                ),
            ]),
          ),
          SwitchListTile(
            title: const Text('Dark box behind the text'),
            subtitle: const Text('Easier to read on bright scenes'),
            value: _subStyle.background,
            onChanged: (v) => set(_subStyle.copyWith(background: v)),
          ),
          ListTile(
            title: Text(_subStyle.lift == 0 ? 'Position: bottom' : 'Position: ${_subStyle.lift}% higher'),
            subtitle: Slider(
              min: 0,
              max: 40,
              divisions: 8,
              value: _subStyle.lift.toDouble(),
              onChanged: (v) => set(_subStyle.copyWith(lift: v.round())),
            ),
          ),
          if (_libass)
            const ListTile(
              dense: true,
              subtitle: Text('Styled subtitles (ASS/SSA) keep their own colours; size and position still apply.'),
            ),
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.only(right: 12),
              child: TextButton(onPressed: () => set(const SubtitleStyle()), child: const Text('Reset')),
            ),
          ),
        ];
      });

  static const Map<String, String> _orientationLabels = {
    'auto': 'Auto',
    'landscape': 'Landscape',
    'portrait': 'Portrait',
    'video': 'Match video',
  };

  void _showPlayerSettings() => _sheet(
      'Player settings',
      (refresh) => [
            if (Platform.isAndroid) ...[
              SwitchListTile(
                title: const Text('Play in background'),
                subtitle: const Text('Keep the sound playing when you leave the app or turn the screen off'),
                value: _settings.backgroundPlay,
                onChanged: (v) {
                  _settings.backgroundPlay = v;
                  refresh(() {});
                },
              ),
              SwitchListTile(
                title: const Text('Picture-in-picture on Home'),
                subtitle: const Text('Leaving the app while a video plays shrinks it into a small window'),
                value: _settings.autoPip,
                onChanged: (v) {
                  _settings.autoPip = v;
                  _updatePip();
                  refresh(() {});
                },
              ),
              _chipRow('Screen rotation while playing', _orientationLabels.values.toList(),
                  _orientationLabels[_settings.orientation] ?? 'Auto', (label) {
                _settings.orientation = _orientationLabels.entries.firstWhere((e) => e.value == label).key;
                _applyOrientation();
                refresh(() {});
              }),
            ],
            if (Platform.isMacOS || Platform.isWindows)
              SwitchListTile(
                title: const Text('Keep window on top'),
                subtitle: const Text('The player stays above other windows'),
                value: _keepOnTop,
                onChanged: (v) {
                  _setKeepOnTop(v);
                  refresh(() {});
                },
              ),
            SwitchListTile(
              title: const Text('Hardware decoding'),
              subtitle: const Text('Remembered for every video'),
              value: _hwdec,
              onChanged: (v) {
                _setHardwareDecoding(v);
                refresh(() {});
              },
            ),
          ]);

  // --------------------------------------------------------------------- UI
  Widget _barButton(IconData icon, String tip, VoidCallback onTap) => Tooltip(
        message: tip,
        child: _desktop
            ? MaterialDesktopCustomButton(onPressed: onTap, icon: Icon(icon))
            : MaterialCustomButton(onPressed: onTap, icon: Icon(icon)),
      );

  List<Widget> _topBar(double width) {
    // Reserve space for the filename; overflow actions remain in More.
    final wide = _desktop && width >= 900;
    final medium = width >= 500;
    final normal = width >= 380;
    return [
      _barButton(Icons.arrow_back_rounded, 'Library', _closePlayer),
      const SizedBox(width: 4),
      Expanded(
        child: StreamBuilder<Playlist>(
          stream: player.stream.playlist,
          initialData: player.state.playlist,
          builder: (context, snap) => Text(
            _titleOf(snap.data),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 15.5,
              fontWeight: FontWeight.w700,
              shadows: [Shadow(color: Color(0x99000000), blurRadius: 8)],
            ),
          ),
        ),
      ),
      if (medium) _barButton(Icons.photo_camera_outlined, _desktop ? 'Screenshot (S)' : 'Screenshot', _screenshot),
      if (wide) _barButton(Icons.folder_open_rounded, 'Open', _showOpenMenu),
      if (normal) _barButton(Icons.playlist_play_rounded, 'Playlist', _showPlaylist),
      _barButton(Icons.subtitles_outlined, 'Subtitles', _showSubtitles),
      if (Platform.isAndroid && medium)
        _barButton(Icons.picture_in_picture_alt_rounded, 'Picture-in-picture', _enterPip),
      if (!_desktop) _barButton(Icons.lock_outline_rounded, 'Lock screen', _lockScreen),
      if (wide) ...[
        _barButton(Icons.audiotrack_rounded, 'Audio', _showAudio),
        _barButton(Icons.speed_rounded, 'Speed', _showSpeed),
        _barButton(Icons.tune_rounded, 'Video', _showVideoSettings),
        _barButton(Icons.more_horiz_rounded, 'More', _showMore),
      ] else
        _barButton(Icons.more_vert, 'Playback settings', _showMore),
    ];
  }

  MaterialVideoControlsThemeData _mobileTheme(List<Widget> top) => MaterialVideoControlsThemeData(
        topButtonBar: top,
        topButtonBarMargin: const EdgeInsets.only(left: 4, right: 8),
        backdropColor: const Color(0x80000000),
        primaryButtonBar: [
          const Spacer(flex: 2),
          const MaterialSkipPreviousButton(iconSize: 36),
          const Spacer(),
          PlayPauseOrb(player: player),
          const Spacer(),
          const MaterialSkipNextButton(iconSize: 36),
          const Spacer(flex: 2),
        ],
        volumeGesture: true, // swipe up/down on the right: volume
        brightnessGesture: true, // swipe up/down on the left: brightness
        seekGesture: true, // swipe left/right: seek
        seekOnDoubleTap: true, // double-tap sides: ±10 s
        speedUpOnLongPress: true, // hold: 2× while pressed
        seekBarPositionColor: kAccent,
        seekBarThumbColor: kAccent,
        displaySeekBar: false,
        // Seek bar (28) + buttons (44): fixed heights, so nothing can overflow
        // the bar and become untappable.
        buttonBarHeight: 72,
        bottomButtonBar: [
          Expanded(
            child: SizedBox(
              height: 72,
              child: Column(children: [
                SizedBox(height: 28, child: _seekBar()),
                SizedBox(
                  height: 44,
                  child: Row(children: [
                    const MaterialPositionIndicator(
                      style: TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600, fontFeatures: [FontFeature.tabularFigures()]),
                    ),
                    const Spacer(),
                    MaterialCustomButton(
                        icon: const Icon(Icons.replay_30_rounded, semanticLabel: 'Back 30 seconds'),
                        onPressed: () => _skip(-30)),
                    MaterialCustomButton(
                        icon: const Icon(Icons.forward_30_rounded, semanticLabel: 'Forward 30 seconds'),
                        onPressed: () => _skip(30)),
                    const MaterialFullscreenButton(),
                  ]),
                ),
              ]),
            ),
          ),
        ],
      );

  /// Seek bar with chapter and bookmark marks, the A-B range and a preview.
  Widget _seekBar() => FlexSeekBar(
        player: player,
        accent: kAccent,
        data: _bar,
        preview: _seekPreview,
        currentUri: () => _currentMedia()?.uri,
      );

  MaterialDesktopVideoControlsThemeData _desktopTheme(List<Widget> top) => MaterialDesktopVideoControlsThemeData(
        topButtonBar: top,
        bufferingIndicatorBuilder: _desktopBufferingIndicator,
        displaySeekBar: false,
        buttonBarHeight: 76,
        bottomButtonBar: [
          Expanded(
            child: SizedBox(
              height: 76,
              child: Column(children: [
                SizedBox(height: 28, child: _seekBar()),
                SizedBox(
                    height: 48,
                    child: Row(children: [
                      const MaterialDesktopSkipPreviousButton(),
                      Tooltip(
                        message: 'Back 30 seconds',
                        child: MaterialDesktopCustomButton(
                            icon: const Icon(Icons.replay_30_rounded), onPressed: () => _skip(-30)),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: PlayPauseOrb(player: player, size: 40),
                      ),
                      Tooltip(
                        message: 'Forward 30 seconds',
                        child: MaterialDesktopCustomButton(
                            icon: const Icon(Icons.forward_30_rounded), onPressed: () => _skip(30)),
                      ),
                      const MaterialDesktopSkipNextButton(),
                      const MaterialDesktopVolumeButton(),
                      const MaterialDesktopPositionIndicator(),
                      const Spacer(),
                      ValueListenableBuilder<SeekBarData>(
                        valueListenable: _bar,
                        builder: (context, bar, _) => Row(mainAxisSize: MainAxisSize.min, children: [
                          if (bar.loop.a != null)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: Text(bar.loop.active ? 'A-B' : 'A-',
                                  style: const TextStyle(color: Color(0xFF4FC3F7), fontWeight: FontWeight.w700)),
                            ),
                          if (bar.sleepOn)
                            const Padding(
                                padding: EdgeInsets.only(right: 8),
                                child: Icon(Icons.bedtime_rounded, size: 18, color: Colors.white70)),
                        ]),
                      ),
                      const MaterialDesktopFullscreenButton(),
                    ])),
              ]),
            ),
          ),
        ],
        seekBarThumbColor: kAccent,
        seekBarPositionColor: kAccent,
        modifyVolumeOnScroll: true,
        toggleFullscreenOnDoublePress: true,
      );

  Widget _desktopBufferingIndicator(BuildContext context) {
    final error = _lastError;
    if (!_engineIdle || error == null || error.source != _captureToken()) {
      return const CircularProgressIndicator(color: Colors.white);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: Semantics(
        liveRegion: true,
        child: Text(
          'Could not play this media.\n${scrubLogText(error.message)}',
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white),
        ),
      ),
    );
  }

  /// The Mac menus, built once (and again only when Keep on Top changes):
  /// a new list on every rebuild would make Flutter resend the whole menu
  /// bar, and a menu click that lands during a resend is lost.
  List<PlatformMenuItem>? _macMenus;
  bool? _macMenusOnTop;

  Widget _withMacMenus(Widget child) {
    if (!Platform.isMacOS) return child;
    if (_macMenus == null || _macMenusOnTop != _keepOnTop) {
      _macMenus = _buildMacMenus();
      _macMenusOnTop = _keepOnTop;
    }
    return PlatformMenuBar(menus: _macMenus!, child: child);
  }

  List<PlatformMenuItem> _buildMacMenus() {
    SingleActivator cmd(LogicalKeyboardKey key, {bool shift = false}) => SingleActivator(key, meta: true, shift: shift);
    return [
        PlatformMenu(label: kAppName, menus: [
          PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.about),
          PlatformMenuItem(
              label: 'Settings…', shortcut: cmd(LogicalKeyboardKey.comma), onSelected: _openSettings),
          PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.quit),
        ]),
        PlatformMenu(label: 'File', menus: [
          PlatformMenuItem(
              label: 'Library', shortcut: cmd(LogicalKeyboardKey.keyL, shift: true), onSelected: () => _closePlayer()),
          PlatformMenuItem(
              label: 'Open Files or Folder…', shortcut: cmd(LogicalKeyboardKey.keyO), onSelected: () => _pickFiles()),
          PlatformMenuItem(
              label: 'Add to Playlist…',
              shortcut: cmd(LogicalKeyboardKey.keyO, shift: true),
              onSelected: () => _pickFiles(append: true)),
          PlatformMenuItem(label: 'Open Network Stream…', shortcut: cmd(LogicalKeyboardKey.keyN), onSelected: _openUrl),
          PlatformMenuItem(
              label: 'Network Media Servers…', shortcut: cmd(LogicalKeyboardKey.keyN, shift: true), onSelected: _openNetwork),
          PlatformMenuItem(label: 'Load Subtitle File…', onSelected: _loadSubtitle),
        ]),
        PlatformMenu(label: 'Playback', menus: [
          PlatformMenuItem(
              label: 'Play / Pause', shortcut: cmd(LogicalKeyboardKey.keyP), onSelected: () => player.playOrPause()),
          PlatformMenuItem(
              label: 'Next', shortcut: cmd(LogicalKeyboardKey.arrowRight), onSelected: () => player.next()),
          PlatformMenuItem(
              label: 'Previous', shortcut: cmd(LogicalKeyboardKey.arrowLeft), onSelected: () => player.previous()),
          PlatformMenuItemGroup(members: [
            PlatformMenuItem(
                label: 'Faster', shortcut: cmd(LogicalKeyboardKey.bracketRight), onSelected: () => _nudgeSpeed(0.25)),
            PlatformMenuItem(
                label: 'Slower', shortcut: cmd(LogicalKeyboardKey.bracketLeft), onSelected: () => _nudgeSpeed(-0.25)),
            PlatformMenuItem(
                label: 'Normal Speed', shortcut: cmd(LogicalKeyboardKey.digit0), onSelected: () => player.setRate(1.0)),
          ]),
          PlatformMenuItem(label: 'Playlist…', shortcut: cmd(LogicalKeyboardKey.keyL), onSelected: _showPlaylist),
          PlatformMenuItemGroup(members: [
            PlatformMenuItem(
                label: 'Bookmark This Moment', shortcut: cmd(LogicalKeyboardKey.keyD), onSelected: _addBookmark),
            PlatformMenuItem(
                label: 'Bookmarks…', shortcut: cmd(LogicalKeyboardKey.keyD, shift: true), onSelected: _showBookmarks),
            PlatformMenuItem(label: 'A-B Repeat', shortcut: cmd(LogicalKeyboardKey.keyR), onSelected: _toggleAbLoop),
          ]),
          PlatformMenuItemGroup(members: [
            PlatformMenuItem(
                label: 'Next Chapter',
                shortcut: cmd(LogicalKeyboardKey.arrowRight, shift: true),
                onSelected: () => _jumpChapter(1)),
            PlatformMenuItem(
                label: 'Previous Chapter',
                shortcut: cmd(LogicalKeyboardKey.arrowLeft, shift: true),
                onSelected: () => _jumpChapter(-1)),
            PlatformMenuItem(label: 'Chapters…', onSelected: _showChapters),
          ]),
          PlatformMenuItem(label: 'Sleep Timer…', onSelected: _showSleepTimer),
        ]),
        PlatformMenu(label: 'Audio', menus: [
          PlatformMenuItem(label: 'Audio Tracks & Delay…', onSelected: _showAudio),
          PlatformMenuItem(label: 'Equalizer…', onSelected: _showEqualizer),
        ]),
        PlatformMenu(label: 'Subtitles', menus: [
          PlatformMenuItem(label: 'Subtitle Tracks & Delay…', onSelected: _showSubtitles),
          PlatformMenuItem(label: 'Subtitle Style…', onSelected: _showSubtitleStyle),
          PlatformMenuItem(label: 'Load Subtitle File…', onSelected: _loadSubtitle),
          PlatformMenuItem(label: 'Online Subtitle Settings…', onSelected: _showOnlineSettings),
        ]),
        PlatformMenu(label: 'Video', menus: [
          PlatformMenuItem(label: 'Video Settings…', onSelected: _showVideoSettings),
          PlatformMenuItem(
              label: 'Take Screenshot', shortcut: cmd(LogicalKeyboardKey.keyE, shift: true), onSelected: _screenshot),
        ]),
        PlatformMenu(label: 'Window', menus: [
          PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.minimizeWindow),
          PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.zoomWindow),
          PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.toggleFullScreen),
          PlatformMenuItem(
              label: _keepOnTop ? 'Keep on Top ✓' : 'Keep on Top',
              shortcut: cmd(LogicalKeyboardKey.keyT),
              onSelected: () => _setKeepOnTop(!_keepOnTop)),
        ]),
    ];
  }

  /// Two-finger pinch (touch) or trackpad pinch zooms the picture with mpv,
  /// so the controls stay their normal size. Raw pointer events are used so
  /// the player's own swipe and tap gestures keep working.
  Widget _pinchZoom(Widget child) {
    double spread() {
      final points = _pointers.values.toList();
      return points.length < 2 ? 0 : (points[0] - points[1]).distance;
    }

    void end() {
      _pinchStartDistance = null;
      _pinchStartZoom = null;
      if (_pinching) setState(() => _pinching = false);
    }

    return Listener(
      onPointerDown: (e) {
        _pointers[e.pointer] = e.position;
        if (_pointers.length == 2 && !_showingLibrary && !_locked) {
          _pinchStartDistance = spread();
          _pinchStartZoom = _zoom;
        }
      },
      onPointerMove: (e) {
        if (!_pointers.containsKey(e.pointer)) return;
        _pointers[e.pointer] = e.position;
        final start = _pinchStartDistance;
        if (_pointers.length == 2 && start != null && start > 24) {
          final scale = spread() / start;
          if (!_pinching && (scale - 1).abs() > 0.06) setState(() => _pinching = true);
          if (_pinching) _setZoom(_pinchStartZoom! + math.log(scale) / math.ln2);
        }
      },
      onPointerUp: (e) {
        _pointers.remove(e.pointer);
        if (_pointers.length < 2) end();
      },
      onPointerCancel: (e) {
        _pointers.remove(e.pointer);
        if (_pointers.length < 2) end();
      },
      onPointerPanZoomStart: (_) {
        if (!_showingLibrary) _pinchStartZoom = _zoom;
      },
      onPointerPanZoomUpdate: (e) {
        final start = _pinchStartZoom;
        if (start == null || (e.scale - 1).abs() < 0.02) return;
        if (!_pinching) setState(() => _pinching = true);
        _setZoom(start + math.log(e.scale) / math.ln2);
      },
      onPointerPanZoomEnd: (_) => end(),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    _route = ModalRoute.of(context);
    // The player controls keep the top bar they were first given, so the bar
    // measures itself: rotating a phone or resizing the window updates it.
    final top = <Widget>[
      Expanded(child: LayoutBuilder(builder: (context, box) => Row(children: _topBar(box.maxWidth)))),
    ];
    final video = Video(
      controller: controller,
      controls: _inPip ? NoVideoControls : (_desktop ? MaterialDesktopVideoControls : MaterialVideoControls),
      // didChangeAppLifecycleState decides when leaving the app pauses
      // (not in picture-in-picture, not with "Play in background" on).
      pauseUponEnteringBackgroundMode: false,
      subtitleViewConfiguration: SubtitleViewConfiguration(
        visible: !_libass,
        style: TextStyle(
          height: 1.4,
          fontSize: 32 * _subStyle.scale,
          color: Color(_subStyle.color),
          fontWeight: FontWeight.w500,
          backgroundColor: _subStyle.background ? const Color(0xaa000000) : Colors.transparent,
          shadows: _subStyle.background
              ? null
              : const [
                  Shadow(blurRadius: 3),
                  Shadow(offset: Offset(1.5, 1.5), blurRadius: 2),
                  Shadow(offset: Offset(-1, -1), blurRadius: 2)
                ],
        ),
        padding: EdgeInsets.fromLTRB(16, 0, 16, 24 + MediaQuery.sizeOf(context).height * _subStyle.lift / 100),
      ),
    );
    final Widget themedVideo = _desktop
        ? MaterialDesktopVideoControlsTheme(
            normal: _desktopTheme(top),
            fullscreen: _desktopTheme(top),
            child: video,
          )
        : MaterialVideoControlsTheme(
            normal: _mobileTheme(top),
            fullscreen: _mobileTheme(top),
            child: video,
          );

    final library = LibraryView(
      key: _libraryKey,
      source: _mediaSource,
      onPlay: _playLibrary,
      onOpenFiles: () => _pickFiles(),
      onOpenStream: _openUrl,
      onOnlineSubtitles: _showOnlineSettings,
      cacheDirectory: _dataDir,
      onOpenNetwork: _openNetwork,
      onOpenSettings: _openSettings,
      onNavigationChanged: () {
        if (mounted) setState(() {});
      },
    );

    return _withMacMenus(
      Scaffold(
        backgroundColor: Colors.black,
        body: StreamBuilder<Playlist>(
          stream: player.stream.playlist,
          initialData: player.state.playlist,
          builder: (context, snap) {
            final empty = snap.data?.medias.isEmpty ?? true;
            final showLibrary = _libraryVisible || empty;
            final libraryCanPop = _libraryKey.currentState?.canPop ?? true;
            return PopScope<Object?>(
              // Back: player → library → folder list → leave the app.
              canPop: showLibrary && libraryCanPop && !_locked,
              onPopInvokedWithResult: (didPop, result) {
                if (didPop) return;
                if (_locked && !showLibrary) {
                  _toast('The screen is locked. Tap the screen, then the lock, to unlock');
                  return;
                }
                if (showLibrary) {
                  _libraryKey.currentState?.handleBack();
                } else {
                  _closePlayer();
                }
              },
              // In the player, Space only plays or pauses (see _onKey): it
              // must not also press whichever button was clicked last.
              child: Shortcuts(
                shortcuts: showLibrary || !_desktop
                    ? const <ShortcutActivator, Intent>{}
                    : const {SingleActivator(LogicalKeyboardKey.space): DoNothingAndStopPropagationIntent()},
                child: RepaintBoundary(
                  key: _screenKey,
                  child: Stack(children: [
                    Positioned.fill(
                      child: ExcludeFocus(
                        excluding: showLibrary,
                        child: ExcludeSemantics(excluding: showLibrary, child: _pinchZoom(themedVideo)),
                      ),
                    ),
                    if (_pinching && !showLibrary)
                      Positioned(
                        top: 24,
                        left: 0,
                        right: 0,
                        child: IgnorePointer(
                          child: Center(
                            child: DecoratedBox(
                              decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(18)),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                                child: Text('Zoom $_zoomLabel',
                                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (!showLibrary && _currentMedia()?.extras?['audio'] == true)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: Center(
                            child: Column(mainAxisSize: MainAxisSize.min, children: [
                              const Icon(Icons.music_note_rounded, size: 96, color: Colors.white24),
                              const SizedBox(height: 12),
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 32),
                                child: Text(
                                  stripExtension(_titleOf(player.state.playlist)),
                                  textAlign: TextAlign.center,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.white70, fontSize: 18, fontWeight: FontWeight.w600),
                                ),
                              ),
                            ]),
                          ),
                        ),
                      ),
                    if (_locked && !showLibrary && !_inPip)
                      Positioned.fill(child: _LockOverlay(onUnlock: () => setState(() => _locked = false))),
                    // Kept alive while a video plays, so folders and scroll positions stay put.
                    Positioned.fill(
                      child: Offstage(
                        offstage: !showLibrary,
                        // A hidden library must not keep keyboard focus, or keys
                        // meant for the player go to the video picked last.
                        child: ExcludeFocus(
                          excluding: !showLibrary,
                          child: TickerMode(enabled: showLibrary, child: library),
                        ),
                      ),
                    ),
                    Positioned.fill(
                      child: IgnorePointer(
                        child: AnimatedOpacity(
                          opacity: _flash ? 0.55 : 0,
                          duration: const Duration(milliseconds: 90),
                          child: const ColoredBox(color: Colors.white),
                        ),
                      ),
                    ),
                  ]),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Covers the player while the screen is locked: touches do nothing, except
/// that a tap shows the unlock button for a few seconds.
class _LockOverlay extends StatefulWidget {
  const _LockOverlay({required this.onUnlock});
  final VoidCallback onUnlock;

  @override
  State<_LockOverlay> createState() => _LockOverlayState();
}

class _LockOverlayState extends State<_LockOverlay> {
  bool _showButton = true;
  Timer? _hide;

  @override
  void initState() {
    super.initState();
    _scheduleHide();
  }

  void _scheduleHide() {
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _showButton = false);
    });
  }

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        setState(() => _showButton = true);
        _scheduleHide();
      },
      onDoubleTap: () {},
      onLongPress: () {},
      onVerticalDragStart: (_) {},
      onHorizontalDragStart: (_) {},
      child: Align(
        alignment: const Alignment(0, 0.75),
        child: AnimatedOpacity(
          opacity: _showButton ? 1 : 0,
          duration: const Duration(milliseconds: 200),
          child: IgnorePointer(
            ignoring: !_showButton,
            child: Material(
              color: Colors.black54,
              shape: const StadiumBorder(),
              child: InkWell(
                customBorder: const StadiumBorder(),
                onTap: widget.onUnlock,
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.lock_rounded, color: Colors.white),
                    SizedBox(width: 10),
                    Text('Tap to unlock', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
