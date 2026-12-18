import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_theme.dart';
import 'crash_reporting.dart';
import 'error_log.dart';
import 'library/library_model.dart';
import 'library/library_store.dart';
import 'native_bridge.dart';

/// App settings: library folders, privacy, and links to the playback and
/// online subtitle settings.
class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.store,
    required this.version,
    required this.onHttpDisabled,
    required this.onLibraryChanged,
    required this.onPlaybackSettings,
    required this.onOnlineSubtitles,
    required this.onClearCache,
  });

  final LibraryStore store;
  final String version;
  final Future<void> Function() onHttpDisabled;
  final VoidCallback onLibraryChanged;
  final VoidCallback onPlaybackSettings;
  final VoidCallback onOnlineSubtitles;
  final Future<void> Function() onClearCache;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  static final bool _desktop = !Platform.isAndroid;
  static final String? _home = userHome();
  LibraryStore get _store => widget.store;

  void _say(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<bool> _confirm(String title, String body, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          backgroundColor: FlexTheme.elevated,
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(onPressed: () => Navigator.of(d).pop(false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.of(d).pop(true), child: Text(action)),
          ],
        ),
      ) ??
      false;

  Widget _heading(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 22, 16, 6),
        child: Text(text, style: const TextStyle(color: FlexTheme.accent, fontWeight: FontWeight.w700, fontSize: 13.5, letterSpacing: 0.4)),
      );

  Future<void> _addFolder() async {
    String? path;
    try {
      path = await kNative.invokeMethod<String>('pickFolder');
    } catch (_) {
      path = null;
    }
    if (path == null || path.isEmpty) return;
    await _store.addExtraFolder(path);
    setState(() {});
    widget.onLibraryChanged();
    _say('The library now also looks in ${displayFolderPath(path, home: _home)}');
  }

  @override
  Widget build(BuildContext context) {
    final hidden = _store.hiddenFolders;
    final extra = _store.extraFolders;
    return Scaffold(
      backgroundColor: FlexTheme.canvas,
      appBar: AppBar(backgroundColor: FlexTheme.canvas, title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          _heading('PLAYBACK'),
          ListTile(
            leading: const Icon(Icons.tune_rounded),
            title: const Text('Playback settings'),
            subtitle: Text(_desktop ? 'Hardware decoding, keep window on top' : 'Background play, picture-in-picture, rotation, hardware decoding'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: widget.onPlaybackSettings,
          ),
          ListTile(
            leading: const Icon(Icons.subtitles_outlined),
            title: const Text('Online subtitles'),
            subtitle: const Text('OpenSubtitles key, sign-in and languages'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: widget.onOnlineSubtitles,
          ),
          _heading('LIBRARY'),
          if (_desktop) ...[
            const ListTile(
              dense: true,
              title: Text('Folders the library looks in'),
              subtitle: Text('Movies, Videos, Music, Downloads and Desktop, plus the folders below. Only changed folders are read again on each refresh.'),
            ),
            for (final path in extra)
              ListTile(
                leading: const Icon(Icons.folder_rounded),
                title: Text(displayFolderPath(path, home: _home)),
                trailing: IconButton(
                  tooltip: 'Stop watching this folder',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () async {
                    await _store.removeExtraFolder(path);
                    setState(() {});
                    widget.onLibraryChanged();
                  },
                ),
              ),
            ListTile(
              leading: const Icon(Icons.create_new_folder_outlined, color: FlexTheme.accent),
              title: const Text('Add a folder…'),
              subtitle: const Text('For example a video drive or a NAS share mounted in Finder'),
              onTap: _addFolder,
            ),
          ],
          ListTile(
            dense: true,
            title: const Text('Hidden folders'),
            subtitle: Text(hidden.isEmpty ? 'None. Hide a folder from its ⋮ menu in the library.' : 'Not shown in the library'),
          ),
          for (final entry in hidden.entries)
            ListTile(
              leading: const Icon(Icons.visibility_off_outlined),
              title: Text(entry.value),
              trailing: TextButton(
                onPressed: () async {
                  await _store.unhideFolder(entry.key);
                  setState(() {});
                  widget.onLibraryChanged();
                },
                child: const Text('Show'),
              ),
            ),
          ListTile(
            leading: const Icon(Icons.cleaning_services_outlined),
            title: const Text('Rebuild the library'),
            subtitle: const Text('Forget the saved scan and read every folder again'),
            onTap: () async {
              await widget.onClearCache();
              widget.onLibraryChanged();
              if (mounted) _say('Rebuilding the library');
            },
          ),
          _heading('NETWORK AND PRIVACY'),
          SwitchListTile(
            secondary: const Icon(Icons.http_rounded),
            title: const Text('Allow plain HTTP'),
            subtitle: const Text('Allows unencrypted streams and local media servers. Others on the network may see or change the traffic.'),
            value: _store.allowHttp,
            onChanged: (v) async {
              final saved = _store.setAllowHttp(v);
              if (!v) await widget.onHttpDisabled();
              await saved;
              if (mounted) setState(() {});
            },
          ),
          SwitchListTile(
            secondary: const Icon(Icons.history_rounded),
            title: const Text('Remember what I watch'),
            subtitle: const Text('Resume positions, Continue watching and "new" marks'),
            value: _store.rememberHistory,
            onChanged: (v) => setState(() => _store.rememberHistory = v),
          ),
          ListTile(
            leading: const Icon(Icons.delete_sweep_outlined),
            title: const Text('Clear watch history'),
            onTap: () async {
              if (!await _confirm('Clear watch history?', 'Resume positions and watched marks are removed. Bookmarks, favorites and playlists stay.', 'Clear')) return;
              final n = await _store.clearWatchHistory();
              widget.onLibraryChanged();
              if (mounted) _say(n == 0 ? 'There was no history to clear' : 'Watch history cleared');
            },
          ),
          ListTile(
            leading: const Icon(Icons.bookmark_remove_outlined),
            title: const Text('Delete all bookmarks'),
            onTap: () async {
              if (!await _confirm('Delete all bookmarks?', 'Bookmarks in every video are removed. This cannot be undone.', 'Delete')) return;
              final n = await _store.clearBookmarks();
              if (mounted) _say(n == 0 ? 'There were no bookmarks' : 'Bookmarks deleted');
            },
          ),
          SwitchListTile(
            secondary: const Icon(Icons.link_rounded),
            title: const Text('Remember recent streams'),
            subtitle: const Text('Addresses you opened, for quick access. Passwords in them are hidden on screen.'),
            value: _store.rememberStreams,
            onChanged: (v) async {
              setState(() => _store.rememberStreams = v);
              if (!v) {
                for (final url in _store.recentStreams) {
                  await _store.forgetStream(url);
                }
              }
            },
          ),
          SwitchListTile(
            secondary: const Icon(Icons.cloud_upload_outlined),
            title: const Text('Send crash reports'),
            subtitle: Text(CrashReporting.available
                ? 'After restarting, sends crash details, stack traces and app or device diagnostics to Sentry.'
                : 'This build has no crash reporting service configured.'),
            value: CrashReporting.available && _store.crashReports,
            onChanged: !CrashReporting.available ? null : (v) async {
              final saved = _store.setCrashReports(v);
              if (!v) await CrashReporting.instance.stop();
              await saved;
              if (!mounted) return;
              setState(() {});
              if (v) _say('Crash reporting starts after you restart FlexPlayer.');
            },
          ),
          SwitchListTile(
            secondary: const Icon(Icons.bug_report_outlined),
            title: const Text('Keep an error log'),
            subtitle: const Text('Saved only on this device; nothing is sent anywhere. You can copy it into a bug report.'),
            value: _store.errorLog,
            onChanged: (v) {
              setState(() => _store.errorLog = v);
              ErrorLog.instance.enabled = v;
            },
          ),
          if (_store.errorLog)
            Padding(
              padding: const EdgeInsets.fromLTRB(72, 0, 16, 0),
              child: Wrap(spacing: 8, children: [
                OutlinedButton.icon(
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  label: const Text('Copy log'),
                  onPressed: () async {
                    final text = await ErrorLog.instance.read();
                    await Clipboard.setData(ClipboardData(text: text.isEmpty ? 'The error log is empty.' : text));
                    if (mounted) _say(text.isEmpty ? 'The log is empty' : 'Error log copied');
                  },
                ),
                TextButton(
                  onPressed: () async {
                    await ErrorLog.instance.clear();
                    if (mounted) _say('Error log cleared');
                  },
                  child: const Text('Clear log'),
                ),
              ]),
            ),
          const ListTile(
            dense: true,
            leading: Icon(Icons.lock_outline_rounded),
            title: Text('Online subtitle key and sign-in'),
            subtitle: Text('Stored in the system keychain (Mac) or encrypted with the Android Keystore, not in plain settings.'),
          ),
          _heading('ABOUT'),
          ListTile(
            leading: ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.asset('assets/icon/flexplayer.png', width: 36, height: 36)),
            title: const Text('FlexPlayer'),
            subtitle: Text('Version ${widget.version}'),
          ),
        ],
      ),
    );
  }
}
