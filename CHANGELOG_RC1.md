# FlexPlayer 1.7.1 release candidate 1: changelog

Engineering changes on top of the 1.7.0+11 snapshot, released as 1.7.1+12.
None of this has been compiled yet; see `QA_REPORT_RC1.md`.

## Playback
- A finished episode no longer resumes near its end. When a playlist moves to
  the next file (auto-advance, Next, a seek past the end), the previous file's
  last position is saved; before, the 5-second save throttle could skip it.
- A-B repeat, zoom, chapters and bookmarks are reset when a new file opens and
  when the player closes. Before, a live stream (no duration) kept the previous
  file's A-B loop and zoom.
- The seek-preview engine can no longer be left running after the player closes
  during a preview.
- Lock screen / Now Playing: the position updates at once after a seek while
  paused, and after a speed change.

## Android
- Audio focus: no playing over a phone call when focus is refused; a temporary
  focus loss now really drops focus, so Play asks again; regaining focus no
  longer restarts a video you paused yourself after the interruption.
- The media notification no longer sticks when a video is opened and closed at once.
- Picking a subtitle file copies it off the UI thread (no freeze on cloud
  files), refuses files over 20 MB and leaves no partial copy.
- Thumbnails are written under a temporary name, so a full disk cannot leave a
  broken thumbnail that is served forever.
- A stream opened from another app is titled by its file name or host, never by
  the full address (which could contain a password).
- Android backup and device-to-device transfer of app data are turned off
  (`allowBackup=false`, `data_extraction_rules.xml`). Settings can hold stream
  addresses with passwords, watch history and the error log. Reversible if you
  prefer backups.

## Library
- A folder that cannot be read (permission not yet granted, a share that
  dropped) is retried on the next scan instead of being remembered as empty.
- A scan asked for while another runs (folder added, Rebuild, access granted,
  file deleted, app resumed) now runs again, so the newer state wins. Rebuild
  the library really rebuilds even mid-scan.
- Desktop scans no longer check watched folders on the UI thread (no freeze on
  an offline network share).
- Android 14 "selected videos only": the saved library is no longer shown at
  launch, so videos you stopped sharing do not appear.
- Two cache saves can no longer interleave into a damaged cache.
- Removing a playlist row twice quickly no longer removes the next item.
- Deleting a file also forgets its downloaded-subtitle list.

## Subtitles and network
- Downloaded subtitles are written under a temporary name and renamed, so an
  interrupted download is never re-applied as a truncated file.
- A 401 from OpenSubtitles keeps your sign-in unless a guest download works
  (a bad API key also returns 401).
- Passwords in stream addresses are hidden even with special or percent-encoded
  characters (Recent, titles, lock screen).
- The on-device error log removes passwords, query strings, the private
  loopback stream address and home/storage folders before writing.
- DLNA: a search answer may only point to the device that answered or a
  private/link-local address; folder browsing stops at the limit and when the
  folder is closed; a NaN/Infinity duration no longer breaks a folder.

## Tests and QA
- `test/release_hardening_test.dart`: 11 regression tests for the fixes above.
- `integration_test/subtitle_test.dart` + `qa/subtitle_fixtures.py`: embedded
  SRT and external SRT/WebVTT/ASS with Unicode cues at known times, seeks both
  ways, +1 s offset, track off, 2× speed, recovery after an unreadable file.
  Added to the Deep platform tests workflow.
- `qa/check_16kb.py` (+ self-test): static 16 KB ELF and ZIP alignment of
  every 64-bit native library in the APKs; runs in the build workflow as a warning.
- `qa/config_checks.py`: checks that Android backup stays off.
