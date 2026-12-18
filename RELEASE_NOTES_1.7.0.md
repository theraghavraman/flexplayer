# FlexPlayer 1.7.0 (+11)

A new look across the library, settings, media servers and player controls, deleting videos and music on Android, plus reliability fixes and Ctrl shortcuts on Windows.

## Downloads

| Platform | File |
|---|---|
| Android, most phones (64-bit ARM) | `FlexPlayer-v1.7.0-android-arm64-v8a.apk` |
| Android, older 32-bit phones | `FlexPlayer-v1.7.0-android-armeabi-v7a.apk` |
| Android, emulators / x86 Chromebooks | `FlexPlayer-v1.7.0-android-x86_64.apk` |
| macOS (Apple Silicon and Intel) | `FlexPlayer-v1.7.0-macOS.dmg` or `FlexPlayer-v1.7.0-macOS.zip` |
| Windows 10/11, 64-bit, installer | `FlexPlayer-v1.7.0-windows-x64-setup.exe` |
| Windows 10/11, 64-bit, portable | `FlexPlayer-v1.7.0-windows-x64.zip` |

- **Android:** signed with the same key as 1.6.0, so it installs over 1.6.x.
- **macOS:** not notarized. On first launch, open System Settings → Privacy & Security and choose **Open Anyway**.
- **Windows:** not code-signed. If SmartScreen warns, choose **More info → Run anyway**.

## Changes

| Area | Change | Where |
|---|---|---|
| Design system | One theme for the whole app: a deep blue-black canvas, stepped surfaces, one warm orange accent with a gradient for main actions, rounded shapes, consistent type sizes and weights, smoother page transitions. Theme text styles now carry real font sizes (AppBar titles had fallen back to 14). | `lib/app_theme.dart`, `lib/flex_widgets.dart` |
| Library home | Search bar always in view; shortcut tiles for Open files, Network stream and Media servers; Continue watching as large cards with a play button and progress line; folder cards with cover art on wide windows; "N new" badges; warm glow behind the header. | `lib/library/library_view.dart` |
| Folder and playlist pages | Large title, gradient **Play all** plus a new **Shuffle** button, quality tags (4K, 1080p), rounded thumbnails with a gradient progress line. | `lib/library/library_view.dart` |
| Empty, error and permission states | One clear layout with an icon, a short explanation and one main action (Allow access, Try again, Open files); loading shows placeholder shapes instead of a spinner. | `lib/library/library_view.dart`, `lib/flex_widgets.dart` |
| Settings | Grouped cards with coloured icons, an app card with the version on top, a Diagnostics group; the stray ⋮ symbol in help text is now written as "More menu". | `lib/settings_page.dart` |
| Media servers | Gradient Search button, servers grouped in a card, clear empty and error states. | `lib/network/network_page.dart` |
| Player controls | Gradient play/pause button on Android and desktop, larger previous/next, darker overlay so controls read over bright video, bolder title, gradient seek bar with a ringed knob, tabular time digits. Sheets have bolder titles and tinted selected rows. | `lib/main.dart`, `lib/play_pause_orb.dart`, `lib/seek_bar.dart` |
| Windows and Linux shortcuts | Ctrl equivalents of the Mac menu: Ctrl+O / Ctrl+Shift+O open and add, Ctrl+N stream, Ctrl+Shift+N media servers, Ctrl+, settings, Ctrl+Shift+L library, Ctrl+P play/pause, Ctrl+←/→ previous/next, Ctrl+Shift+←/→ chapters, Ctrl+[ ] 0 speed, Ctrl+L playlist, Ctrl+D / Ctrl+Shift+D bookmarks, Ctrl+R A-B repeat, Ctrl+Shift+E screenshot, Ctrl+T keep on top (Windows). Ignored while typing. | `lib/main.dart` (`_ctrlShortcut`) |
| Delete on Android (new) | Videos and music can now be deleted from the device: long-press an item (or open its More menu), choose **Delete**, confirm. Android 11 and newer then show their own "Allow FlexPlayer to delete" dialog; Android 10 asks for files another app made; Android 9 and older ask once for storage write access. Deleted files also leave favorites, playlists, Continue watching and bookmarks. Files opened from outside the library have no Delete button. Desktop has no Delete; use the system file manager. | `MainActivity.kt` (`deleteMedia`), `AndroidManifest.xml`, `lib/library/media_source.dart`, `lib/library/library_view.dart`, `lib/library/library_store.dart` |
| Faster large libraries | Sorting by name and searching no longer copy every file name on each comparison or keystroke (about twice as fast on a 20,000-file library in tests), and Continue watching checks only saved resume points instead of every file on each redraw. The order of results is unchanged. | `lib/library/library_model.dart`, `lib/library/library_view.dart` |
| Error log (fix) | Trimming an over-size log could fail on non-English text, so the log grew without limit. It now trims by bytes and starts at a whole entry. | `lib/error_log.dart` |
| Library cache (fix) | A damaged saved scan no longer stops the library from loading; the bad entries are skipped. Removing a playlist item at a stale position is ignored, and hiding a folder twice keeps one entry. | `lib/library/library_store.dart` |
| Seek from media keys (fix) | A seek command from the system media controls is kept inside the video's length. | `lib/main.dart` |
| Media server search (fix) | If discovery fails, the Search button comes back instead of staying disabled. | `lib/network/network_page.dart` |
| Version | One version constant in `lib/version.dart`, used by the app and the OpenSubtitles user agent (which still said 1.1.0). A test checks it matches `pubspec.yaml`. | `lib/version.dart`, `lib/subtitles/opensubtitles.dart`, `test/version_test.dart` |

## Validation

- `flutter analyze`: no errors or warnings (only the framework's notice that `material.dart` is moving to `material_ui`).
- `flutter test`: 84 tests pass (75 before, plus tests for the error log trim, damaged cache, stale playlist removal, duplicate hide, the version check, two for deleting and two for name order and large-library speed).
- Host QA: `qa/config_checks.py`, `qa/library_subtitle_checks.py` (25 checks) and `qa/verify_media_fixtures.py` pass. GitHub Actions then built Android, macOS and Windows from this code and ran the Kotlin and Swift suites, the APK architecture and signing checks and the APK security audit; all passed. Deleting on Android has not yet been tried on a phone.
- Before and after screenshots of seven screens, rendered with the real fonts: `screenshots/compare/`. To render again: `flutter test screenshots/screens_test.dart --update-goldens --dart-define=SHOT_DIR=after`.
