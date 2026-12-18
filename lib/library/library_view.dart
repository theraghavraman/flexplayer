import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_theme.dart';
import '../native_bridge.dart';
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
  }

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
    if (!mounted || _scanning) return;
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
    if (!mounted || _loaded || items.isEmpty || _access == LibraryAccess.denied) return;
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

  Future<void> _scan() async {
    if (_scanning || !mounted) return;
    setState(() {
      _scanning = true;
      _error = null;
    });
    var folderClosed = false;
    try {
      final videos = await widget.source.scan();
      if (!mounted || _access == LibraryAccess.denied) return;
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

  List<VideoItem> _continueWatching() {
    if (_prefs == null) return const [];
    final started = <(VideoItem, int)>[];
    for (final v in _shown) {
      if (_resumeSeconds(v) > 0) started.add((v, _playedAt(v)));
    }
    started.sort((a, b) => b.$2.compareTo(a.$2));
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
      child: SafeArea(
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
      padding: const EdgeInsets.fromLTRB(20, 18, 12, 10),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(11),
            child: Image.asset('assets/icon/flexplayer.png', width: 40, height: 40),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'FlexPlayer',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 25,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.6,
                    color: LibraryPalette.text,
                  ),
                ),
                if (summary.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(summary, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: LibraryPalette.textMid)),
                  ),
              ],
            ),
          ),
          if (_scanning && _loaded)
            const Padding(
              padding: EdgeInsets.only(right: 8),
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: LibraryPalette.textMid),
              ),
            ),
          if (ready && _shown.isNotEmpty)
            IconButton(tooltip: _music ? 'Search music' : 'Search videos', icon: const Icon(Icons.search), onPressed: _openSearch),
          _moreMenu(),
        ],
      ),
    );
  }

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
        padding: const EdgeInsets.fromLTRB(20, 2, 20, 8),
        child: Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              key: const ValueKey('library-open-files'),
              onPressed: widget.onOpenFiles,
              icon: const Icon(Icons.folder_open_rounded, size: 19),
              label: const Text('Open files'),
              style: FilledButton.styleFrom(backgroundColor: LibraryPalette.accent, foregroundColor: LibraryPalette.black),
            ),
            OutlinedButton.icon(
              key: const ValueKey('library-open-stream'),
              onPressed: widget.onOpenStream,
              icon: const Icon(Icons.link_rounded, size: 19),
              label: const Text('Network stream'),
            ),
            IconButton.outlined(
              tooltip: 'Refresh library',
              onPressed: _scanning ? null : _refresh,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
      );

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
      out.add(_fill(_panel(title: 'Library unavailable', body: 'The library could not be scanned. Try refreshing, or open a file directly.', actions: [
        FilledButton.icon(onPressed: _refresh, icon: const Icon(Icons.refresh), label: const Text('Try again')),
        ..._openActions(),
      ])));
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
      if (constraints.crossAxisExtent < 950 || MediaQuery.textScalerOf(context).scale(16) > 22) {
        return SliverList.builder(itemCount: folders.length, itemBuilder: (context, i) => _folderRow(folders[i], now));
      }
      return SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        sliver: SliverGrid.builder(
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2, mainAxisSpacing: 10, crossAxisSpacing: 12, mainAxisExtent: 116),
          itemCount: folders.length,
          itemBuilder: (context, i) => _folderRow(folders[i], now, inGrid: true),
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
        padding: const EdgeInsets.fromLTRB(20, 14, 16, 8),
        child: LayoutBuilder(builder: (context, constraints) {
          final heading = Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: LibraryPalette.text));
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
    const cardWidth = 216.0;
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
          final seconds = _resumeSeconds(v);
          final String left;
          if (v.durationMs > 0) {
            final remaining = v.durationMs - seconds * 1000;
            left = remaining > 60000 ? '${formatTotalDuration(remaining)} left' : 'Almost done';
          } else {
            left = 'Resume at ${formatClock(seconds * 1000)}';
          }
          return SizedBox(
            width: cardWidth,
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => _playInFolder(v),
              onLongPress: () => _showDetails(v, [v], 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _thumbnail(v, radius: 10, progress: _progress(v), showDuration: false),
                  const SizedBox(height: 10),
                  Text(
                    v.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: LibraryPalette.text),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    left,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5, color: LibraryPalette.textMid),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  // ------------------------------------------------------------ folder rows
  Widget _folderRow(VideoFolder f, DateTime now, {bool inGrid = false}) {
    var fresh = 0;
    for (final v in f.videos) {
      if (isNewVideo(v, now, played: _playedAt(v) > 0)) fresh++;
    }
    final details = <String>[
      _count(f.videos.length, _noun),
      if (f.totalSize > 0) formatSize(f.totalSize),
    ].join(', ');
    return Padding(
      padding: inGrid ? EdgeInsets.zero : const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: Material(
        color: LibraryPalette.raised,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: const BorderSide(color: LibraryPalette.line)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _openFolder(f),
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 9, 8, 9),
            child: Row(
              children: [
                FolderStack(folder: f, loader: _thumbs),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        f.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: LibraryPalette.text),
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
                        const SizedBox(height: 4),
                        _Pill(text: '$fresh new', color: LibraryPalette.accent, textColor: Colors.black),
                      ],
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right, color: LibraryPalette.textLow),
              ],
            ),
          ),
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
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
          child: Row(
            children: [
              IconButton(tooltip: 'All folders', icon: const Icon(Icons.arrow_back), onPressed: handleBack),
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
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
          child: Text(
            folder.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.5,
              color: LibraryPalette.text,
              height: 1.15,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
          child: Text(
            displayFolderPath(folder.path, home: _home),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12.5, color: LibraryPalette.textLow),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
          child: Text(stats, style: const TextStyle(fontSize: 13.5, color: LibraryPalette.textMid)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 8, 8),
          child: Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.icon(
                onPressed: videos.isEmpty ? null : () => widget.onPlay(videos, 0, false),
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('Play all'),
                style: FilledButton.styleFrom(
                  backgroundColor: LibraryPalette.accent,
                  foregroundColor: Colors.black,
                ),
              ),
              _videoSortButton(),
            ],
          ),
        ),
      ],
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
        padding: const EdgeInsets.fromLTRB(20, 8, 4, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: (MediaQuery.sizeOf(context).width * 0.30).clamp(74.0, 144.0).toDouble(),
              child: _thumbnail(v, progress: _progress(v)),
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
                        fontSize: 14.5,
                        fontWeight: FontWeight.w500,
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
              icon: const Icon(Icons.more_vert, size: 20, color: LibraryPalette.textLow),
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
        if (quality != null) _Pill(text: quality, color: LibraryPalette.line, textColor: LibraryPalette.text),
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
      borderRadius: BorderRadius.circular(10),
      onTap: () => widget.onPlay(list, index, false),
      onLongPress: () => _showDetails(v, list, index),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Stack(
            children: [
              _thumbnail(v, radius: 12, progress: _progress(v)),
              Positioned(
                top: 4,
                right: 4,
                child: IconButton(
                  tooltip: 'Details for ${v.title}',
                  onPressed: () => _showDetails(v, list, index),
                  style: IconButton.styleFrom(backgroundColor: const Color(0xCC101114), foregroundColor: Colors.white),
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
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: LibraryPalette.text),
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
            if (progress != null)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 3,
                child: ColoredBox(
                  color: const Color(0x55FFFFFF),
                  child: FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: progress,
                    child: const ColoredBox(color: LibraryPalette.accent),
                  ),
                ),
              ),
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
      backgroundColor: LibraryPalette.raisedHigh,
      constraints: const BoxConstraints(maxWidth: 600),
      builder: (sheet) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              v.name,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: LibraryPalette.text),
            ),
            const SizedBox(height: 14),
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
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: LibraryPalette.accent,
                    foregroundColor: Colors.black,
                  ),
                  onPressed: () {
                    Navigator.of(sheet).pop();
                    widget.onPlay(list, index, false);
                  },
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: Text(resume > 0 ? 'Resume' : 'Play'),
                ),
                if (resume > 0)
                  OutlinedButton.icon(
                    onPressed: () {
                      Navigator.of(sheet).pop();
                      widget.onPlay(list, index, true);
                    },
                    icon: const Icon(Icons.replay),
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
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ----------------------------------------------------- states and notices
  Widget _loadingPanel(String text) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(strokeWidth: 2.5, color: LibraryPalette.accent),
            ),
            const SizedBox(height: 16),
            Text(text, style: const TextStyle(color: LibraryPalette.textMid)),
          ],
        ),
      );

  Widget _panel({required String title, required String body, required List<Widget> actions}) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(28, 24, 28, 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(22),
                  child: Image.asset(
                    'assets/icon/flexplayer.png',
                    width: 88,
                    height: 88,
                    filterQuality: FilterQuality.medium,
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: LibraryPalette.text),
                ),
                const SizedBox(height: 8),
                Text(
                  body,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 14.5, height: 1.4, color: LibraryPalette.textMid),
                ),
                const SizedBox(height: 22),
                for (final a in actions)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: SizedBox(width: double.infinity, child: a),
                  ),
              ],
            ),
          ),
        ),
      );

  List<Widget> _openActions() => [
        FilledButton.icon(
          onPressed: widget.onOpenFiles,
          icon: const Icon(Icons.folder_open),
          label: Text(_desktop ? 'Open files or folder' : 'Open files'),
        ),
        OutlinedButton.icon(
          onPressed: widget.onOpenStream,
          icon: const Icon(Icons.link),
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
        actions: [
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: LibraryPalette.accent,
              foregroundColor: Colors.black,
            ),
            onPressed: _allowAccess,
            child: const Text('Allow access'),
          ),
          if (_deniedAfterAsk)
            OutlinedButton(onPressed: () => widget.source.openSettings(), child: const Text('Open settings')),
          ..._openActions(),
        ],
      );

  Widget _audioPanel() => _panel(
        title: 'Allow access to music',
        body: 'FlexPlayer needs permission to list the music and other audio on this device.',
        actions: [FilledButton.icon(onPressed: _allowAudio, icon: const Icon(Icons.music_note), label: const Text('Allow'))],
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
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
        child: Material(
          color: LibraryPalette.raised,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: const BorderSide(color: LibraryPalette.line)),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            leading: const Icon(Icons.playlist_play_rounded, color: LibraryPalette.accent, size: 30),
            title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(_count(p.items.length, 'item')),
            trailing: const Icon(Icons.chevron_right, color: LibraryPalette.textLow),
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
                IconButton(tooltip: 'Back', icon: const Icon(Icons.arrow_back), onPressed: handleBack),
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
                  style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, letterSpacing: -0.5, color: LibraryPalette.text)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
              child: Text(_count(p.items.length, 'item'), style: const TextStyle(fontSize: 13.5, color: LibraryPalette.textMid)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
              child: FilledButton.icon(
                onPressed: p.items.isEmpty ? null : () => widget.onPlay(p.items, 0, false),
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('Play all'),
                style: FilledButton.styleFrom(backgroundColor: LibraryPalette.accent, foregroundColor: Colors.black),
              ),
            ),
          ]),
        ),
        if (p.items.isEmpty) SliverToBoxAdapter(child: _hint('Add videos or music from their details (the ⋮ button).')),
        SliverList.builder(
          itemCount: p.items.length,
          itemBuilder: (context, i) {
            final v = p.items[i];
            return ListTile(
              contentPadding: const EdgeInsets.fromLTRB(20, 2, 8, 2),
              leading: SizedBox(width: 96, child: _thumbnail(v, progress: _progress(v))),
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
                  await _store.removeFromPlaylist(p.id, i);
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
        title: 'No music found',
        body: _desktop
            ? 'FlexPlayer looks for music in your Music, Downloads and Desktop folders, and in folders you add in Settings.'
            : 'Music and other audio on this device will show up here, grouped by folder.',
        actions: _openActions(),
      );
    }
    final roots = widget.source.roots.map((r) => displayFolderPath(r, home: _home)).join(', ');
    return _panel(
      title: 'No videos found',
      body: _desktop
          ? (roots.isEmpty
              ? 'Drop videos on this window or open them.'
              : 'FlexPlayer looks in $roots. Drop videos on this window or open them.')
          : 'Videos you record or download will show up here, grouped by folder.',
      actions: _openActions(),
    );
  }

  Widget _partialBanner() => _notice(
        Icons.info_outline,
        'Showing only the videos you picked.',
        action: TextButton(onPressed: _allowAccess, child: const Text('Choose more')),
      );

  Widget _notice(IconData icon, String text, {Widget? action}) => Container(
        margin: const EdgeInsets.fromLTRB(20, 6, 20, 6),
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        decoration: BoxDecoration(
          color: LibraryPalette.raised,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: LibraryPalette.line),
        ),
        child: Row(
          children: [
            Icon(icon, size: 20, color: LibraryPalette.accent),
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
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: LibraryPalette.black, width: 1.5),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(5.5),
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
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [LibraryPalette.raisedHigh, LibraryPalette.raised]),
      ),
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.movie_outlined, color: LibraryPalette.textLow, size: 21),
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
  const _Pill({required this.text, required this.color, required this.textColor});

  final String text;
  final Color color;
  final Color textColor;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(5)),
        child: Text(
          text,
          maxLines: 1,
          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: textColor, height: 1.25),
        ),
      );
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
