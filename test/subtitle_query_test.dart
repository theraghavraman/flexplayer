import 'package:flutter_test/flutter_test.dart';
import 'package:flexplayer/subtitles/opensubtitles.dart';
import 'package:flexplayer/subtitles/subtitle_query.dart';

void main() {
  test('titles, years and episodes from file names', () {
    void check(String file, String title, {int? year, int? season, int? episode}) {
      final g = guessFromFileName(file);
      expect(g.title, title, reason: file);
      expect(g.year, year, reason: file);
      expect(g.season, season, reason: file);
      expect(g.episode, episode, reason: file);
    }

    check('The.Matrix.1999.1080p.BluRay.x264-GRP.mkv', 'The Matrix', year: 1999);
    check('Breaking.Bad.S02E05.720p.HDTV.x264.mkv', 'Breaking Bad', season: 2, episode: 5);
    check('[SubsPlease] Frieren - 12 (1080p) [ABCD1234].mkv', 'Frieren', episode: 12);
    check('Inception (2010).mp4', 'Inception', year: 2010);
    check('Game of Thrones 1x03 The Lord of Bones.avi', 'Game of Thrones', season: 1, episode: 3);
    check('the_office_s05e14.mp4', 'the office', season: 5, episode: 14);
    check('2012.2009.1080p.mkv', '2012', year: 2009);
    check('1917.mkv', '1917');
    check('Movie Name (2019) [1080p] [WEBRip] [5.1] [YTS.MX].mp4', 'Movie Name', year: 2019);
    check('Pathaan.2023.Hindi.1080p.WEB-DL.x264.mkv', 'Pathaan', year: 2023);
    check("Charlotte's.Web.2006.720p.mkv", "Charlotte's Web", year: 2006);
    check('/storage/emulated/0/Movies/Dune.Part.Two.2024.2160p.UHD.BluRay.mkv', 'Dune Part Two', year: 2024);
    check('Interstellar.mkv', 'Interstellar');

    expect(guessFromFileName('[SubsPlease] Frieren - 12 (1080p).mkv').query, 'Frieren 12');
    expect(guessFromFileName('Breaking.Bad.S02E05.mkv').query, 'Breaking Bad');
  });

  test('camera and chat videos are not searched automatically', () {
    for (final name in [
      'VID_20231201_123456.mp4',
      'PXL_20240101_101010.mp4',
      'Screenrecorder-2024-01-01.mp4',
      'WhatsApp Video 2024-01-01 at 10.00.00.mp4',
      '20240101_101010.mp4',
      'GX010123.MP4',
    ]) {
      expect(looksLikePersonalVideo(name), isTrue, reason: name);
    }
    for (final name in ['The.Matrix.1999.mkv', 'Interstellar.mkv', 'Rec 2 (2009).mkv']) {
      expect(looksLikePersonalVideo(name), isFalse, reason: name);
    }
  });

  test('languages', () {
    expect(defaultLanguages('en_US'), ['en']);
    expect(defaultLanguages('hi_IN'), ['hi', 'en']);
    expect(defaultLanguages('pt_BR'), ['pt-br', 'en']);
    expect(defaultLanguages('zh_TW'), ['zh-tw', 'en']);
    expect(defaultLanguages('C'), ['en']);
    expect(languageName('en'), 'English');
    expect(languageName('pt-BR'), 'Portuguese (Brazil)');
    expect(languageMatches('eng', 'en'), isTrue);
    expect(languageMatches('en-US', 'en'), isTrue);
    expect(languageMatches('hin', 'hi'), isTrue);
    expect(languageMatches('ger', 'de'), isTrue);
    expect(languageMatches('spa', 'en'), isFalse);
    expect(languageMatches(null, 'en'), isFalse);
  });

  final sample = {
    'total_count': 4,
    'data': [
      {
        'id': '1',
        'type': 'subtitle',
        'attributes': {
          'language': 'en',
          'download_count': 900,
          'ratings': 8.5,
          'hearing_impaired': false,
          'from_trusted': false,
          'ai_translated': false,
          'machine_translated': false,
          'moviehash_match': false,
          'release': 'The.Matrix.1999.720p',
          'feature_details': {'title': 'The Matrix', 'year': 1999},
          'files': [
            {'file_id': 101, 'file_name': 'The.Matrix.1999.720p.srt'},
          ],
        },
      },
      {
        'id': '2',
        'attributes': {
          'language': 'en',
          'download_count': 50,
          'moviehash_match': true,
          'release': 'The.Matrix.1999.1080p.BluRay',
          'files': [
            {'file_id': 102, 'file_name': 'matrix.srt'},
          ],
        },
      },
      {
        'id': '3',
        'attributes': {
          'language': 'hi',
          'download_count': 5000,
          'machine_translated': true,
          'files': [
            {'file_id': 103, 'file_name': 'matrix.hi.srt'},
          ],
        },
      },
      {
        'id': '4',
        'attributes': {'language': 'en', 'files': []},
      },
    ],
  };

  test('search results parse and rank', () {
    final results = SubtitleResult.parseSearch(sample);
    expect(results.map((r) => r.fileId), [101, 102, 103]);
    expect(results.first.title, 'The Matrix');
    expect(results.first.rating, 8.5);
    expect(results[1].hashMatch, isTrue);
    expect(results[1].label, 'The.Matrix.1999.1080p.BluRay');

    final ranked = rankResults([...results, results.first], ['hi', 'en']);
    expect(ranked.map((r) => r.fileId), [102, 103, 101]);
    expect(automaticPick(ranked, ['en'])?.fileId, 102);
    expect(automaticPick(rankResults(results.where((r) => !r.hashMatch), ['en']), ['en']), isNull);
    expect(SubtitleResult.parseSearch({'data': 'nope'}), isEmpty);
    expect(SubtitleResult.parseSearch(null), isEmpty);
  });

  test('subtitle file names are safe', () {
    expect(safeSubtitleFileName(5, 'The Matrix (1999).srt'), '5_The_Matrix_1999.srt');
    expect(safeSubtitleFileName(6, 'subs.ASS'), '6_subs.ass');
    expect(safeSubtitleFileName(7, '../../etc/passwd'), '7_etc_passwd.srt');
    expect(safeSubtitleFileName(8, ''), '8.srt');
    expect(safeSubtitleFileName(9, 'notes.txt'), '9_notes.srt');
  });

  test('OpenSubtitles query strings are sorted and lower-case', () {
    expect(
      OpenSubtitlesClient.searchQuery(
        query: 'The Matrix',
        year: 1999,
        moviehash: '8E245D9679D31E12',
        languages: ['hi', 'EN', 'en'],
      ),
      'languages=en,hi&moviehash=8e245d9679d31e12&query=the+matrix&year=1999',
    );
    expect(
      OpenSubtitlesClient.searchQuery(query: 'Breaking Bad', season: 2, episode: 5, languages: ['pt-br']),
      'episode_number=5&languages=pt-br&query=breaking+bad&season_number=2',
    );
    expect(OpenSubtitlesClient.normalizeHost('https://vip-api.opensubtitles.com/api/v1/'), 'vip-api.opensubtitles.com');
    expect(OpenSubtitlesClient.normalizeHost('evil.example.com'), 'api.opensubtitles.com');
    expect(OpenSubtitlesClient.normalizeHost(null), 'api.opensubtitles.com');
  });
}
