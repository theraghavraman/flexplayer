#!/usr/bin/env python3
"""Cross-checks for FlexPlayer 1.1.0 without a Dart SDK: re-implements the
OpenSubtitles hash and the file-name parser (reading the regular expressions
from lib/subtitles/subtitle_query.dart) and asserts the values the Dart unit
tests expect. Run: python3 qa/library_subtitle_checks.py"""
import pathlib, re, struct

root = pathlib.Path(__file__).resolve().parents[1]
src = (root / 'lib/subtitles/subtitle_query.dart').read_text()
A = re.ASCII


def dart_regex(name):
    m = re.search(r"final RegExp " + name + r" = RegExp\(\n?\s*((?:r'.*',?\s*\n?)+)", src)
    return ''.join(re.findall(r"r'(.*?)'(?:,|\n|\))", m.group(1)))


def simple(name):
    return re.search(r"final RegExp " + name + r" = RegExp\(r'(.*?)'\);", src).group(1)


bracketed = re.compile(simple('_bracketed'), A)
paren_year = re.compile(simple('_parenYear'), A)
parens = re.compile(simple('_parens'), A)
season_ep = re.compile(simple('_seasonEpisode'), A)
cross_ep = re.compile(simple('_crossEpisode'), A)
anime_ep = re.compile(simple('_animeEpisode'), A)
year_re = re.compile(simple('_year'), A)
release_tag = re.compile(dart_regex('_releaseTag'), A | re.I)
personal = re.compile(dart_regex('_personalVideo'), A | re.I)


def guess(file_name):
    name = re.split(r'[/\\]', file_name)[-1]
    dot = name.rfind('.')
    if dot > 0 and len(name) - dot <= 6:
        name = name[:dot]
    year = None
    py = paren_year.search(name)
    if py:
        year = int(py.group(1))
    name = bracketed.sub(' ', name)
    text = re.sub(r'\s+', ' ', re.sub(r'[._]+', ' ', parens.sub(' ', name))).strip() or name.strip()
    season = episode = None
    cut = len(text)
    se = season_ep.search(text) or cross_ep.search(text)
    if se:
        season, episode, cut = int(se.group(1)), int(se.group(2)), se.start()
    else:
        an = anime_ep.search(text)
        if an and an.start() > 0:
            episode, cut = int(an.group(1)), an.start()
    if season is None and episode is None:
        for ym in year_re.finditer(text):
            if ym.start() == 0:
                continue
            year = year if year is not None else int(ym.group(1))
            cut = ym.start()
            break
    tg = release_tag.search(text)
    if tg and 0 < tg.start() < cut:
        cut = tg.start()
    title = re.sub(r'[\s\-–:,]+$', '', text[:cut].strip()).strip() or text
    return title, year, season, episode


def movie_hash(data):
    h = len(data)
    for block in (data[:65536], data[-65536:]):
        for (v,) in struct.iter_unpack('<Q', block):
            h = (h + v) & 0xFFFFFFFFFFFFFFFF
    return '%016x' % h


checks = 0


def check(name, got, want):
    global checks
    assert got == want, f'{name}: got {got!r}, want {want!r}'
    checks += 1
    print('PASS', name)


for file, want in [
    ('The.Matrix.1999.1080p.BluRay.x264-GRP.mkv', ('The Matrix', 1999, None, None)),
    ('Breaking.Bad.S02E05.720p.HDTV.x264.mkv', ('Breaking Bad', None, 2, 5)),
    ('[SubsPlease] Frieren - 12 (1080p) [ABCD1234].mkv', ('Frieren', None, None, 12)),
    ('Inception (2010).mp4', ('Inception', 2010, None, None)),
    ('Game of Thrones 1x03 The Lord of Bones.avi', ('Game of Thrones', None, 1, 3)),
    ('the_office_s05e14.mp4', ('the office', None, 5, 14)),
    ('2012.2009.1080p.mkv', ('2012', 2009, None, None)),
    ('1917.mkv', ('1917', None, None, None)),
    ('Movie Name (2019) [1080p] [WEBRip] [5.1] [YTS.MX].mp4', ('Movie Name', 2019, None, None)),
    ('Pathaan.2023.Hindi.1080p.WEB-DL.x264.mkv', ('Pathaan', 2023, None, None)),
    ("Charlotte's.Web.2006.720p.mkv", ("Charlotte's Web", 2006, None, None)),
    ('/storage/emulated/0/Movies/Dune.Part.Two.2024.2160p.UHD.BluRay.mkv', ('Dune Part Two', 2024, None, None)),
    ('Interstellar.mkv', ('Interstellar', None, None, None)),
]:
    check(f'guess {file}', guess(file), want)

for name, want in [
    ('VID_20231201_123456.mp4', True), ('PXL_20240101_101010.mp4', True), ('Screenrecorder-2024-01-01.mp4', True),
    ('WhatsApp Video 2024-01-01 at 10.00.00.mp4', True), ('20240101_101010.mp4', True), ('GX010123.MP4', True),
    ('The.Matrix.1999.mkv', False), ('Interstellar.mkv', False), ('Rec 2 (2009).mkv', False),
]:
    check(f'personal {name}', bool(personal.search(name)), want)

check('hash patterned 200 kB', movie_hash(bytes((i * 7 + 3) % 256 for i in range(200000))), '60a0df1f5fa2cd40')
check('hash 64 KiB zeros', movie_hash(bytes(65536)), '0000000000010000')
check('hash wraps (128 KiB of 0xff)', movie_hash(b'\xff' * 131072), '000000000001c000')
print(f'{checks} checks passed')
