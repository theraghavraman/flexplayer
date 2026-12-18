import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_theme.dart';
import '../library/library_model.dart';
import '../library/library_store.dart';
import '../library/playlist_dialog.dart';
import 'dlna.dart';

typedef PlayItems = void Function(List<VideoItem> items, int index);

/// Media servers on the local network, and browsing one of them.
class NetworkPage extends StatefulWidget {
  const NetworkPage({super.key, required this.prefs, required this.store, required this.onPlay});
  final SharedPreferences? prefs;
  final LibraryStore store;
  final PlayItems onPlay;

  @override
  State<NetworkPage> createState() => _NetworkPageState();
}

class _NetworkPageState extends State<NetworkPage> {
  late final DlnaClient _client = DlnaClient(allowHttpNow: () => widget.store.allowHttp);
  final Map<String, DlnaServer> _servers = {};
  bool _searching = false;
  bool _searched = false;

  List<String> get _saved => widget.prefs?.getStringList('net.servers') ?? const [];

  @override
  void dispose() {
    _client.close();
    super.dispose();
  }

  Future<void> _search() async {
    if (_searching) return;
    setState(() {
      _searching = true;
      _searched = true;
    });
    // Servers added by address first: they also work where multicast is blocked.
    for (final address in _saved) {
      _client.connect(address).then((s) {
        if (s != null && mounted) setState(() => _servers[s.udn] = s);
      }).catchError((Object _) {});
    }
    await _client.discover(onFound: (s) {
      if (mounted) setState(() => _servers[s.udn] = s);
    });
    if (mounted) setState(() => _searching = false);
  }

  Future<void> _addByAddress() async {
    final address = await askText(context, title: 'Add a media server', label: 'Server address (defaults to HTTPS)');
    if (address == null) return;
    final server = await _client.connect(address).catchError((Object _) => null);
    if (!mounted) return;
    if (server == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(!widget.store.allowHttp && address.trim().toLowerCase().startsWith('http:')
          ? 'Enable plain HTTP in Settings to use that address.'
          : 'No media server answered at that address')));
      return;
    }
    await widget.prefs?.setStringList('net.servers', {..._saved, server.location.toString()}.toList());
    setState(() => _servers[server.udn] = server);
  }

  Future<void> _forget(DlnaServer server) async {
    await widget.prefs?.setStringList('net.servers', [for (final a in _saved) if (a != server.location.toString()) a]);
    setState(() => _servers.remove(server.udn));
  }

  @override
  Widget build(BuildContext context) {
    final servers = _servers.values.toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return Scaffold(
      backgroundColor: FlexTheme.canvas,
      appBar: AppBar(
        backgroundColor: FlexTheme.canvas,
        title: const Text('Network media servers'),
        actions: [
          IconButton(tooltip: 'Search local network', onPressed: _searching ? null : _search, icon: const Icon(Icons.refresh_rounded)),
          IconButton(tooltip: 'Add by address', onPressed: _addByAddress, icon: const Icon(Icons.add_link_rounded)),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(8, 0, 8, 12),
            child: Text(
              'Search sends a discovery message to devices on this network and contacts responding and saved media servers. '
              'Adding a server by address contacts that server.',
              style: TextStyle(color: FlexTheme.muted),
            ),
          ),
          if (_searching) const LinearProgressIndicator(minHeight: 2),
          if (!_searched && !_searching)
            ListTile(
              leading: const Icon(Icons.search_rounded),
              title: const Text('Search local network'),
              onTap: _search,
            ),
          if (!_searching && _searched && servers.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Column(children: [
                const Icon(Icons.lan_outlined, size: 48, color: FlexTheme.secondary),
                const SizedBox(height: 12),
                const Text('No media servers found', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                const Text('Check that the server is on and on the same Wi-Fi or network.', textAlign: TextAlign.center, style: TextStyle(color: FlexTheme.muted)),
                if (!widget.store.allowHttp)
                  const Text('For HTTP-only servers, enable plain HTTP in Settings.', textAlign: TextAlign.center),
                const SizedBox(height: 16),
                FilledButton.icon(onPressed: _addByAddress, icon: const Icon(Icons.add_link_rounded), label: const Text('Add by address')),
              ]),
            ),
          for (final s in servers)
            Card(
              color: FlexTheme.surface,
              child: ListTile(
                leading: const Icon(Icons.dns_rounded, color: FlexTheme.accent),
                title: Text(s.name),
                subtitle: Text([s.model, s.location.host].where((t) => t.isNotEmpty).join(' · ')),
                trailing: _saved.contains(s.location.toString())
                    ? IconButton(tooltip: 'Forget this server', icon: const Icon(Icons.close_rounded), onPressed: () => _forget(s))
                    : const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => _BrowsePage(client: _client, store: widget.store, server: s, objectId: '0', title: s.name, onPlay: widget.onPlay),
                )),
              ),
            ),
        ],
      ),
    );
  }
}

class _BrowsePage extends StatefulWidget {
  const _BrowsePage({required this.client, required this.store, required this.server, required this.objectId, required this.title, required this.onPlay});
  final DlnaClient client;
  final LibraryStore store;
  final DlnaServer server;
  final String objectId;
  final String title;
  final PlayItems onPlay;

  @override
  State<_BrowsePage> createState() => _BrowsePageState();
}

class _BrowsePageState extends State<_BrowsePage> {
  List<DlnaEntry>? _entries;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final entries = await widget.client.browseAll(widget.server, widget.objectId);
      if (mounted) setState(() => _entries = entries);
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not open this folder: $e');
    }
  }

  String _clock(int ms) {
    final s = ms ~/ 1000, h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
    String two(int v) => v.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(sec)}' : '$m:${two(sec)}';
  }

  @override
  Widget build(BuildContext context) {
    final entries = _entries;
    final folders = entries?.where((e) => e.isContainer).toList() ?? const <DlnaEntry>[];
    final playable = entries?.where((e) => e.playable && widget.client.permits(e.url!)).toList() ?? const <DlnaEntry>[];
    final items = [for (final e in playable) e.toItem(widget.server, widget.title)];
    return Scaffold(
      backgroundColor: FlexTheme.canvas,
      appBar: AppBar(
        backgroundColor: FlexTheme.canvas,
        title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          if (items.isNotEmpty)
            IconButton(
              tooltip: 'Add all to a playlist',
              icon: const Icon(Icons.playlist_add_rounded),
              onPressed: () async {
                final message = await addToPlaylistDialog(context, widget.store, items);
                if (message != null && context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
              },
            ),
        ],
      ),
      body: _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(_error!, textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  FilledButton(onPressed: _load, child: const Text('Try again')),
                ]),
              ),
            )
          : entries == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 24),
                  children: [
                    if (items.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: FilledButton.icon(
                            onPressed: () => widget.onPlay(items, 0),
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: Text('Play all (${items.length})'),
                            style: FilledButton.styleFrom(backgroundColor: FlexTheme.accent, foregroundColor: Colors.black),
                          ),
                        ),
                      ),
                    if (entries.isEmpty) const ListTile(title: Text('This folder is empty')),
                    for (final f in folders)
                      ListTile(
                        leading: const Icon(Icons.folder_rounded, color: FlexTheme.accent),
                        title: Text(f.title),
                        subtitle: f.childCount == null ? null : Text('${f.childCount} items'),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                          builder: (_) => _BrowsePage(client: widget.client, store: widget.store, server: widget.server, objectId: f.id, title: f.title, onPlay: widget.onPlay),
                        )),
                      ),
                    for (var i = 0; i < playable.length; i++)
                      ListTile(
                        leading: Icon(playable[i].isVideo ? Icons.movie_outlined : Icons.music_note_outlined),
                        title: Text(playable[i].title, maxLines: 2, overflow: TextOverflow.ellipsis),
                        subtitle: Text([
                          if (playable[i].durationMs > 0) _clock(playable[i].durationMs),
                          if (playable[i].height > 0) '${playable[i].width}×${playable[i].height}',
                          if (playable[i].size > 0) formatSize(playable[i].size),
                        ].join(' · ')),
                        onTap: () => widget.onPlay(items, i),
                      ),
                  ],
                ),
    );
  }
}
