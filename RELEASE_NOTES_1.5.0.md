# FlexPlayer 1.5.0 (+8)

Milestone 1.5 of the expanded QA audit, "library and connectivity".

## Changes

| Area | Change | Where |
|---|---|---|
| Library index | The last scan is saved and shown at once on launch; the fresh scan replaces it. On the Mac each folder's modification time is kept: unchanged folders are not listed again. Caps raised to 100,000 files / 20,000 folders. | `lib/library/library_store.dart` (`scanMediaFolders`, `LibraryCache`) |
| Scale | 10,000 files in 200 folders: full scan 96 ms, unchanged rescan 7 ms (0 folders read), one added + one deleted file re-read only those 2 folders. Cache decoded off the UI thread. | `test/library_store_test.dart` |
| Music | Videos / Music switch. Android lists MediaStore audio (music permission asked separately on Android 13+, also for people upgrading who already allowed videos); the Mac scans Music too. Audio plays with a music screen. | `MainActivity.kt` `scanMedia`, `requestAudioPermission`; `library_view.dart` |
| Favorites | Star from a file's details or the player; a Favorites row on the home screen. | `LibraryStore` |
| Playlists | Create, add to, rename, delete, remove items; play all. From details, a folder, the player queue or a network folder; may mix files and streams. | `playlist_dialog.dart`, `library_view.dart` |
| Folders | Hide a folder (⋮ in the folder); show it again in Settings. Mac: add watched folders. Rebuild the library. | `settings_page.dart` |
| Network servers | DLNA / UPnP media servers: SSDP discovery, add by address (description URL or host:port), ContentDirectory browsing (paged), play a folder as a playlist. | `lib/network/dlna.dart`, `network_page.dart` |
| Streams | Recent and saved streams in Open network stream; passwords hidden on screen; reconnect options for network streams (`reconnect`, `reconnect_streamed`, `reconnect_on_network_error`, `reconnect_delay_max=10`, `network-timeout=20`). | `main.dart` |
| Privacy | Remember history on/off, clear watch history, delete bookmarks, remember streams on/off, opt-in on-device error log (copy / clear). | `settings_page.dart`, `error_log.dart` |
| Secrets | OpenSubtitles API key and token: Mac Keychain (generic password, service "FlexPlayer"); Android Keystore AES-256-GCM key, ciphertext in private storage. Old plain values migrate and are deleted. | `secure_store.dart`, Swift `Keychain`, Kotlin `secureWrite` |

New Android permission: `READ_MEDIA_AUDIO`. Mac Info.plist: `NSLocalNetworkUsageDescription` (macOS asks before an app talks to devices on the local network). New pub dependency: `xml` (pure Dart).

## Fixed while testing

- Browse requests were sent chunked; servers that only read Content-Length (minidlna, many NAS) saw an empty request and returned the root folder again. Fixed, and the test server now refuses chunked requests like those servers.

## Verification

- `flutter analyze`: no errors or warnings. `flutter test test`: 67 passed (new: incremental scan incl. 10,000 files, cache, store, streams, DLNA parsing, add by address and SSDP discovery against a fake server, error log, secret migration). Host QA suites 18/8/14/25/15 and the audit edge test 4/4 pass. Logs in `qa/results/v1.5.0/`.
- Mac app: Videos/Music switch (155 tracks in 9 folders), favorite, playlist from a folder, playlist page, music screen while playing, network server discovered over SSDP, browsed (Videos, Music), played a video over HTTP with chapters; server stopped, seek past the buffer, server restarted → playback continued (reconnect); Settings (add/remove watched folder via the folder picker, privacy switches, error log); OpenSubtitles key stored in the Keychain (attribute check only), absent from preferences, read back, deleted on clearing; library cache written.
- Android emulator (API 36): music permission asked from the Music view, music listed; network server discovered and browsed, audio played from it; API key stored as AES-GCM ciphertext in private storage (checked as root on the test image), absent from plain preferences, decrypted after restart.

## Not verified / not done

- Real NAS / Plex / Jellyfin servers (tested with the included `qa/dlna_test_server.py`).
- After a future update of this ad-hoc-signed Mac app, macOS may ask once to let FlexPlayer use its Keychain item ("Always Allow").
- macOS may ask for Local Network access the first time the network page searches.
- Not in this build: casting (Chromecast / AirPlay / DLNA "play to"), SMB / SFTP shares (the bundled FFmpeg is built without the smb and sftp protocols; mount the share in Finder and add it as a folder instead), crash reports sent off the device (only the local log), a SQLite index (Android uses MediaStore; the Mac uses the folder index above), thumbnails on the Mac.
