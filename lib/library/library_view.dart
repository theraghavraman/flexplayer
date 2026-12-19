import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_theme.dart';
import '../flex_widgets.dart';
import '../native_bridge.dart';
import '../playback_policy.dart';
import 'library_model.dart';
import 'library_store.dart';
import 'media_source.dart';
import 'playlist_dialog.dart';

/// Shared colours; the video itself still uses a true-black background.
class LibraryPalette {
  static const Color black = FlexTheme.canvas;
  static const Color raised = FlexTheme.surface;
  static const Color raisedHigh = FlexTheme.elevated;
  static const Color line = FlexTheme.outline;
  static const Color text = FlexTheme.text;
  static const Color textMid = FlexTheme.muted;
  static const Color textLow = FlexTheme.secondary;
  static const Color accent = FlexTheme.accent;
}

/// Opens [videos] as the playlist, starting at [index].
/// With [fromStart] the saved position of that video is ignored.
typedef PlayVideos = void Function(List<VideoItem> videos, int index, bool fromStart);

/// The home screen: every video on the device, folder by folder.
class LibraryView extends StatefulWidget {
  const LibraryView({
    super.key,
    required this.source,
    required this.onPlay,
    required this.onOpenFiles,
    required this.onOpenStream,
    required this.onOnlineSubtitles,
    required this.onNavigationChanged,
    this.cacheDirectory,
    this.onOpenNetwork,
    this.onOpenSettings,
  });

  final MediaSource source;
  final PlayVideos onPlay;
  final VoidCallback onOpenFiles;
  final VoidCallback onOpenStream;
  final VoidCallback onOnlineSubtitles;

  /// Called when [LibraryViewState.canPop] may have changed.
  final VoidCallback onNavigationChanged;

  /// Where the last scan is kept so the library shows at once on launch;
  /// null keeps no cache (tests).
  final Future<String?> Function()? cacheDirectory;
  final VoidCallback? onOpenNetwork;
  final VoidCallback? onOpenSettings;

  @override
  State<LibraryView> createState() => LibraryViewState();
}

class LibraryViewState extends State<LibraryView> {
  static final bool _desktop = !Platform.isAndroid && !Platform.isIOS;
  static final String? _home = userHome();

  SharedPreferences? _prefs;
  late final ThumbnailLoader _thumbs = ThumbnailLoader(widget.source);

  LibraryAccess? _access;
  bool _askedBefore = false;
  bool _deniedAfterAsk = false;
  bool _scanning = false;
  bool _loaded = false;
  String? _error;
  DateTime _lastScan = DateTime.fromMillisecondsSinceEpoch(0);

  List<VideoItem> _videos = const [];
  List<VideoFolder> _folders = const [];
  String? _folderKey;

  // Favorites, playlists, hidden folders and the Videos/Music switch.
  LibraryStore _store = LibraryStore(null);
  LibraryCache? _cache;
  Set<String> _hidden = const {};
  bool _music = false;
  bool _audioAllowed = true;
  String? _playlistId;

  /// The items of the current kind (videos or music), hidden folders left out.
  List<VideoItem> _shown = const [];
  String get _noun => _music ? 'track' : 'video';
  bool get _hasAudio => _videos.any((v) => v.isAudio);
  bool _searching = false;
  final TextEditingController _search = TextEditingController();

  FolderSort _folderSort = FolderSort.recent;
  VideoSort _videoSort = VideoSort.newest;
  bool _grid = false;

  // Sorting a big folder on every rebuild is wasteful; remember the last result.
  List<VideoItem>? _sortedCache;
  Object? _sortedCacheKey;

  /// False while a folder or the search is open: Back closes those first.
  bool get canPop => _folderKey == null && _playlistId == null && !_searching;

  /// Regroups after the scan, the Videos/Music switch or hiding a folder.
  void _regroup() {
    _shown = [
      for (final v in _videos)
        if (v.isAudio == _music && !_hidden.contains(v.folderKey)) v,
    ];
    _folders = groupByFolder(_shown);
    _sortedCache = null;
    _shownIndex = null;
  }

  /// Position of each shown item by uri, built when Continue watching needs it.
  Map<String, int>? _shownIndex;

  /// Re-reads hidden and added folders after Settings changed them, and rescans.
  Future<void> reloadPreferences() async {
    if (!mounted) return;
    final source = widget.source;
    if (source is DesktopMediaSource) source.extraRoots = _store.extraFolders;
    setState(() {
      _hidden = _store.hiddenFolders.keys.toSet();
      _regroup();
    });
    await _scan();
  }

  /// Shows a short message from the library.
  void _say(String text) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// Handles the system Back gesture while the library is showing.
  void handleBack() {
    if (_searching) {
      _closeSearch();
    } else if (_playlistId != null) {
      setState(() => _playlistId = null);
      widget.onNavigationChanged();
    } else if (_folderKey != null) {
      setState(() => _folderKey = null);
      widget.onNavigationChanged();
    }
  }

  /// Re-reads saved positions after the player closes.
  void refreshProgress() {
    if (mounted) setState(() {});
  }

  /// The app came back to the foreground: the permission may have changed in
  /// Settings and new videos may have arrived.
  Future<void> onAppResumed() async {
    if (!mounted) return;
    if (_scanning) {
      _rescanQueued = true;
      return;
    }
    final before = _access;
    final now = await _readAccess();
    if (!mounted) return;
    _applyAccess(now);
    await _readAudioAccess();
    if (now == LibraryAccess.denied) return;
    final stale = DateTime.now().difference(_lastScan) > const Duration(seconds: 20);
    if (before != now || stale) await _scan();
  }

  // ---------------------------------------------------------------- loading
  Future<void> _start() async {
    try {
      _prefs = await SharedPreferences.getInstance();
    } catch (_) {
      _prefs = null;
    }
    if (!mounted) return;
    final p = _prefs;
    if (p != null) {
      _folderSort = _byName(FolderSort.values, p.getString('library.folderSort')) ?? FolderSort.recent;
      _videoSort = _byName(VideoSort.values, p.getString('library.videoSort')) ?? VideoSort.newest;
      _grid = p.getBool('library.grid') ?? false;
      _askedBefore = p.getBool('library.asked') ?? false;
      _music = p.getString('library.kind') == 'music';
    }
    _store = LibraryStore(p);
    _hidden = _store.hiddenFolders.keys.toSet();
    final source = widget.source;
    if (source is DesktopMediaSource) source.extraRoots = _store.extraFolders;
    await _readAudioAccess();
    var access = await _readAccess();
    if (!mounted) return;
    setState(() => _access = access);
    // Ask once, on first launch; afterwards the panel's button asks.
    if (access == LibraryAccess.denied && widget.source.canRequestAccess && !_askedBefore) {
      access = await _request();
    }
    if (access != LibraryAccess.denied) {
      await _loadCache();
      await _scan();
    }
  }

  Future<void> _readAudioAccess() async {
    final source = widget.source;
    if (source is! AndroidMediaSource) return;
    final allowed = await source.audioAccess();
    if (mounted && allowed != _audioAllowed) setState(() => _audioAllowed = allowed);
  }

  Future<void> _allowAudio() async {
    final source = widget.source;
    if (source is! AndroidMediaSource) return;
    final allowed = await source.requestAudioAccess();
    if (!mounted) return;
    setState(() => _audioAllowed = allowed);
    if (allowed) await _scan();
  }

  /// Shows the last scan straight away; the fresh scan replaces it.
  Future<void> _loadCache() async {
    final dir = await widget.cacheDirectory?.call();
    if (dir == null || !mounted) return;
    final cache = _cache = LibraryCache(dir);
    final (items, index) = await cache.load();
    // Only with full access: with Android's "selected videos only" access the
    // saved list can name videos the user no longer shares.
    if (!mounted || _loaded || items.isEmpty || _access != LibraryAccess.granted) return;
    final source = widget.source;
    if (source is DesktopMediaSource) source.index = index;
    setState(() {
      _videos = items;
      _regroup();
      _loaded = true;
    });
  }

  void _setMusic(bool music) {
    if (music == _music) return;
    setState(() {
      _music = music;
      _folderKey = null;
      _regroup();
    });
    _prefs?.setString('library.kind', music ? 'music' : 'videos');
    widget.onNavigationChanged();
  }

  static T? _byName<T extends Enum>(List<T> values, String? name) {
    for (final v in values) {
      if (v.name == name) return v;
    }
    return null;
  }

  Future<LibraryAccess> _readAccess() async {
    try {
      return await widget.source.access();
    } catch (_) {
      return LibraryAccess.denied;
    }
  }

  Future<LibraryAccess> _request() async {
    _askedBefore = true;
    _prefs?.setBool('library.asked', true);
    LibraryAccess result;
    try {
      result = await widget.source.requestAccess();
    } catch (_) {
      result = LibraryAccess.denied;
    }
    if (mounted) {
      _deniedAfterAsk = result == LibraryAccess.denied;
      _applyAccess(result);
    }
    return result;
  }

  Future<void> _allowAccess() async {
    final result = await _request();
    if (result != LibraryAccess.denied) await _scan();
  }

  Future<void> _refresh() async {
    final access = await _readAccess();
    if (!mounted) return;
    _applyAccess(access);
    if (access != LibraryAccess.denied) await _scan();
  }

  // Do not leave a previously opened folder visible after access is revoked.
  void _applyAccess(LibraryAccess access) {
    final changed = access == LibraryAccess.denied && !canPop;
    setState(() {
      _access = access;
      if (access == LibraryAccess.denied) {
        _folderKey = null;
        _searching = false;
        _search.clear();
        _videos = const [];
        _folders = const [];
        _shown = const [];
        _shownIndex = null;
        _sortedCache = null;
        _loaded = false;
        _error = null;
      }
    });
    if (changed) {
      FocusManager.instance.primaryFocus?.unfocus();
      widget.onNavigationChanged();
    }
  }

  /// Set when a scan is asked for while one runs (a folder added, the library
  /// rebuilt, access granted, a file deleted): the running scan's result may
  /// be out of date, so it scans again before showing anything.
  bool _rescanQueued = false;

  Future<void> _scan() async {
    if (!mounted) return;
    if (_scanning) {
      _rescanQueued = true;
      return;
    }
    setState(() {
      _scanning = true;
      _error = null;
    });
    var folderClosed = false;
    try {
      List<VideoItem> videos;
      do {
        _rescanQueued = false;
        videos = await widget.source.scan();
        if (!mounted || _access == LibraryAccess.denied) return;
      } while (_rescanQueued);
      _thumbs.retryMissing();
      final source = widget.source;
      _cache?.save(videos, source is DesktopMediaSource ? source.index : const {});
      setState(() {
        _videos = videos;
        _regroup();
        _loaded = true;
        if (_folderKey != null && _findFolder(_folderKey!) == null) {
          _folderKey = null;
          folderClosed = true;
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Could not read the video library ($e). Pull down to try again.';
          _loaded = true;
        });
      }
    } finally {
      _lastScan = DateTime.now();
      if (mounted) setState(() => _scanning = false);
    }
    if (folderClosed) widget.onNavigationChanged();
  }

  VideoFolder? _findFolder(String key) {
    for (final f in _folders) {
      if (f.key == key) return f;
    }
    return null;
  }

  // ------------------------------------------------------------- navigation
  void _openFolder(VideoFolder folder) {
    setState(() => _folderKey = folder.key);
    widget.onNavigationChanged();
  }

  void _openSearch() {
    setState(() => _searching = true);
    widget.onNavigationChanged();
  }

  void _closeSearch() {
    _search.clear();
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _searching = false);
    widget.onNavigationChanged();
  }

  void _setFolderSort(FolderSort sort) {
    setState(() => _folderSort = sort);
    _prefs?.setString('library.folderSort', sort.name);
  }

  void _setVideoSort(VideoSort sort) {
    setState(() => _videoSort = sort);
    _prefs?.setString('library.videoSort', sort.name);
  }

  void _toggleGrid() {
    setState(() => _grid = !_grid);
    _prefs?.setBool('library.grid', _grid);
  }

  List<VideoItem> _sortedVideos(VideoFolder folder) {
    final key = (folder.key, _videoSort, _videos);
    final cached = _sortedCache;
    if (cached != null && _sortedCacheKey == key) return cached;
    final sorted = sortVideos(folder.videos, _videoSort);
    _sortedCache = sorted;
    _sortedCacheKey = key;
    return sorted;
  }

  /// Plays [item] inside its folder, so Next continues with the folder.
  void _playInFolder(VideoItem item) {
    final folder = _findFolder(item.folderKey);
    if (folder == null) {
      widget.onPlay([item], 0, false);
      return;
    }
    final list = _sortedVideos(folder);
    final index = list.indexWhere((v) => v.uri == item.uri);
    widget.onPlay(list, index < 0 ? 0 : index, false);
  }

  // ---------------------------------------------------------- saved state
  int _resumeSeconds(VideoItem v) {
    try {
      return _prefs?.getInt('resume:${v.uri}') ?? 0;
    } catch (_) {
      return 0;
    }
  }

  int _playedAt(VideoItem v) {
    try {
      return _prefs?.getInt('played:${v.uri}') ?? 0;
    } catch (_) {
      return 0;
    }
  }

  /// 0–1, or null when there is nothing to resume.
  double? _progress(VideoItem v) {
    final seconds = _resumeSeconds(v);
    if (seconds <= 0 || v.durationMs <= 0) return null;
    return (seconds * 1000 / v.durationMs).clamp(0.02, 1.0).toDouble();
  }

  /// Whether [v] belongs in Continue watching: playback would resume it.
  /// Without a known duration, any saved position still counts.
  bool _canContinue(VideoItem v) {
    final seconds = _resumeSeconds(v);
    if (seconds <= 0) return false;
    if (v.durationMs <= 0) return true;
    return shouldResume(seconds, v.durationMs ~/ 1000);
  }

  List<VideoItem> _continueWatching() {
    if (_prefs == null) return const [];
    // Walk the saved resume positions (a few hundred at most) rather than
    // looking up every item of a library that can hold thousands.
    final index = _shownIndex ??= {for (var i = 0; i < _shown.length; i++) _shown[i].uri: i};
    final started = <(VideoItem, int, int)>[];
    for (final key in _prefs!.getKeys()) {
      if (!key.startsWith('resume:')) continue;
      final at = index[key.substring(7)];
      if (at == null) continue;
      final v = _shown[at];
      if (_canContinue(v)) started.add((v, _playedAt(v), at));
    }
    started.sort((a, b) => a.$2 != b.$2 ? b.$2.compareTo(a.$2) : a.$3.compareTo(b.$3));
    return [for (final entry in started.take(12)) entry.$1];
  }

  // ------------------------------------------------------------------ build
  @override
  Widget build(BuildContext context) {
    final key = _folderKey;
    final folder = key == null ? null : _findFolder(key);
    final playlist = _playlistId == null ? null : _store.playlists.where((p) => p.id == _playlistId).firstOrNull;
    final Widget page = playlist != null
        ? KeyedSubtree(key: ValueKey<String>('playlist:${playlist.id}'), child: _playlistPage(context, playlist))
        : folder == null
            ? KeyedSubtree(key: const ValueKey<String>('home'), child: _homePage(context))
            : KeyedSubtree(key: ValueKey<String>('folder:${folder.key}'), child: _folderPage(context, folder));
    // A Material (not a plain coloured box) so row ripples show on top of it.
    return Material(
      color: LibraryPalette.black,
      child: Stack(children: [
        // A faint warm glow behind the header; purely decorative.
        const Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: 420,
          child: IgnorePointer(child: DecoratedBox(decoration: BoxDecoration(gradient: FlexTheme.ambientGlow))),
        ),
        SafeArea(
        bottom: false,
        child: AnimatedSwitcher(
          duration: MediaQuery.of(context).disableAnimations ? Duration.zero : const Duration(milliseconds: 200),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          layoutBuilder: (current, previous) => Stack(
            fit: StackFit.expand,
            children: [...previous, if (current != null) current],
          ),
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(begin: const Offset(0.04, 0), end: Offset.zero).animate(animation),
              child: child,
            ),
          ),
          child: page,
        ),
      ),
      ]),
    );
  }

  Widget _constrained(Widget child) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1180), child: child),
      );

  Widget _bottomGap(BuildContext context) =>
      SliverToBoxAdapter(child: SizedBox(height: MediaQuery.paddingOf(context).bottom + 28));

  Widget _fill(Widget child) => SliverFillRemaining(hasScrollBody: false, child: child);

  // ------------------------------------------------------------- home page
  Widget _homePage(BuildContext context) {
    final slivers = <Widget>[
      SliverToBoxAdapter(child: _searching ? _searchHeader() : _homeHeader()),
      ..._homeBody(context),
      _bottomGap(context),
    ];
    return _constrained(
      RefreshIndicator(
        color: LibraryPalette.accent,
        onRefresh: _refresh,
        child: CustomScrollView(
          key: const PageStorageKey<String>('library-home'),
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: slivers,
        ),
      ),
    );
  }

  Widget _homeHeader() {
    final ready = _loaded && _access != null && _access != LibraryAccess.denied;
    final String summary;
    if (!ready) {
      summary = '';
    } else if (_shown.isEmpty) {
      summary = _music ? 'No music yet' : 'No videos yet';
    } else {
      summary = '${_count(_shown.length, _noun)} in ${_count(_folders.length, 'folder')}';
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 8, 6),
      child: Row(
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(13),
              boxShadow: const [BoxShadow(color: Color(0x55FF7A3D), blurRadius: 22, offset: Offset(0, 6))],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(13),
              child: Image.asset('assets/icon/flexplayer.png', width: 44, height: 44),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'FlexPlayer',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.8,
                    color: LibraryPalette.text,
                    height: 1.1,
                  ),
                ),
                if (summary.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(summary, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: LibraryPalette.textMid)),
                  ),
              ],
            ),
          ),
          if (ready)
            _scanning
                ? const Padding(
                    padding: EdgeInsets.all(14),
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2.2, color: LibraryPalette.accent),
                    ),
                  )
                : IconButton(tooltip: 'Refresh library', icon: const Icon(Icons.refresh_rounded), onPressed: _refresh),
          _moreMenu(),
        ],
      ),
    );
  }

  /// A search field look-alike that opens the real search.
  Widget _searchBar() => Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
        child: Tooltip(
          message: _music ? 'Search music' : 'Search videos',
          excludeFromSemantics: true,
          child: Semantics(
            button: true,
            label: _music ? 'Search music' : 'Search videos',
            excludeSemantics: true,
            child: Material(
              color: LibraryPalette.raised,
              shape: const StadiumBorder(side: BorderSide(color: LibraryPalette.line)),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: _openSearch,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
                  child: Row(children: [
                    const Icon(Icons.search_rounded, color: LibraryPalette.textLow, size: 22),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Search ${_count(_shown.length, _noun)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 15, color: LibraryPalette.textLow),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
          ),
        ),
      );

  Widget _moreMenu() => PopupMenuButton<String>(
        tooltip: 'More options',
        icon: const Icon(Icons.more_vert),
        color: LibraryPalette.raisedHigh,
        onSelected: (value) {
          switch (value) {
            case 'files':
              widget.onOpenFiles();
            case 'stream':
              widget.onOpenStream();
            case 'refresh':
              _refresh();
            case 'subtitles':
              widget.onOnlineSubtitles();
            case 'network':
              widget.onOpenNetwork?.call();
            case 'settings':
              widget.onOpenSettings?.call();
          }
        },
        itemBuilder: (context) => [
          if (widget.onOpenNetwork != null)
            PopupMenuItem(value: 'network', child: _menuLabel(Icons.lan_outlined, 'Network media servers')),
          PopupMenuItem(value: 'files', child: _menuLabel(Icons.folder_open_rounded, _desktop ? 'Open files or folder' : 'Open files')),
          PopupMenuItem(value: 'stream', child: _menuLabel(Icons.link_rounded, 'Open network stream')),
          PopupMenuItem(value: 'refresh', child: _menuLabel(Icons.refresh_rounded, 'Refresh library')),
          PopupMenuItem(value: 'subtitles', child: _menuLabel(Icons.subtitles_outlined, 'Online subtitles')),
          if (widget.onOpenSettings != null)
            PopupMenuItem(value: 'settings', child: _menuLabel(Icons.settings_outlined, 'Settings')),
        ],
      );

  Widget _menuLabel(IconData icon, String label) => Row(children: [
        Icon(icon, size: 20, color: LibraryPalette.textMid),
        const SizedBox(width: 12),
        Flexible(child: Text(label)),
      ]);

  /// Primary actions remain visible instead of being hidden in an overflow menu.
  Widget _quickActions() => Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 6),
        child: LayoutBuilder(builder: (context, box) {
          final wide = box.maxWidth >= 640 && MediaQuery.textScalerOf(context).scale(16) <= 22;
          final tiles = <Widget>[
            _actionTile(
              key: const ValueKey('library-open-files'),
              icon: Icons.folder_open_rounded,
              color: LibraryPalette.accent,
              label: 'Open files',
              detail: _desktop ? 'Files or a whole folder' : 'Pick from this device',
              wide: wide,
              onTap: widget.onOpenFiles,
            ),
            _actionTile(
              key: const ValueKey('library-open-stream'),
              icon: Icons.link_rounded,
              color: FlexTheme.info,
              label: 'Network stream',
              detail: 'Play from a web address',
              wide: wide,
              onTap: widget.onOpenStream,
            ),
            if (widget.onOpenNetwork != null)
              _actionTile(
                icon: Icons.lan_outlined,
                color: const Color(0xFFB596FF),
                label: 'Media servers',
                detail: 'DLNA on your network',
                wide: wide,
                onTap: widget.onOpenNetwork!,
              ),
          ];
          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < tiles.length; i++) ...[
                  if (i > 0) const SizedBox(width: 10),
                  Expanded(child: tiles[i]),
                ],
              ],
            ),
          );
        }),
      );

  Widget _actionTile({
    Key? key,
    required IconData icon,
    required Color color,
    required String label,
    required String detail,
    required bool wide,
    required VoidCallback onTap,
  }) {
    final title = Text(
      label,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: LibraryPalette.text, height: 1.2),
    );
    return Material(
      key: key,
      color: LibraryPalette.raised,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: LibraryPalette.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: wide ? const EdgeInsets.all(14) : const EdgeInsets.fromLTRB(12, 12, 10, 12),
          child: wide
              ? Row(children: [
                  IconBadge(icon, color: color, size: 44),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        title,
                        const SizedBox(height: 2),
                        Text(detail,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12.5, color: LibraryPalette.textLow)),
                      ],
                    ),
                  ),
                ])
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [IconBadge(icon, color: color, size: 36), const SizedBox(height: 10), title],
                ),
        ),
      ),
    );
  }

  Widget _searchHeader() => Padding(
        padding: const EdgeInsets.fromLTRB(8, 14, 16, 8),
        child: Row(
          children: [
            IconButton(tooltip: 'Close search', icon: const Icon(Icons.arrow_back), onPressed: _closeSearch),
            Expanded(
              child: TextField(
                controller: _search,
                autofocus: true,
                textInputAction: TextInputAction.search,
                onChanged: (_) => setState(() {}),
                style: const TextStyle(fontSize: 17, color: LibraryPalette.text),
                cursorColor: LibraryPalette.accent,
                decoration: InputDecoration(
                  hintText: 'Search ${_count(_shown.length, _noun)}',
                  hintStyle: const TextStyle(color: LibraryPalette.textLow),
                  prefixIcon: const Icon(Icons.search_rounded),
                  filled: true,
                  fillColor: LibraryPalette.raisedHigh,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                ),
              ),
            ),
            if (_search.text.isNotEmpty)
              IconButton(
                tooltip: 'Clear search',
                icon: const Icon(Icons.close),
                onPressed: () {
                  _search.clear();
                  setState(() {});
                },
              ),
          ],
        ),
      );

  List<Widget> _homeBody(BuildContext context) {
    final access = _access;
    if (access == null) return [_fill(_loadingPanel('Checking access to your videos'))];
    if (access == LibraryAccess.denied) return [_fill(_permissionPanel())];
    if (!_loaded) return [_fill(_loadingPanel('Looking for videos'))];

    final out = <Widget>[];
    if (access == LibraryAccess.partial) out.add(SliverToBoxAdapter(child: _partialBanner()));
    final error = _error;
    if (error != null && _videos.isEmpty) {
      out.add(_fill(_panel(
        title: 'Library unavailable',
        body: 'The library could not be scanned. Try refreshing, or open a file directly.',
        icon: Icons.sync_problem_rounded,
        color: FlexTheme.danger,
        actions: [
          GradientButton(expand: true, onPressed: _refresh, icon: Icons.refresh_rounded, label: 'Try again'),
          ..._openActions(),
        ],
      )));
      return out;
    }
    if (error != null) out.add(SliverToBoxAdapter(child: _notice(Icons.error_outline, error)));

    if (_searching) {
      out.addAll(_searchResults());
      return out;
    }
    final showSwitch = _hasAudio || (Platform.isAndroid && !_audioAllowed);
    if (_shown.isEmpty) {
      if (showSwitch) out.add(SliverToBoxAdapter(child: _kindSwitch()));
      out.add(_fill(_music && !_audioAllowed ? _audioPanel() : _emptyPanel()));
      return out;
    }

    out.add(SliverToBoxAdapter(child: _searchBar()));
    out.add(SliverToBoxAdapter(child: _quickActions()));
    if (showSwitch) out.add(SliverToBoxAdapter(child: _kindSwitch()));
    final favorites = [
      for (final f in _store.favorites)
        if (f.isAudio == _music && !_hidden.contains(f.folderKey)) f,
    ];
    if (favorites.isNotEmpty) {
      out.add(SliverToBoxAdapter(child: _sectionTitle('Favorites')));
      out.add(SliverToBoxAdapter(child: _cardRow(context, favorites)));
    }
    final playlists = _store.playlists;
    if (playlists.isNotEmpty) {
      out.add(SliverToBoxAdapter(child: _sectionTitle('Playlists')));
      out.add(SliverList.builder(itemCount: playlists.length, itemBuilder: (context, i) => _playlistRow(playlists[i])));
    }
    final resume = _continueWatching();
    if (resume.isNotEmpty) {
      out.add(SliverToBoxAdapter(child: _sectionTitle('Continue watching')));
      out.add(SliverToBoxAdapter(child: _continueRow(context, resume)));
    }
    final folders = sortFolders(_folders, _folderSort);
    out.add(SliverToBoxAdapter(child: _sectionTitle('Folders', trailing: _folderSortButton())));
    final now = DateTime.now();
    out.add(SliverLayoutBuilder(builder: (context, constraints) {
      final scaler = MediaQuery.textScalerOf(context);
      if (constraints.crossAxisExtent < 700 || scaler.scale(16) > 22) {
        return SliverList.builder(itemCount: folders.length, itemBuilder: (context, i) => _folderRow(folders[i], now));
      }
      const gap = 14.0;
      final width = constraints.crossAxisExtent - 40;
      final columns = math.max(3, (width / 260).floor());
      final tile = (width - gap * (columns - 1)) / columns;
      final extent = tile * 9 / 16 + 12 + scaler.scale(15.5) * 1.35 + 3 + scaler.scale(12.5) * 1.4 + 14;
      return SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        sliver: SliverGrid.builder(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns, mainAxisSpacing: gap, crossAxisSpacing: gap, mainAxisExtent: extent),
          itemCount: folders.length,
          itemBuilder: (context, i) => _folderCard(folders[i], now),
        ),
      );
    }));
    return out;
  }

  List<Widget> _searchResults() {
    final query = _search.text.trim();
    if (query.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: _hint('Type part of a file or folder name.'),
        ),
      ];
    }
    final results = sortVideos(searchVideos(_shown, query), VideoSort.name);
    if (results.isEmpty) {
      return [SliverToBoxAdapter(child: _hint('No videos match "$query".'))];
    }
    final now = DateTime.now();
    return [
      SliverToBoxAdapter(child: _sectionTitle(_count(results.length, 'result'))),
      SliverList.builder(
        itemCount: results.length,
        itemBuilder: (context, i) => _videoRow(results, i, now, showFolder: true),
      ),
    ];
  }

  Widget _hint(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
        child: Text(text, style: const TextStyle(color: LibraryPalette.textMid, fontSize: 14.5)),
      );

  Widget _sectionTitle(String title, {Widget? trailing}) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 22, 12, 10),
        child: LayoutBuilder(builder: (context, constraints) {
          final heading = Text(title,
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, letterSpacing: -0.3, color: LibraryPalette.text));
          if (trailing != null && (constraints.maxWidth < 310 || MediaQuery.textScalerOf(context).scale(16) > 22)) {
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading, trailing]);
          }
          return Row(children: [Expanded(child: heading), if (trailing != null) trailing]);
        }),
      );

  Widget _sortLabel(String label) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, style: const TextStyle(fontSize: 13, color: LibraryPalette.textMid)),
            const Icon(Icons.arrow_drop_down, size: 20, color: LibraryPalette.textMid),
          ],
        ),
      );

  Widget _folderSortButton() => PopupMenuButton<FolderSort>(
        tooltip: 'Sort folders',
        initialValue: _folderSort,
        color: LibraryPalette.raisedHigh,
        onSelected: _setFolderSort,
        itemBuilder: (context) => [
          for (final s in FolderSort.values) PopupMenuItem(value: s, child: Text(folderSortLabel(s))),
        ],
        child: _sortLabel(folderSortLabel(_folderSort)),
      );

  Widget _videoSortButton() => PopupMenuButton<VideoSort>(
        tooltip: 'Sort videos',
        initialValue: _videoSort,
        color: LibraryPalette.raisedHigh,
        onSelected: _setVideoSort,
        itemBuilder: (context) => [
          for (final s in VideoSort.values) PopupMenuItem(value: s, child: Text(videoSortLabel(s))),
        ],
        child: _sortLabel(videoSortLabel(_videoSort)),
      );

  // ------------------------------------------------------ continue watching
  Widget _continueRow(BuildContext context, List<VideoItem> items) {
    final width = MediaQuery.sizeOf(context).width;
    final cardWidth = width >= 900 ? 300.0 : (width * 0.68).clamp(220.0, 280.0).toDouble();
    return SizedBox(
      height: cardWidth * 9 / 16,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: items.length,
        separatorBuilder: (context, i) => const SizedBox(width: 12),
        itemBuilder: (context, i) {
          final v = items[i];
          final seconds = _resumeSeconds(v);
          final String left;
          if (v.durationMs > 0) {
            final remaining = v.durationMs - seconds * 1000;
            left = remaining > 60000 ? '${formatTotalDuration(remaining)} left' : 'Almost done';
          } else {
            left = 'Resume at ${formatClock(seconds * 1000)}';
          }
          final progress = _progress(v);
          return SizedBox(
            width: cardWidth,
            child: Semantics(
              button: true,
              label: '${v.title}, $left',
              excludeSemantics: true,
              child: Material(
                color: LibraryPalette.raised,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => _playInFolder(v),
                  onLongPress: () => _showDetails(v, [v], 0),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      VideoThumb(item: v, loader: _thumbs),
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            stops: [0.35, 1],
                            colors: [Color(0x00000000), Color(0xE6000000)],
                          ),
                        ),
                      ),
                      Positioned(
                        left: 14,
                        right: 14,
                        bottom: 14,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    v.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.white),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    left,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 12.5, color: Color(0xCCFFFFFF)),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            Container(
                              width: 38,
                              height: 38,
                              decoration: const BoxDecoration(shape: BoxShape.circle, gradient: FlexTheme.accentGradient),
                              child: const Icon(Icons.play_arrow_rounded, color: LibraryPalette.black, size: 26),
                            ),
                          ],
                        ),
                      ),
                      if (progress != null)
                        Positioned(left: 0, right: 0, bottom: 0, height: 4, child: _ProgressLine(progress)),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  // ------------------------------------------------------------ folder rows
  int _freshCount(VideoFolder f, DateTime now) {
    var fresh = 0;
    for (final v in f.videos) {
      if (isNewVideo(v, now, played: _playedAt(v) > 0)) fresh++;
    }
    return fresh;
  }

  Widget _folderRow(VideoFolder f, DateTime now) {
    final fresh = _freshCount(f, now);
    final details = <String>[
      _count(f.videos.length, _noun),
      if (f.totalSize > 0) formatSize(f.totalSize),
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
      child: Material(
        color: LibraryPalette.raised,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: const BorderSide(color: LibraryPalette.line)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _openFolder(f),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
            child: Row(
              children: [
                FolderStack(folder: f, loader: _thumbs),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        f.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: LibraryPalette.text),
                      ),
                      const SizedBox(height: 3),
                      Text(details, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: LibraryPalette.textMid)),
                      const SizedBox(height: 2),
                      Text(
                        displayFolderPath(f.path, home: _home),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: LibraryPalette.textLow),
                      ),
                      if (fresh > 0) ...[
                        const SizedBox(height: 6),
                        _NewBadge(fresh),
                      ],
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, color: LibraryPalette.textLow),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Wide screens: a cover card per folder, led by its newest video.
  Widget _folderCard(VideoFolder f, DateTime now) {
    final fresh = _freshCount(f, now);
    final cover = f.newest(1);
    final details = <String>[
      _count(f.videos.length, _noun),
      if (f.totalSize > 0) formatSize(f.totalSize),
    ].join(' · ');
    return Material(
      color: LibraryPalette.raised,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: const BorderSide(color: LibraryPalette.line)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openFolder(f),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 16 / 9,
              child: Stack(fit: StackFit.expand, children: [
                if (cover.isNotEmpty) VideoThumb(item: cover.first, loader: _thumbs) else const ColoredBox(color: LibraryPalette.raisedHigh),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: [0.55, 1],
                      colors: [Color(0x00000000), Color(0x99000000)],
                    ),
                  ),
                ),
                Positioned(
                  right: 10,
                  bottom: 10,
                  child: _Pill(
                    text: '${f.videos.length}',
                    color: const Color(0xCC000000),
                    textColor: Colors.white,
                    icon: _music ? Icons.music_note_rounded : Icons.video_library_rounded,
                  ),
                ),
                if (fresh > 0) Positioned(left: 10, top: 10, child: _NewBadge(fresh)),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
              child: Text(
                f.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: LibraryPalette.text),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 3, 14, 12),
              child: Text(details, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: LibraryPalette.textMid)),
            ),
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------------------ folder page
  Widget _folderPage(BuildContext context, VideoFolder folder) {
    final videos = _sortedVideos(folder);
    final now = DateTime.now();
    final stats = <String>[
      _count(videos.length, _noun),
      if (folder.totalSize > 0) formatSize(folder.totalSize),
      if (folder.totalDurationMs > 0) formatTotalDuration(folder.totalDurationMs),
    ].join(', ');
    final header = _Backdrop(
      child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
          child: Row(
            children: [
              IconButton(tooltip: 'All folders', icon: const Icon(Icons.arrow_back_rounded), onPressed: handleBack),
              const Spacer(),
              IconButton(
                tooltip: _grid ? 'Show as list' : 'Show as grid',
                icon: Icon(_grid ? Icons.view_list_outlined : Icons.grid_view_outlined),
                onPressed: _toggleGrid,
              ),
              PopupMenuButton<String>(
                tooltip: 'Folder options',
                color: LibraryPalette.raisedHigh,
                onSelected: (value) async {
                  if (value == 'playlist') {
                    final message = await addToPlaylistDialog(context, _store, videos);
                    if (message != null && mounted) {
                      setState(() {});
                      _say(message);
                    }
                  } else if (value == 'hide') {
                    await _store.hideFolder(folder.key, displayFolderPath(folder.path, home: _home));
                    if (!mounted) return;
                    setState(() {
                      _hidden = _store.hiddenFolders.keys.toSet();
                      _folderKey = null;
                      _regroup();
                    });
                    widget.onNavigationChanged();
                    _say('"${folder.name}" is hidden. Show it again in Settings.');
                  }
                },
                itemBuilder: (context) => [
                  PopupMenuItem(value: 'playlist', child: _menuLabel(Icons.playlist_add_rounded, 'Add all to a playlist')),
                  PopupMenuItem(value: 'hide', child: _menuLabel(Icons.visibility_off_outlined, 'Hide this folder')),
                ],
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
          child: Text(
            folder.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 30,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.8,
              color: LibraryPalette.text,
              height: 1.1,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
          child: Text(
            displayFolderPath(folder.path, home: _home),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12.5, color: LibraryPalette.textLow),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
          child: Text(stats, style: const TextStyle(fontSize: 13.5, color: LibraryPalette.textMid, fontWeight: FontWeight.w500)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 12, 10),
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              GradientButton(
                onPressed: videos.isEmpty ? null : () => widget.onPlay(videos, 0, false),
                icon: Icons.play_arrow_rounded,
                label: 'Play all',
              ),
              if (videos.length > 1)
                OutlinedButton.icon(
                  onPressed: () => widget.onPlay(List<VideoItem>.of(videos)..shuffle(), 0, false),
                  icon: const Icon(Icons.shuffle_rounded, size: 20),
                  label: const Text('Shuffle'),
                ),
              _videoSortButton(),
            ],
          ),
        ),
      ],
    ),
    );
    return _constrained(
      RefreshIndicator(
        color: LibraryPalette.accent,
        onRefresh: _refresh,
        child: CustomScrollView(
          key: PageStorageKey<String>('folder:${folder.key}'),
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(child: header),
            if (_grid)
              _videoGrid(videos, now)
            else
              SliverList.builder(
                itemCount: videos.length,
                itemBuilder: (context, i) => _videoRow(videos, i, now),
              ),
            _bottomGap(context),
          ],
        ),
      ),
    );
  }

  Widget _videoRow(List<VideoItem> list, int index, DateTime now, {bool showFolder = false}) {
    final v = list[index];
    final fresh = isNewVideo(v, now, played: _playedAt(v) > 0);
    return InkWell(
      onTap: () => widget.onPlay(list, index, false),
      onLongPress: () => _showDetails(v, list, index),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 7, 4, 7),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: (MediaQuery.sizeOf(context).width * 0.30).clamp(74.0, 144.0).toDouble(),
              child: _thumbnail(v, radius: 12, progress: _progress(v)),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text.rich(
                      TextSpan(children: [
                        if (fresh)
                          const WidgetSpan(
                            alignment: PlaceholderAlignment.middle,
                            child: Padding(padding: EdgeInsets.only(right: 6), child: _Dot()),
                          ),
                        TextSpan(text: v.title),
                      ]),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: LibraryPalette.text,
                        height: 1.25,
                      ),
                    ),
                    const SizedBox(height: 6),
                    _metaLine(v, now, showFolder: showFolder),
                  ],
                ),
              ),
            ),
            IconButton(
              tooltip: 'Details',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.more_vert_rounded, size: 20, color: LibraryPalette.textLow),
              onPressed: () => _showDetails(v, list, index),
            ),
          ],
        ),
      ),
    );
  }

  Widget _metaLine(VideoItem v, DateTime now, {bool showFolder = false}) {
    const style = TextStyle(fontSize: 12.5, color: LibraryPalette.textMid);
    final quality = qualityLabel(v.width, v.height);
    final size = formatSize(v.size);
    final date = relativeDate(v.modified, now);
    return Wrap(
      spacing: 10,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (quality != null) _QualityTag(quality),
        if (showFolder) Text(v.folderName, style: style, maxLines: 1, overflow: TextOverflow.ellipsis),
        if (size.isNotEmpty) Text(size, style: style),
        if (date.isNotEmpty) Text(date, style: style),
      ],
    );
  }

  Widget _videoGrid(List<VideoItem> videos, DateTime now) => SliverPadding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
        sliver: SliverLayoutBuilder(
          builder: (context, constraints) {
            const gap = 12.0;
            final width = constraints.crossAxisExtent;
            final columns = width < 280 ? 1 : math.max(2, (width / 220).floor());
            final tileWidth = (width - gap * (columns - 1)) / columns;
            final scaler = MediaQuery.textScalerOf(context);
            final extent = tileWidth * 9 / 16 + 8 + scaler.scale(13.5) * 1.45 * 2 + 4 + scaler.scale(12) * 1.5 + 8;
            return SliverGrid.builder(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                crossAxisSpacing: gap,
                mainAxisSpacing: 14,
                mainAxisExtent: extent,
              ),
              itemCount: videos.length,
              itemBuilder: (context, i) => _videoTile(videos, i, now),
            );
          },
        ),
      );

  Widget _videoTile(List<VideoItem> list, int index, DateTime now) {
    final v = list[index];
    final fresh = isNewVideo(v, now, played: _playedAt(v) > 0);
    final meta = <String>[
      if (qualityLabel(v.width, v.height) != null) qualityLabel(v.width, v.height)!,
      if (v.size > 0) formatSize(v.size),
    ].join(', ');
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => widget.onPlay(list, index, false),
      onLongPress: () => _showDetails(v, list, index),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Stack(
            children: [
              _thumbnail(v, radius: 14, progress: _progress(v)),
              Positioned(
                top: 4,
                right: 4,
                child: IconButton(
                  tooltip: 'Details for ${v.title}',
                  onPressed: () => _showDetails(v, list, index),
                  style: IconButton.styleFrom(backgroundColor: const Color(0xB30B0C10), foregroundColor: Colors.white),
                  icon: const Icon(Icons.more_horiz_rounded, size: 19),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text.rich(
            TextSpan(children: [
              if (fresh)
                const WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: Padding(padding: EdgeInsets.only(right: 5), child: _Dot()),
                ),
              TextSpan(text: v.title),
            ]),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: LibraryPalette.text),
          ),
          const SizedBox(height: 4),
          Text(
            meta,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, color: LibraryPalette.textMid),
          ),
        ],
      ),
    );
  }

  /// A 16:9 thumbnail with the length in the corner and a progress line.
  Widget _thumbnail(VideoItem v, {double radius = 8, double? progress, bool showDuration = true}) {
    final clock = formatClock(v.durationMs);
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Stack(
          fit: StackFit.expand,
          children: [
            VideoThumb(item: v, loader: _thumbs),
            if (showDuration && clock.isNotEmpty)
              Positioned(
                right: 5,
                bottom: progress == null ? 5.0 : 8.0,
                child: _Pill(text: clock, color: const Color(0xB3000000), textColor: Colors.white),
              ),
            if (progress != null) Positioned(left: 0, right: 0, bottom: 0, height: 3.5, child: _ProgressLine(progress)),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- details
  void _showDetails(VideoItem v, List<VideoItem> list, int index) {
    final resume = _resumeSeconds(v);
    final rows = <(String, String)>[
      ('Folder', displayFolderPath(v.folderPath, home: _home)),
      if (v.durationMs > 0) ('Length', formatClock(v.durationMs)),
      if (v.width > 0 && v.height > 0) ('Resolution', '${v.width} × ${v.height}'),
      if (v.size > 0) ('Size', formatSize(v.size)),
      if (v.modified > 0) ('Modified', relativeDate(v.modified, DateTime.now())),
      if (resume > 0) ('Watched up to', formatClock(resume * 1000)),
    ];
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 600),
      builder: (sheet) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 120, child: _thumbnail(v, radius: 12, progress: _progress(v))),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    v.name,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: LibraryPalette.text, height: 1.3),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            for (final (label, value) in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 116,
                      child: Text(label, style: const TextStyle(fontSize: 13.5, color: LibraryPalette.textLow)),
                    ),
                    Expanded(
                      child: Text(value, style: const TextStyle(fontSize: 13.5, color: LibraryPalette.text)),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                GradientButton(
                  onPressed: () {
                    Navigator.of(sheet).pop();
                    widget.onPlay(list, index, false);
                  },
                  icon: Icons.play_arrow_rounded,
                  label: resume > 0 ? 'Resume' : 'Play',
                ),
                if (resume > 0)
                  OutlinedButton.icon(
                    onPressed: () {
                      Navigator.of(sheet).pop();
                      widget.onPlay(list, index, true);
                    },
                    icon: const Icon(Icons.replay_rounded),
                    label: const Text('Play from start'),
                  ),
                OutlinedButton.icon(
                  onPressed: () async {
                    final now = await _store.toggleFavorite(v);
                    if (!mounted) return;
                    if (sheet.mounted) Navigator.of(sheet).pop();
                    setState(() {});
                    _say(now ? 'Added to favorites' : 'Removed from favorites');
                  },
                  icon: Icon(_store.isFavorite(v.uri) ? Icons.star_rounded : Icons.star_outline_rounded),
                  label: Text(_store.isFavorite(v.uri) ? 'Favorite' : 'Add to favorites'),
                ),
                OutlinedButton.icon(
                  onPressed: () async {
                    Navigator.of(sheet).pop();
                    final message = await addToPlaylistDialog(context, _store, [v]);
                    if (message != null && mounted) {
                      setState(() {});
                      _say(message);
                    }
                  },
                  icon: const Icon(Icons.playlist_add_rounded),
                  label: const Text('Add to playlist'),
                ),
                if (widget.source.canDelete && (v.contentUri != null || widget.source is DesktopMediaSource))
                  OutlinedButton.icon(
                    onPressed: () {
                      Navigator.of(sheet).pop();
                      _delete(v);
                    },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: FlexTheme.danger,
                      side: BorderSide(color: FlexTheme.danger.withValues(alpha: 0.45)),
                    ),
                    icon: const Icon(Icons.delete_outline_rounded),
                    label: const Text('Delete'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Deletes [v] from the device after asking, then drops it from the
  /// library, favorites, playlists and watch history.
  Future<void> _delete(VideoItem v) async {
    final sure = await showDialog<bool>(
          context: context,
          builder: (d) => AlertDialog(
            backgroundColor: FlexTheme.elevated,
            title: Text(v.isAudio ? 'Delete this file?' : 'Delete this video?'),
            content: Text(Platform.isAndroid
                ? '"${v.name}" will be removed from your device. This can\'t be undone.'
                : '"${v.name}" will be moved to the ${Platform.isWindows ? 'Recycle Bin' : 'Trash'}.'),
            actions: [
              TextButton(onPressed: () => Navigator.of(d).pop(false), child: const Text('Cancel')),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: FlexTheme.danger, foregroundColor: Colors.black),
                onPressed: () => Navigator.of(d).pop(true),
                child: const Text('Delete'),
              ),
            ],
          ),
        ) ??
        false;
    if (!sure || !mounted) return;
    List<VideoItem> gone;
    try {
      gone = await widget.source.delete([v]);
    } catch (_) {
      if (mounted) _say('Couldn\'t delete "${v.name}"');
      return;
    }
    if (!mounted) return;
    if (gone.isEmpty) {
      _say('"${v.name}" was not deleted');
      return;
    }
    final uris = {for (final g in gone) g.uri};
    // A scan already running may have read the folder before the delete.
    if (_scanning) _rescanQueued = true;
    await _store.forgetItems(gone);
    if (!mounted) return;
    var folderClosed = false;
    setState(() {
      _videos = [for (final x in _videos) if (!uris.contains(x.uri)) x];
      _regroup();
      if (_folderKey != null && _findFolder(_folderKey!) == null) {
        _folderKey = null;
        folderClosed = true;
      }
    });
    final source = widget.source;
    _cache?.save(_videos, source is DesktopMediaSource ? source.index : const {});
    _say(folderClosed ? 'Deleted "${v.name}". That folder is now empty.' : 'Deleted "${v.name}"');
  }

  // ----------------------------------------------------- states and notices
  /// Placeholder rows shaped like the library, so the page does not jump.
  Widget _loadingPanel(String text) => Semantics(
        label: text,
        liveRegion: true,
        child: ExcludeSemantics(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SkeletonBox(height: 50, radius: 100),
                const SizedBox(height: 14),
                const Row(children: [
                  Expanded(child: SkeletonBox(height: 92, radius: 18)),
                  SizedBox(width: 10),
                  Expanded(child: SkeletonBox(height: 92, radius: 18)),
                  SizedBox(width: 10),
                  Expanded(child: SkeletonBox(height: 92, radius: 18)),
                ]),
                const SizedBox(height: 28),
                const SkeletonBox(width: 140, height: 18, radius: 6),
                const SizedBox(height: 14),
                for (var i = 0; i < 4; i++)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 10),
                    child: SkeletonBox(height: 96, radius: 18),
                  ),
                const SizedBox(height: 6),
                Center(child: Text(text, style: const TextStyle(color: LibraryPalette.textLow, fontSize: 13))),
              ],
            ),
          ),
        ),
      );

  Widget _panel({
    required String title,
    required String body,
    required List<Widget> actions,
    IconData icon = Icons.video_library_rounded,
    Color color = LibraryPalette.accent,
  }) =>
      StatePanel(icon: icon, title: title, body: body, actions: actions, iconColor: color);

  /// [primary] when opening a file is the main way forward on that page.
  List<Widget> _openActions({bool primary = false}) => [
        if (primary)
          GradientButton(
            expand: true,
            onPressed: widget.onOpenFiles,
            icon: Icons.folder_open_rounded,
            label: _desktop ? 'Open files or folder' : 'Open files',
          )
        else
          OutlinedButton.icon(
            onPressed: widget.onOpenFiles,
            icon: const Icon(Icons.folder_open_rounded),
            label: Text(_desktop ? 'Open files or folder' : 'Open files'),
          ),
        OutlinedButton.icon(
          onPressed: widget.onOpenStream,
          icon: const Icon(Icons.link_rounded),
          label: const Text('Open network stream'),
        ),
      ];

  Widget _permissionPanel() => _panel(
        title: 'Show the videos on this device',
        body: _deniedAfterAsk
            ? 'Access was turned down. Allow "Photos and videos" for FlexPlayer to list your videos by folder. '
                'You can still open single files without it.'
            : 'Allow access so FlexPlayer can list your videos by folder. '
                'You can still open single files without it.',
        icon: Icons.video_library_rounded,
        actions: [
          GradientButton(expand: true, onPressed: _allowAccess, icon: Icons.lock_open_rounded, label: 'Allow access'),
          if (_deniedAfterAsk)
            OutlinedButton.icon(
              onPressed: () => widget.source.openSettings(),
              icon: const Icon(Icons.settings_outlined),
              label: const Text('Open settings'),
            ),
          ..._openActions(),
        ],
      );

  Widget _audioPanel() => _panel(
        title: 'Allow access to music',
        body: 'FlexPlayer needs permission to list the music and other audio on this device.',
        icon: Icons.library_music_rounded,
        color: const Color(0xFFB596FF),
        actions: [GradientButton(expand: true, onPressed: _allowAudio, icon: Icons.music_note_rounded, label: 'Allow')],
      );

  Widget _kindSwitch() => Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 6),
        child: Align(
          alignment: Alignment.centerLeft,
          child: SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: false, icon: Icon(Icons.movie_outlined), label: Text('Videos')),
              ButtonSegment(value: true, icon: Icon(Icons.music_note_outlined), label: Text('Music')),
            ],
            selected: {_music},
            onSelectionChanged: (selection) => _setMusic(selection.first),
          ),
        ),
      );

  /// Favorites as a row of cards; plays them as a playlist.
  Widget _cardRow(BuildContext context, List<VideoItem> items) {
    const cardWidth = 176.0;
    final scaler = MediaQuery.textScalerOf(context);
    final height = cardWidth * 9 / 16 + 10 + scaler.scale(14) * 1.4 + 3 + scaler.scale(12.5) * 1.4 + 6;
    return SizedBox(
      height: height,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: items.length,
        separatorBuilder: (context, i) => const SizedBox(width: 12),
        itemBuilder: (context, i) {
          final v = items[i];
          return SizedBox(
            width: cardWidth,
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => widget.onPlay(items, i, false),
              onLongPress: () => _showDetails(v, items, i),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _thumbnail(v, radius: 10, progress: _progress(v)),
                const SizedBox(height: 10),
                Text(v.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: LibraryPalette.text)),
                const SizedBox(height: 3),
                Text(v.folderName.isEmpty ? (Uri.tryParse(v.uri)?.host ?? '') : v.folderName,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: LibraryPalette.textMid)),
              ]),
            ),
          );
        },
      ),
    );
  }

  Widget _playlistRow(SavedPlaylist p) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
        child: Material(
          color: LibraryPalette.raised,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: const BorderSide(color: LibraryPalette.line)),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            leading: const IconBadge(Icons.playlist_play_rounded, size: 42),
            title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(_count(p.items.length, 'item')),
            trailing: const Icon(Icons.chevron_right_rounded, color: LibraryPalette.textLow),
            onTap: () {
              setState(() => _playlistId = p.id);
              widget.onNavigationChanged();
            },
          ),
        ),
      );

  Widget _playlistPage(BuildContext context, SavedPlaylist p) {
    return _constrained(CustomScrollView(
      key: PageStorageKey<String>('playlist:${p.id}'),
      slivers: [
        SliverToBoxAdapter(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
              child: Row(children: [
                IconButton(tooltip: 'Back', icon: const Icon(Icons.arrow_back_rounded), onPressed: handleBack),
                const Spacer(),
                IconButton(
                  tooltip: 'Rename playlist',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () async {
                    final name = await askText(context, title: 'Rename playlist', label: 'Name', initial: p.name);
                    if (name == null) return;
                    await _store.renamePlaylist(p.id, name);
                    if (mounted) setState(() {});
                  },
                ),
                IconButton(
                  tooltip: 'Delete playlist',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    final yes = await showDialog<bool>(
                      context: context,
                      builder: (d) => AlertDialog(
                        backgroundColor: LibraryPalette.raisedHigh,
                        title: Text('Delete "${p.name}"?'),
                        content: const Text('The playlist is removed. The files themselves stay where they are.'),
                        actions: [
                          TextButton(onPressed: () => Navigator.of(d).pop(false), child: const Text('Cancel')),
                          FilledButton(onPressed: () => Navigator.of(d).pop(true), child: const Text('Delete')),
                        ],
                      ),
                    );
                    if (yes != true) return;
                    await _store.deletePlaylist(p.id);
                    if (!mounted) return;
                    setState(() => _playlistId = null);
                    widget.onNavigationChanged();
                  },
                ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
              child: Text(p.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800, letterSpacing: -0.8, color: LibraryPalette.text)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
              child: Text(_count(p.items.length, 'item'), style: const TextStyle(fontSize: 13.5, color: LibraryPalette.textMid)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
              child: Wrap(spacing: 10, runSpacing: 10, children: [
                GradientButton(
                  onPressed: p.items.isEmpty ? null : () => widget.onPlay(p.items, 0, false),
                  icon: Icons.play_arrow_rounded,
                  label: 'Play all',
                ),
                if (p.items.length > 1)
                  OutlinedButton.icon(
                    onPressed: () => widget.onPlay(List<VideoItem>.of(p.items)..shuffle(), 0, false),
                    icon: const Icon(Icons.shuffle_rounded, size: 20),
                    label: const Text('Shuffle'),
                  ),
              ]),
            ),
          ]),
        ),
        if (p.items.isEmpty) SliverToBoxAdapter(child: _hint('Add videos or music from their details (the More button next to each one).')),
        SliverList.builder(
          itemCount: p.items.length,
          itemBuilder: (context, i) {
            final v = p.items[i];
            return ListTile(
              contentPadding: const EdgeInsets.fromLTRB(20, 2, 8, 2),
              leading: SizedBox(width: 96, child: _thumbnail(v, radius: 10, progress: _progress(v))),
              title: Text(v.title, maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                v.folderName.isNotEmpty ? v.folderName : (Uri.tryParse(v.uri)?.host ?? ''),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: LibraryPalette.textMid),
              ),
              onTap: () => widget.onPlay(p.items, i, false),
              trailing: IconButton(
                tooltip: 'Remove from playlist',
                icon: const Icon(Icons.close_rounded, color: LibraryPalette.textLow),
                onPressed: () async {
                  await _store.removeFromPlaylist(p.id, i, uri: v.uri);
                  if (mounted) setState(() {});
                },
              ),
            );
          },
        ),
        _bottomGap(context),
      ],
    ));
  }

  Widget _emptyPanel() {
    if (_music) {
      return _panel(
        icon: Icons.library_music_rounded,
        color: const Color(0xFFB596FF),
        title: 'No music found',
        body: _desktop
            ? 'FlexPlayer looks for music in your Music, Downloads and Desktop folders, and in folders you add in Settings.'
            : 'Music and other audio on this device will show up here, grouped by folder.',
        actions: _openActions(primary: true),
      );
    }
    final roots = widget.source.roots.map((r) => displayFolderPath(r, home: _home)).join(', ');
    return _panel(
      icon: Icons.movie_filter_rounded,
      title: 'No videos found',
      body: _desktop
          ? (roots.isEmpty
              ? 'Drop videos on this window or open them.'
              : 'FlexPlayer looks in $roots. Drop videos on this window or open them.')
          : 'Videos you record or download will show up here, grouped by folder.',
      actions: _openActions(primary: true),
    );
  }

  Widget _partialBanner() => _notice(
        Icons.info_outline,
        'Showing only the videos you picked.',
        action: TextButton(onPressed: _allowAccess, child: const Text('Choose more')),
      );

  Widget _notice(IconData icon, String text, {Widget? action}) => Container(
        margin: const EdgeInsets.fromLTRB(20, 8, 20, 6),
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
        decoration: BoxDecoration(
          color: const Color(0x14FFA33B),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0x33FFA33B)),
        ),
        child: Row(
          children: [
            IconBadge(icon, size: 34),
            const SizedBox(width: 12),
            Expanded(
              child: Text(text, style: const TextStyle(fontSize: 13.5, color: LibraryPalette.text)),
            ),
            if (action != null) action,
          ],
        ),
      );

  static String _count(int n, String noun) => '${_grouped(n)} ${n == 1 ? noun : '${noun}s'}';

  static String _grouped(int n) {
    final digits = n.toString();
    final out = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
      out.write(digits[i]);
    }
    return out.toString();
  }
}

/// A folder's three newest videos, fanned like a stack of prints, with the
/// video count on the front one.
class FolderStack extends StatelessWidget {
  const FolderStack({super.key, required this.folder, required this.loader});

  final VideoFolder folder;
  final ThumbnailLoader loader;

  static const double _w = 84;
  static const double _h = _w * 9 / 16;

  @override
  Widget build(BuildContext context) {
    final items = folder.newest(3);
    // Back to front: offset, tilt and how much each layer is dimmed.
    const layers = <(double, double, double, double)>[
      (20.0, 0.0, 0.11, 0.62),
      (10.0, 8.0, 0.055, 0.38),
      (0.0, 16.0, 0.0, 0.0),
    ];
    final children = <Widget>[];
    for (var depth = items.length - 1; depth >= 0; depth--) {
      final (left, top, angle, dim) = layers[2 - depth];
      children.add(Positioned(
        left: left,
        top: top,
        child: Transform.rotate(
          angle: angle,
          alignment: Alignment.bottomLeft,
          child: Container(
            width: _w,
            height: _h,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: LibraryPalette.black, width: 1.5),
              boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 10, offset: Offset(0, 4))],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(7.5),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  VideoThumb(item: items[depth], loader: loader),
                  if (dim > 0) ColoredBox(color: Color.fromRGBO(0, 0, 0, dim)),
                ],
              ),
            ),
          ),
        ),
      ));
    }
    children.add(Positioned(
      left: 0,
      top: 16,
      width: _w,
      height: _h,
      child: Align(
        alignment: Alignment.bottomRight,
        child: Padding(
          padding: const EdgeInsets.all(5),
          child: _Pill(
            text: '${folder.videos.length}',
            color: const Color(0xCC000000),
            textColor: Colors.white,
          ),
        ),
      ),
    ));
    return SizedBox(width: 104, height: 16 + _h, child: Stack(clipBehavior: Clip.none, children: children));
  }
}

/// A video's thumbnail, loaded lazily, with a quiet placeholder until then.
class VideoThumb extends StatefulWidget {
  const VideoThumb({super.key, required this.item, required this.loader});

  final VideoItem item;
  final ThumbnailLoader loader;

  @override
  State<VideoThumb> createState() => _VideoThumbState();
}

class _VideoThumbState extends State<VideoThumb> {
  Uint8List? _bytes;
  bool _waiting = false;
  int _requestGeneration = 0;

  @override
  void initState() {
    super.initState();
    _request();
  }

  @override
  void didUpdateWidget(VideoThumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.item;
    if (old.uri != widget.item.uri || old.modified != widget.item.modified || oldWidget.loader != widget.loader) {
      if (_waiting) oldWidget.loader.release(old);
      _bytes = null;
      _request();
    }
  }

  void _request() {
    final generation = ++_requestGeneration;
    _waiting = false;
    _bytes = widget.loader.cached(widget.item);
    if (_bytes != null || !widget.loader.enabled) return;
    _waiting = true;
    final item = widget.item;
    widget.loader.load(item).then((bytes) {
      if (!mounted || generation != _requestGeneration) return;
      _waiting = false;
      if (bytes != null) setState(() => _bytes = bytes);
    });
  }

  @override
  void dispose() {
    if (_waiting) widget.loader.release(widget.item);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    if (bytes == null) return _ThumbPlaceholder(item: widget.item);
    return Image.memory(
      bytes,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      filterQuality: FilterQuality.medium,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        if (wasSynchronouslyLoaded) return child;
        return AnimatedOpacity(
          opacity: frame == null ? 0 : 1,
          duration: const Duration(milliseconds: 180),
          child: child,
        );
      },
      errorBuilder: (context, error, stack) => _ThumbPlaceholder(item: widget.item),
    );
  }
}

class _ThumbPlaceholder extends StatelessWidget {
  const _ThumbPlaceholder({required this.item});

  final VideoItem item;

  @override
  Widget build(BuildContext context) {
    final ext = extensionOf(item.name);
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [FlexTheme.highest, LibraryPalette.raised]),
      ),
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(item.isAudio ? Icons.music_note_rounded : Icons.movie_rounded, color: LibraryPalette.textLow, size: 22),
            if (ext.isNotEmpty) ...[
              const SizedBox(height: 3),
              Text(ext.toUpperCase(), style: const TextStyle(color: LibraryPalette.textMid, fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: 0.6)),
            ],
          ]),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.text, required this.color, required this.textColor, this.icon});

  final String text;
  final Color color;
  final Color textColor;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
        padding: EdgeInsets.fromLTRB(icon == null ? 7 : 5, 2, 7, 2),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(6)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: textColor),
            const SizedBox(width: 3),
          ],
          Text(
            text,
            maxLines: 1,
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: textColor, height: 1.25),
          ),
        ]),
      );
}

/// Thin watched-so-far bar along the bottom of a thumbnail.
class _ProgressLine extends StatelessWidget {
  const _ProgressLine(this.progress);

  final double progress;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 3,
        child: Stack(fit: StackFit.expand, children: [
          const ColoredBox(color: Color(0x55FFFFFF)),
          FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: progress.clamp(0.0, 1.0),
            child: const DecoratedBox(decoration: BoxDecoration(gradient: FlexTheme.accentGradient)),
          ),
        ]),
      );
}

/// "3 new" on a folder that gained videos this week.
class _NewBadge extends StatelessWidget {
  const _NewBadge(this.count);

  final int count;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(gradient: FlexTheme.accentGradient, borderRadius: BorderRadius.circular(100)),
        child: Text(
          '$count new',
          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Colors.black, height: 1.2),
        ),
      );
}

/// "4K", "1080p" and the like, outlined so it reads as a label, not a button.
class _QualityTag extends StatelessWidget {
  const _QualityTag(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: FlexTheme.outlineStrong),
        ),
        child: Text(text, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: LibraryPalette.textMid, letterSpacing: 0.3)),
      );
}

/// A folder header with a soft warm glow behind the title, matching the
/// home page. (A blurred cover frame was tried; it showed hard edges on wide
/// windows and costs a full-screen blur on low-end phones.)
class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(children: [
        const Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment(-0.9, -1.1),
                  radius: 1.1,
                  colors: [Color(0x26FFA33B), Color(0x00FFA33B)],
                ),
              ),
            ),
          ),
        ),
        child,
      ]);
}

class _Dot extends StatelessWidget {
  const _Dot();

  @override
  Widget build(BuildContext context) => Container(
        width: 7,
        height: 7,
        decoration: const BoxDecoration(color: LibraryPalette.accent, shape: BoxShape.circle),
      );
}
