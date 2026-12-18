// What to search for, and how to rank what comes back. Pure Dart so the
// file-name parsing and the ranking rules are unit tested.

/// Title, year and episode guessed from a video's file name.
class MediaGuess {
  const MediaGuess(this.title, {this.year, this.season, this.episode});

  final String title;
  final int? year;
  final int? season;
  final int? episode;

  /// Free-text query: the title, plus a bare episode number when there is no season.
  String get query => season == null && episode != null ? '$title $episode' : title;

  @override
  String toString() => 'MediaGuess($title, year: $year, season: $season, episode: $episode)';
}

final RegExp _bracketed = RegExp(r'\[[^\]]*\]|\{[^}]*\}');
final RegExp _parenYear = RegExp(r'\((19[2-9]\d|20[0-4]\d)\)');
final RegExp _parens = RegExp(r'\([^)]*\)');
final RegExp _seasonEpisode = RegExp(r'\b[Ss](\d{1,2}) ?[Ee](\d{1,3})\b');
final RegExp _crossEpisode = RegExp(r'\b(\d{1,2})x(\d{2,3})\b');
final RegExp _animeEpisode = RegExp(r' - (\d{1,3})\b');
final RegExp _year = RegExp(r'\b(19[2-9]\d|20[0-4]\d)\b');
final RegExp _releaseTag = RegExp(
  r'\b(2160p|1440p|1080p|1080i|720p|576p|480p|4k|uhd|hdr10?|blu[ -]?ray|brrip|bdrip|bdremux|remux|'
  r'web[ -]?dl|web[ -]?rip|hdtv|hdrip|dvdrip|dvdscr|camrip|hdcam|x264|x265|h ?264|h ?265|hevc|avc|xvid|divx|'
  r'aac\d?|ac3|eac3|ddp?\d?|dts|truehd|atmos|10bit|8bit|proper|repack|extended|remastered|unrated|imax|'
  r'dual audio|multi|esub|esubs|hindi|tamil|telugu|nf|amzn|dsnp|hmax|hulu|atvp)\b',
  caseSensitive: false,
);

/// Guesses what a video is from its file name, e.g.
/// `The.Matrix.1999.1080p.BluRay.x264.mkv` → "The Matrix", 1999, and
/// `Breaking.Bad.S02E05.720p.mkv` → "Breaking Bad", season 2, episode 5.
MediaGuess guessFromFileName(String fileName) {
  var name = fileName.split(RegExp(r'[/\\]')).last;
  final dot = name.lastIndexOf('.');
  if (dot > 0 && name.length - dot <= 6) name = name.substring(0, dot);

  int? year;
  final parenYear = _parenYear.firstMatch(name);
  if (parenYear != null) year = int.parse(parenYear.group(1)!);
  name = name.replaceAll(_bracketed, ' ');

  // Dots and underscores separate words in release names; keep "5.1" style numbers apart from titles.
  var text = name.replaceAll(_parens, ' ').replaceAll(RegExp(r'[._]+'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (text.isEmpty) text = name.trim();

  int? season;
  int? episode;
  var cut = text.length;

  final se = _seasonEpisode.firstMatch(text) ?? _crossEpisode.firstMatch(text);
  if (se != null) {
    season = int.parse(se.group(1)!);
    episode = int.parse(se.group(2)!);
    cut = se.start;
  } else {
    final anime = _animeEpisode.firstMatch(text);
    if (anime != null && anime.start > 0) {
      episode = int.parse(anime.group(1)!);
      cut = anime.start;
    }
  }

  if (season == null && episode == null) {
    for (final m in _year.allMatches(text)) {
      // A year at the very start is usually the title ("2012", "1917").
      if (m.start == 0) continue;
      year ??= int.parse(m.group(1)!);
      cut = m.start;
      break;
    }
  }

  final tag = _releaseTag.firstMatch(text);
  if (tag != null && tag.start > 0 && tag.start < cut) cut = tag.start;

  var title = text.substring(0, cut).trim();
  title = title.replaceAll(RegExp(r'[\s\-–:,]+$'), '').trim();
  if (title.isEmpty) title = text;
  return MediaGuess(title, year: year, season: season, episode: episode);
}

final RegExp _personalVideo = RegExp(
  r'^(vid|img|pxl|mvimg|video|screen[ _-]?record(ing)?|screenrecorder|record|whatsapp video|'
  r'signal|telegram|snapchat|inshot|capcut|trim|dji|gopr|gx|mov|clip)[ _-]?\d|^\d{6,}|^[0-9a-f]{16,}',
  caseSensitive: false,
);

/// Camera recordings, screen recordings and chat downloads: not worth an
/// automatic subtitle search.
bool looksLikePersonalVideo(String fileName) {
  final name = fileName.split(RegExp(r'[/\\]')).last.trim();
  return _personalVideo.hasMatch(name);
}

/// Languages OpenSubtitles offers, by its codes.
const Map<String, String> kSubtitleLanguages = {
  'en': 'English',
  'hi': 'Hindi',
  'bn': 'Bengali',
  'ta': 'Tamil',
  'te': 'Telugu',
  'ml': 'Malayalam',
  'kn': 'Kannada',
  'mr': 'Marathi',
  'ur': 'Urdu',
  'ar': 'Arabic',
  'es': 'Spanish',
  'fr': 'French',
  'de': 'German',
  'it': 'Italian',
  'pt-pt': 'Portuguese',
  'pt-br': 'Portuguese (Brazil)',
  'ru': 'Russian',
  'uk': 'Ukrainian',
  'pl': 'Polish',
  'nl': 'Dutch',
  'sv': 'Swedish',
  'no': 'Norwegian',
  'da': 'Danish',
  'fi': 'Finnish',
  'el': 'Greek',
  'tr': 'Turkish',
  'fa': 'Persian',
  'he': 'Hebrew',
  'id': 'Indonesian',
  'ms': 'Malay',
  'th': 'Thai',
  'vi': 'Vietnamese',
  'ja': 'Japanese',
  'ko': 'Korean',
  'zh-cn': 'Chinese (simplified)',
  'zh-tw': 'Chinese (traditional)',
  'cs': 'Czech',
  'hu': 'Hungarian',
  'ro': 'Romanian',
  'bg': 'Bulgarian',
  'hr': 'Croatian',
  'sr': 'Serbian',
};

String languageName(String code) {
  final c = code.toLowerCase();
  return kSubtitleLanguages[c] ?? kSubtitleLanguages[c.split('-').first] ?? code.toUpperCase();
}

/// Default languages from the device locale, e.g. "hi_IN" → [hi, en].
List<String> defaultLanguages(String localeName) {
  final parts = localeName.toLowerCase().split(RegExp(r'[_\-.@]'));
  var code = parts.isEmpty ? 'en' : parts.first;
  if (code == 'pt') code = parts.length > 1 && parts[1] == 'br' ? 'pt-br' : 'pt-pt';
  if (code == 'zh') code = parts.length > 1 && (parts[1] == 'tw' || parts[1] == 'hk' || parts[1] == 'hant') ? 'zh-tw' : 'zh-cn';
  if (code == 'nb' || code == 'nn') code = 'no';
  if (!kSubtitleLanguages.containsKey(code)) return const ['en'];
  return code == 'en' ? const ['en'] : [code, 'en'];
}

const Map<String, List<String>> _isoAliases = {
  'en': ['eng'],
  'hi': ['hin'],
  'bn': ['ben'],
  'ta': ['tam'],
  'te': ['tel'],
  'ml': ['mal'],
  'kn': ['kan'],
  'mr': ['mar'],
  'ur': ['urd'],
  'ar': ['ara'],
  'es': ['spa'],
  'fr': ['fre', 'fra'],
  'de': ['ger', 'deu'],
  'it': ['ita'],
  'pt-pt': ['por', 'pt'],
  'pt-br': ['por', 'pob', 'pt'],
  'ru': ['rus'],
  'uk': ['ukr'],
  'pl': ['pol'],
  'nl': ['dut', 'nld'],
  'sv': ['swe'],
  'no': ['nor', 'nob', 'nno', 'nb'],
  'da': ['dan'],
  'fi': ['fin'],
  'el': ['gre', 'ell'],
  'tr': ['tur'],
  'fa': ['per', 'fas'],
  'he': ['heb'],
  'id': ['ind'],
  'ms': ['may', 'msa'],
  'th': ['tha'],
  'vi': ['vie'],
  'ja': ['jpn'],
  'ko': ['kor'],
  'zh-cn': ['chi', 'zho', 'chs', 'zh', 'zh-hans'],
  'zh-tw': ['chi', 'zho', 'cht', 'zh', 'zh-hant'],
  'cs': ['cze', 'ces'],
  'hu': ['hun'],
  'ro': ['rum', 'ron'],
  'bg': ['bul'],
  'hr': ['hrv'],
  'sr': ['srp'],
};

/// Whether an embedded track's language tag ("eng", "en", "en-US") is [code].
bool languageMatches(String? trackLanguage, String code) {
  if (trackLanguage == null || trackLanguage.isEmpty) return false;
  final t = trackLanguage.toLowerCase().replaceAll('_', '-');
  final c = code.toLowerCase();
  if (t == c || t.split('-').first == c.split('-').first) return true;
  return (_isoAliases[c] ?? const <String>[]).contains(t);
}

/// One subtitle file from a search.
class SubtitleResult {
  const SubtitleResult({
    required this.fileId,
    required this.fileName,
    required this.language,
    this.release = '',
    this.downloads = 0,
    this.rating = 0,
    this.hashMatch = false,
    this.hearingImpaired = false,
    this.machineTranslated = false,
    this.aiTranslated = false,
    this.trusted = false,
    this.title,
    this.year,
    this.season,
    this.episode,
  });

  final int fileId;
  final String fileName;
  final String language;
  final String release;
  final int downloads;
  final double rating;

  /// Made for this exact file (OpenSubtitles "moviehash" match).
  final bool hashMatch;
  final bool hearingImpaired;
  final bool machineTranslated;
  final bool aiTranslated;
  final bool trusted;
  final String? title;
  final int? year;
  final int? season;
  final int? episode;

  String get label => release.isNotEmpty ? release : fileName;

  /// Parses a /subtitles response. Entries without a file are skipped.
  static List<SubtitleResult> parseSearch(Object? json) {
    final data = json is Map ? json['data'] : null;
    if (data is! List) return const [];
    final out = <SubtitleResult>[];
    for (final entry in data) {
      if (entry is! Map) continue;
      final a = entry['attributes'];
      if (a is! Map) continue;
      final files = a['files'];
      if (files is! List || files.isEmpty || files.first is! Map) continue;
      final file = files.first as Map;
      final fileId = _toInt(file['file_id']);
      if (fileId == null) continue;
      final feature = a['feature_details'] is Map ? a['feature_details'] as Map : const <String, Object?>{};
      out.add(SubtitleResult(
        fileId: fileId,
        fileName: (file['file_name'] ?? '').toString(),
        language: (a['language'] ?? '').toString().toLowerCase(),
        release: (a['release'] ?? '').toString().trim(),
        downloads: _toInt(a['download_count']) ?? 0,
        rating: _toDouble(a['ratings']) ?? 0,
        hashMatch: a['moviehash_match'] == true,
        hearingImpaired: a['hearing_impaired'] == true,
        machineTranslated: a['machine_translated'] == true,
        aiTranslated: a['ai_translated'] == true,
        trusted: a['from_trusted'] == true,
        title: (feature['title'] ?? feature['movie_name'])?.toString(),
        year: _toInt(feature['year']),
        season: _toInt(feature['season_number']),
        episode: _toInt(feature['episode_number']),
      ));
    }
    return out;
  }

  static int? _toInt(Object? v) => v is num ? v.toInt() : (v is String ? int.tryParse(v) : null);
  static double? _toDouble(Object? v) => v is num ? v.toDouble() : (v is String ? double.tryParse(v) : null);
}

/// Best first: exact file matches, then the order of [languages], then
/// human translations, trusted uploaders and popularity. Duplicate files are dropped.
List<SubtitleResult> rankResults(Iterable<SubtitleResult> results, List<String> languages) {
  final seen = <int>{};
  final unique = <SubtitleResult>[
    for (final r in results)
      if (seen.add(r.fileId)) r,
  ];
  int languageRank(SubtitleResult r) {
    final i = languages.indexWhere((l) => l.toLowerCase() == r.language);
    return i < 0 ? languages.length : i;
  }

  int flag(bool v) => v ? 1 : 0;
  unique.sort((a, b) {
    var c = flag(b.hashMatch) - flag(a.hashMatch);
    if (c != 0) return c;
    c = languageRank(a) - languageRank(b);
    if (c != 0) return c;
    c = flag(a.machineTranslated || a.aiTranslated) - flag(b.machineTranslated || b.aiTranslated);
    if (c != 0) return c;
    c = flag(b.trusted) - flag(a.trusted);
    if (c != 0) return c;
    return b.downloads.compareTo(a.downloads);
  });
  return unique;
}

/// The result to download without asking: an exact match for the file, in
/// one of [languages], made by a person. Null when there is none.
SubtitleResult? automaticPick(List<SubtitleResult> ranked, List<String> languages) {
  for (final r in ranked) {
    if (!r.hashMatch) return null; // ranked: exact matches come first
    if (r.machineTranslated || r.aiTranslated) continue;
    if (languages.any((l) => l.toLowerCase() == r.language)) return r;
  }
  return null;
}

/// A file name that is safe on every platform and keeps a subtitle extension.
String safeSubtitleFileName(int fileId, String fileName) {
  var stem = fileName.trim();
  var ext = 'srt';
  final dot = stem.lastIndexOf('.');
  if (dot > 0) {
    final candidate = stem.substring(dot + 1).toLowerCase();
    if (const {'srt', 'ass', 'ssa', 'vtt', 'sub', 'smi', 'txt'}.contains(candidate)) {
      ext = candidate == 'txt' ? 'srt' : candidate;
      stem = stem.substring(0, dot);
    }
  }
  stem = stem.replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_').replaceAll(RegExp(r'_+'), '_');
  stem = stem.replaceAll(RegExp(r'^[._-]+|[._-]+$'), '');
  if (stem.length > 80) stem = stem.substring(0, 80);
  return stem.isEmpty ? '$fileId.$ext' : '${fileId}_$stem.$ext';
}
