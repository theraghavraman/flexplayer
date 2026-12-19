import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_theme.dart';
import '../native_bridge.dart';
import '../network/bounded_http.dart';
import '../secure_store.dart';
import 'movie_hash.dart';
import 'opensubtitles.dart';
import 'subtitle_query.dart';

/// An API key baked in at build time, e.g.
/// `flutter build apk --dart-define=OPENSUBTITLES_API_KEY=...`.
/// The key typed in the app's settings takes precedence.
const String kBuiltInOpenSubtitlesKey = String.fromEnvironment('OPENSUBTITLES_API_KEY');

const Color _accent = FlexTheme.accent;
const Color _textMid = FlexTheme.muted;
const Color _textLow = FlexTheme.secondary;
const Color _raised = FlexTheme.elevated;

/// The video subtitles are wanted for.
class SubtitleTarget {
  const SubtitleTarget({required this.key, required this.source, required this.name});

  /// The player's resume key for the video; downloads are remembered under it.
  final String key;

  /// Original location: a path, a content:// URI or a URL.
  final String source;

  /// File name, used to guess the title.
  final String name;

  bool get isNetwork {
    final scheme = Uri.tryParse(source)?.scheme.toLowerCase() ?? '';
    return scheme.length > 1 && scheme != 'file' && scheme != 'content';
  }
}

/// A subtitle file downloaded earlier for a video.
class SavedSubtitle {
  const SavedSubtitle({required this.path, required this.language, required this.fileId, required this.name});

  final String path;
  final String language;
  final int fileId;
  final String name;

  /// Title of the subtitle track in the player, e.g. "English: The.Matrix.1999.1080p".
  String get trackTitle {
    var release = name.trim();
    if (release.length > 40) release = '${release.substring(0, 39)}…';
    return release.isEmpty ? '${languageName(language)} (OpenSubtitles)' : '${languageName(language)}: $release';
  }

  Map<String, Object> toJson() => {'path': path, 'language': language, 'fileId': fileId, 'name': name};

  static SavedSubtitle? fromJson(Object? json) {
    if (json is! Map) return null;
    final path = json['path'];
    final fileId = json['fileId'];
    if (path is! String || fileId is! num) return null;
    return SavedSubtitle(
      path: path,
      language: (json['language'] ?? '').toString(),
      fileId: fileId.toInt(),
      name: (json['name'] ?? '').toString(),
    );
  }
}

/// One search for one video.
class SubtitleSearch {
  SubtitleSearch({required this.query, required this.languages});

  final String query;
  final List<String> languages;
  bool running = true;
  bool usedHash = false;
  List<SubtitleResult> results = const [];
  String? error;
  Future<void>? finished;
}

/// Online subtitles from OpenSubtitles.com: settings, searches (cached per
/// video for this session), downloads and the subtitles saved for each video.
class OnlineSubtitles extends ChangeNotifier {
  SharedPreferences? _prefs;

  String apiKey = '';
  String? token;
  String? username;
  String host = OpenSubtitlesClient.defaultHost;
  List<String> languages = defaultLanguages(Platform.localeName);
  bool autoDownload = false;
  HttpCancellation? _network;
  bool get networkEnabled => _network != null;

  Future<void> setNetworkEnabled(bool enabled) async {
    if (enabled == networkEnabled) return;
    _network?.cancel();
    _network = enabled ? HttpCancellation() : null;
    _searches.clear();
    if (!enabled) {
      autoDownload = false;
      remainingDownloads = null;
    }
    notifyListeners();
    await _prefs?.setBool('privacy.openSubtitles', enabled);
    if (!enabled) await _prefs?.setBool('privacy.openSubtitlesAuto', false);
  }

  HttpCancellation _requireConsent() => _network ??
      (throw const OpenSubtitlesException('Enable OpenSubtitles requests in Online subtitle settings.'));

  @override
  void dispose() {
    _network?.cancel();
    super.dispose();
  }
  int? allowedDownloads;
  int? remainingDownloads;

  final Map<String, MovieFingerprint?> _fingerprints = {};
  final Map<String, SubtitleSearch> _searches = {};
  final Set<int> downloading = {};
  Directory? _dir;

  String get effectiveKey => apiKey.trim().isNotEmpty ? apiKey.trim() : kBuiltInOpenSubtitlesKey;
  bool get configured => effectiveKey.isNotEmpty;
  bool get usesBuiltInKey => apiKey.trim().isEmpty && kBuiltInOpenSubtitlesKey.isNotEmpty;
  bool get signedIn => token != null && token!.isNotEmpty;

  void attach(SharedPreferences? prefs) {
    _prefs = prefs;
    if (prefs == null) return;
    try {
      apiKey = prefs.getString('os.apiKey') ?? '';
      token = prefs.getString('os.token');
      username = prefs.getString('os.user');
      host = OpenSubtitlesClient.normalizeHost(prefs.getString('os.host'));
      final langs = prefs.getString('os.languages');
      if (langs != null && langs.isNotEmpty) {
        final parsed = langs.split(',').where(kSubtitleLanguages.containsKey).toList();
        if (parsed.isNotEmpty) languages = parsed;
      }
      if (prefs.getBool('privacy.openSubtitles') == true) _network = HttpCancellation();
      autoDownload = prefs.getBool('privacy.openSubtitlesAuto') ?? false;
      allowedDownloads = prefs.getInt('os.allowed');
    } catch (_) {
      // Unreadable settings: keep the defaults.
    }
    notifyListeners();
    _loadSecrets(prefs);
  }

  /// The API key and sign-in token live in secure storage (Keychain /
  /// Keystore). Values older versions kept in plain preferences move there
  /// and are deleted; without secure storage (tests) they stay where they are.
  Future<void> _loadSecrets(SharedPreferences prefs) async {
    for (final key in const ['os.apiKey', 'os.token']) {
      final legacy = prefs.getString(key);
      var value = await SecureStore.read(key);
      if (legacy != null && legacy.isNotEmpty) {
        if (await SecureStore.write(key, legacy)) {
          await prefs.remove(key);
          value = legacy;
        } else {
          value ??= legacy;
        }
      }
      if (key == 'os.apiKey') {
        apiKey = value ?? '';
      } else {
        token = (value == null || value.isEmpty) ? null : value;
      }
    }
    notifyListeners();
  }

  Future<void> _saveSecret(String key, String value) async {
    final p = _prefs;
    if (value.isEmpty) {
      await SecureStore.delete(key);
      await p?.remove(key);
    } else if (await SecureStore.write(key, value)) {
      await p?.remove(key);
    } else {
      await p?.setString(key, value);
    }
  }

  Future<void> saveSettings({required String apiKey, required List<String> languages, required bool autoDownload}) async {
    final keyChanged = apiKey.trim() != this.apiKey.trim();
    final langsChanged = !listEquals(languages, this.languages);
    this.apiKey = apiKey.trim();
    if (languages.isNotEmpty) this.languages = List.of(languages);
    this.autoDownload = autoDownload;
    if (keyChanged || langsChanged) _searches.clear();
    final p = _prefs;
    if (p != null) {
      await _saveSecret('os.apiKey', this.apiKey);
      await p.setString('os.languages', this.languages.join(','));
      await p.setBool('privacy.openSubtitlesAuto', autoDownload);
    }
    notifyListeners();
  }

  Future<void> signIn(String user, String password) async {
    if (!configured) throw const OpenSubtitlesException('Add an API key before signing in.');
    final consent = _requireConsent();
    final login = await OpenSubtitlesClient(apiKey: effectiveKey, cancellation: consent).login(user.trim(), password);
    if (consent.cancelled) return;
    token = login.token;
    host = login.host;
    username = user.trim();
    allowedDownloads = login.allowedDownloads;
    remainingDownloads = null;
    final p = _prefs;
    if (p != null) {
      await _saveSecret('os.token', login.token);
      await p.setString('os.host', login.host);
      await p.setString('os.user', username!);
      if (login.allowedDownloads != null) await p.setInt('os.allowed', login.allowedDownloads!);
    }
    notifyListeners();
  }

  Future<void> signOut() async {
    token = null;
    username = null;
    allowedDownloads = null;
    remainingDownloads = null;
    host = OpenSubtitlesClient.defaultHost;
    final p = _prefs;
    if (p != null) {
      await _saveSecret('os.token', '');
      await p.remove('os.user');
      await p.remove('os.host');
      await p.remove('os.allowed');
    }
    notifyListeners();
  }

  OpenSubtitlesClient _client(HttpCancellation consent) =>
      OpenSubtitlesClient(apiKey: effectiveKey, token: token, host: host, cancellation: consent);

  SubtitleSearch? searchFor(String key) => _searches[key];

  /// The OpenSubtitles hash of a local video, or null (network streams,
  /// unreadable or tiny files).
  Future<MovieFingerprint?> fingerprint(SubtitleTarget target) async {
    if (_fingerprints.containsKey(target.key)) return _fingerprints[target.key];
    MovieFingerprint? result;
    if (!target.isNetwork) {
      try {
        if (Platform.isAndroid) {
          final map = await kNative.invokeMapMethod<String, dynamic>('movieHash', {'url': target.source});
          final hash = map?['hash'];
          final size = map?['size'];
          if (hash is String && size is num) result = MovieFingerprint(hash, size.toInt());
        } else {
          final path = target.source.startsWith('file://') ? Uri.parse(target.source).toFilePath() : target.source;
          result = await hashLocalFile(path);
        }
      } catch (_) {
        result = null;
      }
    }
    _fingerprints[target.key] = result;
    return result;
  }

  /// Searches for [target] by its file hash and by name, then ranks the
  /// results. A search with the same words and languages is reused unless
  /// [force] is set.
  Future<SubtitleSearch> search(SubtitleTarget target, {String? query, bool force = false}) async {
    final guess = guessFromFileName(target.name);
    final text = (query ?? guess.query).trim();
    final langs = List<String>.of(languages);
    final existing = _searches[target.key];
    if (!force && existing != null && existing.query == text && listEquals(existing.languages, langs)) {
      await existing.finished;
      return existing;
    }
    final search = SubtitleSearch(query: text, languages: langs);
    final done = Completer<void>();
    search.finished = done.future;
    _searches[target.key] = search;
    notifyListeners();
    try {
      if (!configured) throw const OpenSubtitlesException('Add an OpenSubtitles API key in Online subtitles settings.');
      final client = _client(_requireConsent());
      final found = <SubtitleResult>[];
      final byGuess = text == guess.query;
      if (byGuess) {
        final fp = await fingerprint(target);
        if (fp != null) {
          found.addAll(await client.search(moviehash: fp.hash, languages: langs));
          search.usedHash = true;
        }
      }
      if (text.isNotEmpty) {
        final title = byGuess ? guess.title : text;
        final season = byGuess ? guess.season : null;
        final episode = byGuess && guess.season != null ? guess.episode : null;
        final year = byGuess ? guess.year : null;
        var named = await client.search(query: title, season: season, episode: episode, year: year, languages: langs);
        if (named.isEmpty && year != null) {
          named = await client.search(query: title, season: season, episode: episode, languages: langs);
        }
        found.addAll(named);
      }
      search.results = rankResults(found, langs);
    } on OpenSubtitlesException catch (e) {
      search.error = e.message;
    } catch (e) {
      search.error = 'The search failed: $e';
    } finally {
      search.running = false;
      done.complete();
      notifyListeners();
    }
    return search;
  }

  /// Downloads [result] for [target], saves it with the app's files and
  /// remembers it for the next time the video plays.
  Future<SavedSubtitle> download(SubtitleTarget target, SubtitleResult result) async {
    if (!configured) throw const OpenSubtitlesException('Add an OpenSubtitles API key in Online subtitles settings.');
    final consent = _requireConsent();
    downloading.add(result.fileId);
    notifyListeners();
    try {
      final grant = await _grant(result.fileId, consent);
      remainingDownloads = grant.remaining;
      final bytes = await OpenSubtitlesClient.fetchFile(grant.link, cancellation: consent);
      if (bytes.isEmpty) throw const OpenSubtitlesException('The subtitle file was empty.');
      final dir = await _directory();
      final name = safeSubtitleFileName(result.fileId, grant.fileName.isNotEmpty ? grant.fileName : result.fileName);
      final file = File('${dir.path}/$name');
      // Written under a temporary name first, so a download cut off by the
      // app closing is never re-applied later as a truncated subtitle.
      final part = File('${file.path}.part');
      await part.writeAsBytes(bytes, flush: true);
      await part.rename(file.path);
      final saved = SavedSubtitle(path: file.path, language: result.language, fileId: result.fileId, name: result.label);
      await _remember(target.key, saved);
      return saved;
    } finally {
      downloading.remove(result.fileId);
      notifyListeners();
    }
  }

  Future<SubtitleDownload> _grant(int fileId, HttpCancellation consent) async {
    try {
      return await _client(consent).requestDownload(fileId);
    } on OpenSubtitlesException catch (e) {
      if (e.status != 401 || !signedIn) rethrow;
    }
    // The sign-in was refused. OpenSubtitles also answers 401 for a bad API
    // key, so the sign-in is only forgotten once a guest download works.
    final guest = await OpenSubtitlesClient(apiKey: effectiveKey, cancellation: consent).requestDownload(fileId);
    await signOut();
    return guest;
  }

  /// Subtitles downloaded earlier for the video with [key], newest first.
  List<SavedSubtitle> savedFor(String key) {
    final raw = _readSaved(key);
    return [
      for (final s in raw)
        if (File(s.path).existsSync()) s,
    ];
  }

  List<SavedSubtitle> _readSaved(String key) {
    try {
      final text = _prefs?.getString('subs:$key');
      if (text == null) return const [];
      final list = jsonDecode(text);
      if (list is! List) return const [];
      final out = <SavedSubtitle>[];
      for (final entry in list) {
        final s = SavedSubtitle.fromJson(entry);
        if (s != null) out.add(s);
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<void> _remember(String key, SavedSubtitle saved) async {
    final list = <SavedSubtitle>[saved, ..._readSaved(key).where((s) => s.fileId != saved.fileId)];
    final kept = list.take(5).toList();
    try {
      await _prefs?.setString('subs:$key', jsonEncode([for (final s in kept) s.toJson()]));
    } catch (_) {
      // Remembering is a convenience; the subtitle still plays now.
    }
  }

  Future<Directory> _directory() async {
    final cached = _dir;
    if (cached != null) return cached;
    String base;
    if (Platform.isAndroid) {
      final dirs = await kNative.invokeMapMethod<String, dynamic>('appDirs');
      base = dirs?['files']?.toString() ?? Directory.systemTemp.path;
    } else if (desktopDataDir() case final String dir) {
      base = dir;
    } else {
      base = '${Directory.systemTemp.path}/FlexPlayer';
    }
    final dir = Directory('$base/subtitles');
    await dir.create(recursive: true);
    _dir = dir;
    return dir;
  }
}

String _grouped(int n) {
  final digits = n.toString();
  final out = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
    out.write(digits[i]);
  }
  return out.toString();
}

/// Online subtitle search and downloads for the current video.
class OnlineSubtitlesSection extends StatefulWidget {
  const OnlineSubtitlesSection({
    super.key,
    required this.service,
    required this.target,
    required this.onApply,
    required this.onOpenSettings,
  });

  final OnlineSubtitles service;
  final SubtitleTarget? target;
  final Future<void> Function(SavedSubtitle subtitle) onApply;
  final VoidCallback onOpenSettings;

  @override
  State<OnlineSubtitlesSection> createState() => _OnlineSubtitlesSectionState();
}

class _OnlineSubtitlesSectionState extends State<OnlineSubtitlesSection> {
  final TextEditingController _query = TextEditingController();
  bool _showAll = false;
  String? _problem;
  final Set<int> _applied = {};

  @override
  void initState() {
    super.initState();
    widget.service.addListener(_changed);
    final target = widget.target;
    if (target != null) {
      for (final s in widget.service.savedFor(target.key)) {
        _applied.add(s.fileId);
      }
      final existing = widget.service.searchFor(target.key);
      _query.text = existing?.query ?? guessFromFileName(target.name).query;
    }

  }

  @override
  void dispose() {
    widget.service.removeListener(_changed);
    _query.dispose();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});

  }

  void _search() {
    final target = widget.target;
    if (target == null) return;
    setState(() {
      _problem = null;
      _showAll = false;
    });
    widget.service.search(target, query: _query.text, force: true);
  }

  Future<void> _download(SubtitleResult result) async {
    final target = widget.target;
    if (target == null) return;
    setState(() => _problem = null);
    try {
      final saved = await widget.service.download(target, result);
      if (!mounted || widget.target?.key != target.key) return;
      await widget.onApply(saved);
      if (mounted) setState(() => _applied.add(result.fileId));
    } on OpenSubtitlesException catch (e) {
      if (mounted) setState(() => _problem = e.message);
    } catch (e) {
      if (mounted) setState(() => _problem = 'The download failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = widget.service;
    final target = widget.target;
    final children = <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 8, 0),
        child: Row(
          children: [
            const Expanded(
              child: Text('Online subtitles', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ),
            IconButton(
              tooltip: 'Online subtitle settings',
              icon: const Icon(Icons.settings_outlined, size: 20),
              onPressed: widget.onOpenSettings,
            ),
          ],
        ),
      ),
    ];

    if (!service.networkEnabled) {
      children.add(_line('Enable OpenSubtitles requests in settings to search and download.'));
    } else if (!service.configured) {
      children.add(_setupCard());
    } else if (target == null) {
      children.add(_line('Open a video to search for its subtitles.'));
    } else {
      children.add(_searchField(service));
      children.addAll(_results(service, target));
    }
    if (_problem != null) {
      children.add(Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
        child: Text(_problem!, style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 13)),
      ));
    }
    if (service.configured && service.remainingDownloads != null) {
      children.add(_line(
        '${service.remainingDownloads} ${service.remainingDownloads == 1 ? 'download' : 'downloads'} left today'
        '${service.signedIn ? '' : '. Sign in for more.'}',
      ));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
  }

  Widget _line(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
        child: Text(text, style: const TextStyle(color: _textMid, fontSize: 13)),
      );

  Widget _setupCard() => Container(
        margin: const EdgeInsets.fromLTRB(20, 4, 20, 8),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: _raised, borderRadius: BorderRadius.circular(12)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Find subtitles for what you are watching. FlexPlayer searches OpenSubtitles.com by the '
              'video file itself, so matches are in sync. It needs a free OpenSubtitles API key.',
              style: TextStyle(fontSize: 13.5, height: 1.35),
            ),
            const SizedBox(height: 10),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: _accent, foregroundColor: Colors.black),
              onPressed: widget.onOpenSettings,
              child: const Text('Add API key'),
            ),
          ],
        ),
      );

  Widget _searchField(OnlineSubtitles service) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 12, 4),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: _query,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _search(),
                style: const TextStyle(fontSize: 14.5),
                decoration: const InputDecoration(
                  isDense: true,
                  hintText: 'Title to search for',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            IconButton(tooltip: 'Search again', icon: const Icon(Icons.search), onPressed: _search),
          ],
        ),
      );

  List<Widget> _results(OnlineSubtitles service, SubtitleTarget target) {
    final search = service.searchFor(target.key);
    final langs = service.languages.map(languageName).join(', ');
    if (search == null || search.running) {
      return [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
          child: Row(
            children: [
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2, color: _accent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text('Searching in $langs', style: const TextStyle(color: _textMid, fontSize: 13.5)),
              ),
            ],
          ),
        ),
      ];
    }
    if (search.error != null) {
      return [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 6, 12, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  search.error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 13.5),
                ),
              ),
              TextButton(onPressed: _search, child: const Text('Try again')),
            ],
          ),
        ),
      ];
    }
    if (search.results.isEmpty) {
      return [_line('No subtitles found in $langs. Try a shorter title, or add languages in settings.')];
    }
    final visible = _showAll ? search.results : search.results.take(5).toList();
    return [
      for (final r in visible) _resultTile(service, r),
      if (!_showAll && search.results.length > visible.length)
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.only(left: 8),
            child: TextButton(
              onPressed: () => setState(() => _showAll = true),
              child: Text('Show all ${search.results.length}'),
            ),
          ),
        ),
    ];
  }

  Widget _resultTile(OnlineSubtitles service, SubtitleResult r) {
    final busy = service.downloading.contains(r.fileId);
    final applied = _applied.contains(r.fileId);
    final notes = <String>[
      if (r.hashMatch) 'Matches this file',
      languageName(r.language),
      if (r.downloads > 0) '${_grouped(r.downloads)} downloads',
      if (r.hearingImpaired) 'With sound descriptions',
      if (r.machineTranslated || r.aiTranslated) 'Machine translated',
    ];
    final Widget trailing;
    if (busy) {
      trailing = const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: _accent));
    } else if (applied) {
      trailing = const Icon(Icons.check_circle, color: _accent);
    } else {
      trailing = const Icon(Icons.download_outlined);
    }
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
      leading: Container(
        width: 40,
        height: 28,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: r.hashMatch ? _accent : _raised,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          r.language.split('-').first.toUpperCase(),
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: r.hashMatch ? Colors.black : Colors.white,
          ),
        ),
      ),
      title: Text(r.label, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14)),
      subtitle: Text(notes.join(', '), style: const TextStyle(fontSize: 12.5, color: _textLow)),
      trailing: trailing,
      onTap: busy ? null : () => _download(r),
    );
  }
}

/// Settings for online subtitles: API key, account, languages and
/// automatic downloads.
class OnlineSubtitleSettings extends StatefulWidget {
  const OnlineSubtitleSettings({super.key, required this.service});

  final OnlineSubtitles service;

  @override
  State<OnlineSubtitleSettings> createState() => _OnlineSubtitleSettingsState();
}

class _OnlineSubtitleSettingsState extends State<OnlineSubtitleSettings> {
  late final TextEditingController _key = TextEditingController(text: widget.service.apiKey);
  final TextEditingController _user = TextEditingController();
  final TextEditingController _password = TextEditingController();
  late List<String> _languages = List.of(widget.service.languages);
  late bool _auto = widget.service.autoDownload;
  bool _hideKey = true;
  bool _signingIn = false;
  String? _problem;

  @override
  void dispose() {
    _key.dispose();
    _user.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    await widget.service.saveSettings(apiKey: _key.text, languages: _languages, autoDownload: _auto);
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _signIn() async {
    if (_signingIn || !widget.service.networkEnabled) return;
    final user = _user.text;
    final password = _password.text;
    if (user.trim().isEmpty || password.isEmpty) {
      setState(() => _problem = 'Enter your OpenSubtitles username and password.');
      return;
    }
    setState(() {
      _signingIn = true;
      _problem = null;
    });
    try {
      // Sign-in needs the key; save it first if it was just typed.
      await widget.service.saveSettings(apiKey: _key.text, languages: _languages, autoDownload: _auto);
      if (!mounted) return;
      await widget.service.signIn(user, password);
      if (mounted) _password.clear();
    } on OpenSubtitlesException catch (e) {
      _problem = e.message;
    } catch (e) {
      _problem = 'Sign-in failed: $e';
    } finally {
      if (mounted) setState(() => _signingIn = false);
    }
  }

  void _toggleLanguage(String code, bool on) {
    setState(() {
      if (on) {
        if (!_languages.contains(code)) _languages = [..._languages, code];
      } else if (_languages.length > 1) {
        _languages = _languages.where((l) => l != code).toList();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final service = widget.service;
    final ordered = [
      ..._languages,
      ...kSubtitleLanguages.keys.where((c) => !_languages.contains(c)),
    ];
    const heading = TextStyle(fontSize: 15, fontWeight: FontWeight.w700);
    const help = TextStyle(fontSize: 12.5, color: _textMid, height: 1.35);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(children: [
                Expanded(child: Text('Online subtitles', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700))),
                IconButton(tooltip: 'Close', onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.close_rounded)),
              ]),
              const SizedBox(height: 4),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Allow OpenSubtitles requests'),
                subtitle: const Text('Search sends the title or search text, file hash when available, and languages to OpenSubtitles.com. Sign-in sends your credentials. Downloads send the subtitle ID and contact a download server.'),
                value: service.networkEnabled,
                onChanged: (value) async {
                  final update = service.setNetworkEnabled(value);
                  if (!value) _auto = false;
                  setState(() {});
                  await update;
                },
              ),
              const SizedBox(height: 18),
              const Text('API key', style: heading),
              const SizedBox(height: 8),
              TextField(
                controller: _key,
                obscureText: _hideKey,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  isDense: true,
                  border: const OutlineInputBorder(),
                  hintText: service.usesBuiltInKey ? 'Using the key built into this app' : 'Paste your API key',
                  suffixIcon: IconButton(
                    tooltip: _hideKey ? 'Show key' : 'Hide key',
                    icon: Icon(_hideKey ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                    onPressed: () => setState(() => _hideKey = !_hideKey),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Free: sign in at opensubtitles.com, open your profile, choose "API consumers" and create one. '
                'Copy its API key here.',
                style: help,
              ),
              const SizedBox(height: 20),
              const Text('Account', style: heading),
              const SizedBox(height: 8),
              if (service.signedIn) ...[
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Signed in as ${service.username ?? 'OpenSubtitles user'}'
                        '${service.allowedDownloads != null ? ', ${service.allowedDownloads} downloads a day' : ''}',
                      ),
                    ),
                    TextButton(
                      onPressed: () async {
                        await service.signOut();
                        if (mounted) setState(() {});
                      },
                      child: const Text('Sign out'),
                    ),
                  ],
                ),
              ] else ...[
                const Text(
                  'Optional. Without an account OpenSubtitles allows a few downloads a day; '
                  'signing in to a free account raises the limit.',
                  style: help,
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _user,
                  autocorrect: false,
                  decoration: const InputDecoration(isDense: true, border: OutlineInputBorder(), labelText: 'Username'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _password,
                  obscureText: true,
                  decoration: const InputDecoration(isDense: true, border: OutlineInputBorder(), labelText: 'Password'),
                  onSubmitted: (_) => _signIn(),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: _signingIn || !service.networkEnabled ? null : _signIn,
                  child: Text(_signingIn ? 'Signing in…' : 'Sign in'),
                ),
              ],
              if (_problem != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(_problem!, style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 13)),
                ),
              const SizedBox(height: 20),
              const Text('Languages', style: heading),
              const SizedBox(height: 4),
              const Text('Searched in this order. The first one is preferred.', style: help),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final code in ordered)
                    FilterChip(
                      label: Text(languageName(code)),
                      selected: _languages.contains(code),
                      onSelected: (on) => _toggleLanguage(code, on),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _auto,
                onChanged: service.networkEnabled ? (v) => setState(() => _auto = v) : null,
                title: const Text('Download matching subtitles automatically'),
                subtitle: const Text(
                  'When a long video starts without subtitles in your languages, FlexPlayer downloads the one '
                  'made for that exact file, if there is one. Each counts as one download.',
                  style: help,
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: _accent, foregroundColor: Colors.black),
                  onPressed: _save,
                  child: const Text('Save'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Opens [OnlineSubtitleSettings] as a bottom sheet.
Future<void> showOnlineSubtitleSettings(BuildContext context, OnlineSubtitles service) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    backgroundColor: FlexTheme.surface,
    constraints: const BoxConstraints(maxWidth: 600),
    builder: (context) => OnlineSubtitleSettings(service: service),
  );
}
