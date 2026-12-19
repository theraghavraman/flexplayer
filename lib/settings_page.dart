import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_theme.dart';
import 'crash_reporting.dart';
import 'error_log.dart';
import 'flex_widgets.dart';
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

  Widget _heading(String text) => SectionLabel(text);

  static const _violet = Color(0xFFB596FF);
  static const _green = Color(0xFF5FD39A);

  Widget _note(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
        child: Text(text, style: const TextStyle(color: FlexTheme.secondary, fontSize: 12.5, height: 1.4)),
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
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.only(bottom: 40),
            children: [
              _about(),
              _heading('Playback'),
              GroupCard(children: [
                ListTile(
                  leading: const IconBadge(Icons.tune_rounded),
                  title: const Text('Playback settings'),
                  subtitle: Text(_desktop ? 'Hardware decoding, keep window on top' : 'Background play, picture-in-picture, rotation, hardware decoding'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: widget.onPlaybackSettings,
                ),
                ListTile(
                  leading: const IconBadge(Icons.subtitles_rounded, color: FlexTheme.info),
                  title: const Text('Online subtitles'),
                  subtitle: const Text('OpenSubtitles key, sign-in and languages'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: widget.onOnlineSubtitles,
                ),
              ]),
              _heading('Library'),
              if (_desktop) ...[
                GroupCard(children: [
                  for (final path in extra)
                    ListTile(
                      leading: const IconBadge(Icons.folder_rounded),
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
                    leading: const IconBadge(Icons.create_new_folder_rounded),
                    title: const Text('Add a folder…'),
                    subtitle: const Text('For example a video drive or a NAS share mounted in Finder'),
                    onTap: _addFolder,
                  ),
                ]),
                _note('The library looks in Movies, Videos, Music, Downloads and Desktop, plus the folders above. Only changed folders are read again on each refresh.'),
                const SizedBox(height: 14),
              ],
              GroupCard(children: [
                if (hidden.isEmpty)
                  const ListTile(
                    leading: IconBadge(Icons.visibility_off_rounded, color: FlexTheme.secondary),
                    title: Text('Hidden folders'),
                    subtitle: Text('None. Hide a folder from its More menu in the library.'),
                  ),
                for (final entry in hidden.entries)
                  ListTile(
                    leading: const IconBadge(Icons.visibility_off_rounded, color: FlexTheme.secondary),
                    title: Text(entry.value),
                    subtitle: const Text('Hidden from the library'),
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
                  leading: const IconBadge(Icons.cleaning_services_rounded, color: _green),
                  title: const Text('Rebuild the library'),
                  subtitle: const Text('Forget the saved scan and read every folder again'),
                  onTap: () async {
                    await widget.onClearCache();
                    widget.onLibraryChanged();
                    if (mounted) _say('Rebuilding the library');
                  },
                ),
              ]),
              _heading('Network and privacy'),
              GroupCard(children: [
                SwitchListTile(
                  secondary: const IconBadge(Icons.http_rounded, color: FlexTheme.info),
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
                  secondary: const IconBadge(Icons.link_rounded, color: FlexTheme.info),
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
              ]),
              const SizedBox(height: 14),
              GroupCard(children: [
                SwitchListTile(
                  secondary: const IconBadge(Icons.history_rounded, color: _violet),
                  title: const Text('Remember what I watch'),
                  subtitle: const Text('Resume positions, Continue watching and "new" marks'),
                  value: _store.rememberHistory,
                  onChanged: (v) => setState(() => _store.rememberHistory = v),
                ),
                ListTile(
                  leading: const IconBadge(Icons.delete_sweep_rounded, color: _violet),
                  title: const Text('Clear watch history'),
                  onTap: () async {
                    if (!await _confirm('Clear watch history?', 'Resume positions and watched marks are removed. Bookmarks, favorites and playlists stay.', 'Clear')) return;
                    final n = await _store.clearWatchHistory();
                    widget.onLibraryChanged();
                    if (mounted) _say(n == 0 ? 'There was no history to clear' : 'Watch history cleared');
                  },
                ),
                ListTile(
                  leading: const IconBadge(Icons.bookmark_remove_rounded, color: FlexTheme.danger),
                  title: const Text('Delete all bookmarks', style: TextStyle(color: FlexTheme.danger)),
                  onTap: () async {
                    if (!await _confirm('Delete all bookmarks?', 'Bookmarks in every video are removed. This cannot be undone.', 'Delete')) return;
                    final n = await _store.clearBookmarks();
                    if (mounted) _say(n == 0 ? 'There were no bookmarks' : 'Bookmarks deleted');
                  },
                ),
              ]),
              _heading('Diagnostics'),
              GroupCard(children: [
                SwitchListTile(
                  secondary: const IconBadge(Icons.cloud_upload_rounded, color: FlexTheme.secondary),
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
                Column(mainAxisSize: MainAxisSize.min, children: [
                  SwitchListTile(
                    secondary: const IconBadge(Icons.bug_report_rounded, color: FlexTheme.secondary),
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
                      padding: const EdgeInsets.fromLTRB(68, 0, 16, 12),
                      child: Align(
                        alignment: Alignment.centerLeft,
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
                    ),
                ]),
              ]),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 14, 20, 0),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(Icons.lock_rounded, size: 16, color: FlexTheme.secondary),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Your online subtitle key and sign-in are stored in the system keychain (Mac) or encrypted with the Android Keystore, not in plain settings.',
                      style: TextStyle(color: FlexTheme.secondary, fontSize: 12.5, height: 1.4),
                    ),
                  ),
                ]),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// App name, icon and version at the top, like a profile card.
  Widget _about() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(FlexTheme.radiusL),
            border: Border.all(color: FlexTheme.outline),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0x26FFA33B), FlexTheme.surface],
            ),
          ),
          child: Row(children: [
            Container(
              decoration: const BoxDecoration(
                borderRadius: BorderRadius.all(Radius.circular(14)),
                boxShadow: [BoxShadow(color: Color(0x55FF8A3D), blurRadius: 18)],
              ),
              child: ClipRRect(borderRadius: BorderRadius.circular(14), child: Image.asset('assets/icon/flexplayer.png', width: 52, height: 52)),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('FlexPlayer', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: -0.4, color: FlexTheme.text)),
                const SizedBox(height: 2),
                Text('Version ${widget.version}', style: const TextStyle(color: FlexTheme.secondary, fontSize: 13.5)),
              ]),
            ),
            // Open-source notices for the app and its packages (Flutter's
            // bundled NOTICES), which licenses such as the LGPL require.
            TextButton(
              onPressed: () => showLicensePage(context: context, applicationName: 'FlexPlayer', applicationVersion: widget.version),
              child: const Text('Licenses'),
            ),
          ]),
        ),
      );
}
