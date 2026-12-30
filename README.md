# FlexPlayer 1.7.3

A VLC/KMPlayer-class video and music player for **Android, macOS and Windows**, built with Flutter and media_kit (mpv) for local and network playback.

## Download

Get the latest build from the [Releases page](https://github.com/theraghavraman/flexplayer/releases/latest).

| Platform | File | Notes |
|---|---|---|
| Android (most phones) | `FlexPlayer-vX.Y.Z-android-arm64-v8a.apk` | Older 32-bit phones: `armeabi-v7a`; emulators/Chromebooks: `x86_64`. Allow installs from your browser or file manager when asked. |
| macOS (Apple Silicon and Intel) | `FlexPlayer-vX.Y.Z-macOS.dmg` (or `.zip`) | Drag FlexPlayer to Applications. The app is not notarized: on first launch open **System Settings → Privacy & Security** and choose **Open Anyway** ([Apple's guide](https://support.apple.com/en-us/102445)). |
| Windows 10/11 (64-bit) | `FlexPlayer-vX.Y.Z-windows-x64-setup.exe` | Installs for your user without admin rights. Prefer no installer? Use `FlexPlayer-vX.Y.Z-windows-x64.zip` and run `FlexPlayer.exe`. SmartScreen may warn because the app is unsigned: choose **More info → Run anyway**. |

Release APKs are signed with the same FlexPlayer key from 1.6.0 on, so later versions install over earlier ones. APKs built before 1.6.0 used a different key: uninstall that copy once before installing 1.6.0.

**New in 1.7.3 — smoother 2K, 4K and 8K:** steadier frame timing, smoother 4K AV1 and correct Dolby Vision (profile 5) colours on the Mac, and lighter drawing of large videos on the Mac and Android. See `RELEASE_NOTES_1.7.3.md`.

**New in 1.7.2 — Delete on desktop:** a video's details sheet on Mac and Windows now has Delete, which moves the file to the Trash or Recycle Bin. See `RELEASE_NOTES_1.7.2.md`.

**New in 1.7.1 — reliability and privacy:** resume points, audio focus during calls, scans that no longer lose changes, safer subtitle downloads and file picks, passwords hidden in titles and the error log, no Android backup of app data, and a Licenses page. See `RELEASE_NOTES_1.7.1.md`; test evidence and open checks are in `QA_REPORT_RC1.md` and `release/`.

**New in 1.7.0 — a new look:** a redesigned library, settings, media server and player screens with one consistent theme, clearer empty and error states, Shuffle on folders and playlists, deleting videos and music on Android, Ctrl shortcuts on Windows, and fixes for the error log, a damaged library cache and media-key seeking. See `RELEASE_NOTES_1.7.0.md` and the before/after pictures in `screenshots/compare/`.

**New in 1.6.0 — Windows:** a native Windows app with file and folder pickers, drag and drop, "Open with", keep-on-top, and the OpenSubtitles key and sign-in kept in Windows Credential Manager. See `RELEASE_NOTES_1.6.0.md`.

## Releasing (maintainers)

Bump `version:` in `pubspec.yaml` (and `kVersion` in `lib/version.dart`; `test/version_test.dart` checks they match), add `RELEASE_NOTES_X.Y.Z.md`, push to `main`, then push a tag `vX.Y.Z`. The **Build FlexPlayer** workflow builds all three platforms and publishes the release with the APKs, the Mac disk image and zip, and the Windows installer and zip. Android signing uses the repository secrets `ANDROID_KEYSTORE_B64` (base64 PKCS12 keystore, alias `flexplayer`) and `ANDROID_KEYSTORE_PASSWORD`.

**New in 1.5.0 — library and connectivity**

- **Instant, incremental library.** The last scan is shown at once on launch while a fresh one runs. On the Mac only changed folders are read again (10,000 files: full scan 96 ms, unchanged rescan 7 ms).
- **Music.** A Videos / Music switch: audio files are listed by folder (Android's media index; the Mac's Music, Downloads, Desktop and added folders) and play with a music screen.
- **Favorites and playlists.** Star anything; make playlists from a file's details, a folder ("Add all to a playlist"), the player ("Save the queue as a playlist") or a network folder. Playlists can mix local files and streams.
- **Folders.** Hide folders you never want to see; on the Mac, add folders (a video drive, a NAS share mounted in Finder) to the library.
- **Network media servers (DLNA / UPnP).** NAS drives, routers, Plex, Jellyfin, Emby, Kodi and Windows Media Player are found on the network and browsed folder by folder; or add one by address. Streams reconnect after network drops.
- **Saved and recent streams** in Open network stream; passwords in addresses are hidden on screen.
- **Settings** (library ⋮ → Settings, or ⌘,): watched and hidden folders, rebuild the library, and privacy — remember history or not, clear watch history, delete bookmarks, remember streams or not, and an opt-in error log that stays on the device.
- **Secrets protected.** The OpenSubtitles API key and sign-in token moved from plain settings to the Mac Keychain / the Android Keystore (existing ones migrate automatically).

**Validation:** 67 Flutter tests (incl. a 10,000-file scan, a fake DLNA server with SSDP discovery, secret migration and the error log), the five host QA suites (80 checks) and the audit edge test (4/4) pass. Checked in the Mac app and on the Android emulator against a local test media server (`qa/dlna_test_server.py`); see `RELEASE_NOTES_1.5.0.md`.

**Introduced in 1.4.0 — daily playback**

- **Seek bar with previews and marks.** Hover (Mac) or drag (Android) to see the frame at that point, from a second, muted player; chapter starts, bookmarks and the A-B range are marked on the bar.
- **Chapters, bookmarks, A-B repeat.** Chapter list and next/previous chapter; bookmarks saved per video; A-B repeat that loops a section.
- **Sleep timer.** Pause after 15–90 minutes or at the end of the current video.
- **Equalizer.** Five bands with presets (Bass boost, Clear voice, Treble boost, Cinema, Quiet night) and a custom curve, remembered.
- **Subtitle style.** Size, colour, a dark box behind the text and height above the bottom, remembered (text subtitles; styled ASS files keep their own look).
- **Android:** picture-in-picture (on Home, or from the button), with back 10 s / play-pause / forward 10 s; media notification and lock-screen controls; headset buttons; pauses for calls and when headphones are unplugged and resumes after short interruptions; optional play in background; screen lock; screen rotation lock (auto, landscape, portrait, match video); pinch to zoom.
- **Mac:** Now Playing in Control Center and the media keys; Keep on Top (⌘T); trackpad pinch to zoom; menus and shortcuts for everything above (⌘D bookmark, ⌘R A-B repeat, ⇧⌘←/→ chapters, ⌘, settings).
- Hardware decoding and deinterlacing are remembered.

**1.4.0 validation:** see `RELEASE_NOTES_1.4.0.md`.

**Introduced in 1.3.0 — reliable capture and file opening**

- **Screenshots match the screen.** Rotated videos (phone videos shot upright, or the Rotation setting) are saved the way they are shown, not sideways. Anamorphic DVDs are saved at their display shape (853×480 for a 16:9 DVD).
- **Original-quality capture where the engine allows it.** Where mpv's own PNG writer is available (the Android engine includes one), it writes the frame directly: 16 bits per channel for 10-bit and HDR video, with the colour space tagged, and no large pixel buffer in the app. The macOS engine has no PNG writer, so on the Mac screenshots are 8-bit, as before.
- **Nothing saved wrong or silently.** Every capture is checked (PNG header, size, bit depth, complete file) before it is saved. If the video changes or closes during a capture, nothing is saved and the app says so. If only the screen could be captured, the message says that too.
- **Opening files never drops a request.** Opening, closing and adding to the playlist run one at a time; when several files are opened in quick succession the latest one wins.
- New tests: open queue, PNG checks, frame rotation (Flutter), and a capture probe that runs the real capture code on 4K60, 10-bit HDR, rotated, anamorphic and 8K clips (`qa/capture_probe.dart`, results in `qa/results/v1.3.0/`).

**Validation:** compiled with Flutter 3.50.3 into an Android arm64 APK and an Apple Silicon Mac app. `flutter analyze`: no errors or warnings. 42 Flutter tests, the five host QA suites (80 checks) and the expanded audit's native edge test (4/4) pass. Mac app: capture of 4K, 8K, rotated (file tag and Rotation setting), anamorphic and HDR clips; mid-capture video change; four files opened in a burst. Android emulator (API 36): library, permission prompt, thumbnails, playback, saving to Pictures/FlexPlayer and the screen-capture fallback; the emulator cannot show video (EGL error), so video-frame capture on Android, including the 16-bit path, still needs a real phone. See `RELEASE_NOTES_1.3.0.md`.

**Introduced in 1.2.0 — interface & reliability update**

- Cohesive charcoal/amber theme, direct file/stream/refresh actions, improved folder cards and a two-column wide-window library.
- Responsive playback toolbar with overflow access to every action, inline stream URL validation, clearer settings and playlist selection, and visible details buttons in the video grid.
- Better handling of permission revocation, scan failures, late thumbnail results, and playback/subtitle callbacks after a screen closes.
- Five additional Flutter regression tests; refreshed host QA evidence in `qa/results/v1.2.0/`.

**1.2.0 validation:** 34 Flutter tests, five host QA suites and the audit's edge test passed; see `RELEASE_NOTES_1.2.0.md`.

**Introduced in 1.1.0**

- **Video library, folder by folder.** The app now opens on every video on the device, grouped by the folder it is in (Camera, WhatsApp Video, Telegram, Downloads, SD card folders…). Folders can be sorted, opened as a list or a grid, searched by name, and played as a playlist. Continue watching, resume bars and "new" dots come from the existing playback history. Back returns from the player to the library.
- **Online subtitles.** Subtitles → Online subtitles lets you search OpenSubtitles.com for the video that is playing, by its OpenSubtitles hash and title, after you enable network requests for subtitles. Tap a result to download and turn it on. Optionally, matching subtitles download by themselves when a long video starts without subtitles in your languages. Downloaded subtitles load again the next time that video plays.

See "Validation status" below for what has been compiled and tested.

## Build using GitHub Actions (no local Flutter installation required)

1. Extract the source archive. Create a new empty GitHub repository (public if you are comfortable publishing the source; private repositories are subject to your plan's Actions allowance).
2. Upload the contents of the extracted folder, including the hidden `.github` directory, to the repository root. The terminal method below is more reliable than uploading visible files only.

```sh
cd /path/to/flexplayer-source
git init
git add .
git commit -m "Initial FlexPlayer project"
git branch -M main
git remote add origin https://github.com/YOUR_USERNAME/YOUR_REPOSITORY.git
git push -u origin main
```

3. Open the GitHub repository's **Actions** tab, select **Build FlexPlayer**, and open the run triggered by the push. You can also use **Run workflow** if necessary.
4. After both build jobs succeed, download the artifacts at the bottom of the run summary.

- `FlexPlayer-android`: extract the downloaded archive. On most current ARM-based phones, install `app-arm64-v8a-release.apk`. For other devices use the matching ABI (`armeabi-v7a` or `x86_64`). Android may ask for permission to install apps from your selected source. The default Flutter scaffold normally uses a debug signing key for release-mode local builds; configure your own release key before distribution or Play Store submission.
- `FlexPlayer-macos`: extract the downloaded artifact, then extract the inner `FlexPlayer-macos.zip`. Move `FlexPlayer.app` to Applications. This build is not Developer ID signed or notarized. Only open it if you built it yourself and trust the source. If Gatekeeper blocks it, follow Apple's guidance at https://support.apple.com/en-us/102445; do not disable Gatekeeper globally. The build's supported CPU architecture depends on Flutter and the native dependencies; verify on both Intel and Apple Silicon before distribution.

## Build locally

Requirements: Flutter stable, Android SDK and JDK for Android; macOS with Xcode and any required CocoaPods tooling for the Mac app; Windows 10/11 with Visual Studio 2022 (C++ desktop workload) for the Windows app. Run `flutter doctor` first.

```sh
# Android (macOS, Linux or a compatible Bash environment)
bash scripts/prepare.sh android
flutter build apk --release --split-per-abi

# macOS (on a Mac)
bash scripts/prepare.sh macos
flutter build macos --release

# Windows (Git Bash on Windows, with Visual Studio's "Desktop development with C++")
bash scripts/prepare.sh windows
flutter build windows --release

# Linux (Ubuntu 24.04: sudo apt install clang cmake ninja-build pkg-config libgtk-3-dev libmpv-dev libcurl4-openssl-dev)
bash scripts/prepare.sh linux
flutter build linux --release
```

The preparation script generates the platform scaffold separately and overlays the included native source. Edit the files under `native/` rather than the generated copies if you want changes to survive preparation. The APKs are under `build/app/outputs/flutter-apk/`; the Mac app is under `build/macos/Build/Products/Release/`; the Windows app is under `build\windows\x64\runner\Release\`; the Linux app is under `build/linux/x64/release/bundle/`.

### Linux snap

`snap/snapcraft.yaml` builds FlexPlayer as a strictly confined snap (core24, GNOME extension, mpv from Ubuntu 24.04). The **Build FlexPlayer snap** workflow builds it, installs it under snapd and plays a test video on every push and pull request, and keeps the `.snap` as a run artifact. Install a downloaded artifact with `sudo snap install --dangerous flexplayer_*.snap`; for USB drives also run `sudo snap connect flexplayer:removable-media`. A manual run with **Upload to the Snap Store** ticked releases it to the chosen channel, after approval in the `release` environment; it needs the `SNAPCRAFT_STORE_CREDENTIALS` secret from `snapcraft export-login`. Snapcraft's "Build from GitHub" can also build this file directly. On Linux, the OpenSubtitles key and sign-in are kept in FlexPlayer's own settings file, and Delete is not offered, because a snap cannot reach your desktop's Trash.

## Online subtitles setup (one time)

OpenSubtitles requires an API key for every app that uses it. The key is free:

1. Sign in (or sign up) at https://www.opensubtitles.com, open your profile and choose **API consumers**, then create a consumer. Copy its **API key**.
2. Either paste it in the app (**Subtitles → Online subtitles → settings**, or **⋮ → Online subtitles** in the library), or build it into the app: in the GitHub repository open **Settings → Secrets and variables → Actions** and add a secret named `OPENSUBTITLES_API_KEY`. The build workflow passes it to Flutter with `--dart-define`. A key typed in the app overrides the built-in one. A key built into an APK can be read by anyone who has the APK, so only share such builds with people you trust with it.
3. Optional: sign in with your OpenSubtitles username and password in the same settings sheet. Without an account OpenSubtitles allows only a few downloads a day; a free account raises the limit. The password is not stored, only the sign-in token.

Search sends the title or search text, the file hash when available, and your chosen languages. Sign-in sends your credentials to OpenSubtitles, and downloads send the subtitle ID and contact the download host. Automatic search and download have a separate opt-in. Automatic downloads are skipped for videos under 15 minutes and for camera, screen-recording and chat files (names like `VID_…`, `PXL_…`, `WhatsApp Video …`), and only an exact match for the file is downloaded without asking.

## Network and privacy

- Playback requests consent before contacting media servers, including when a saved stream or queue is opened. Addresses entered without a scheme use HTTPS. Enable **Allow plain HTTP** under **Settings → Network and privacy** to use an HTTP address. HTTPS playback never follows a redirect to plain HTTP.
- Opening the media-server browser sends no discovery traffic. **Search local network** broadcasts SSDP and checks responding and saved servers. **Add by address** contacts the entered server. Most legacy DLNA servers require the plain HTTP setting and an explicit `http://` address when added manually.
- FlexPlayer opens media files and app-created queues of selected items directly. External playlists and manifests that require opening other files, including HLS and DASH manifests, are blocked. The same reference policy applies to seek previews.
- OpenSubtitles API responses have a 2 MiB limit, subtitle downloads have an 8 MiB limit, and each request has a 25-second deadline covering connection, headers and body. Subtitle redirects also share that deadline. OpenSubtitles requires HTTPS.
- **Send crash reports** is off by default and independent of the on-device error log. FlexPlayer can send Dart, Flutter and native crash diagnostics to a configured Sentry project after consent and an app restart. Dart reports omit free-form error messages and context that can contain paths or URLs. Native reports can include crash diagnostics, app and device information. Screenshots, view hierarchies, session tracking and performance tracing are disabled. Turning the switch off closes the SDK.

### Configure the crash reporting service for a build

Create a Flutter project in Sentry and use its HTTPS DSN. For a local build append `--dart-define=SENTRY_DSN=...` to the Flutter build command. For the **Build FlexPlayer** workflow set the repository variable `SENTRY_DSN`. Builds without a DSN have crash uploads disabled. See [Flutter's Sentry setup guide](https://docs.flutter.dev/cookbook/maintenance/error-reporting).

## Implemented features

- **Library (home screen):** all videos on the device from Android's media index (internal storage and SD cards), grouped by folder, with thumbnails, length, resolution, size and date. Sort folders by last update, name, number of videos or size; sort videos by date, name, size or length; list or grid view; search across all videos; pull to refresh. Android 14's "selected videos only" access is supported. On the Mac the library lists videos in Movies, Videos, Downloads and Desktop (macOS may ask for permission for some of these folders).
- **Online subtitles:** search by file hash and name, ranked by exact match, preferred language, human translation and popularity; download and apply in one tap; automatic download of exact matches; subtitles remembered per video; optional sign-in for a higher daily limit.
- Local media and network streams, playlist, shuffle and repeat.
- Audio/subtitle selection and synchronization, external subtitles, playback speed, aspect ratio, rotation, hardware decode and deinterlace controls. Hold on the video on Android to play at 2× while held.
- Full-resolution screenshots at any time: the camera button on wider player toolbars, or Playback settings → Take screenshot on compact screens, **S** or **⇧⌘E** on the Mac. While a video is loaded the PNG is the current frame at the video's own resolution (3840×2160 for 4K), turned and shaped the way it is shown, with subtitles on the Mac (left out on rotated video, where they would come out sideways); 16-bit for 10-bit/HDR video where the engine's PNG writer is available; with nothing loaded it captures the screen at 2× display density (longest side at most 3840 px). Captures are never overwritten and are not saved if the video changes mid-capture. Saved to Pictures/FlexPlayer on both platforms.
- App icon for Android (adaptive, round and themed) and macOS; sources in `native/`.
- Playback resume; Android file picker and gestures; Mac folder opening, drag and drop, and native menus (File → Library, ⇧⌘L, returns to the library).

Android permissions: `READ_MEDIA_VIDEO` (Android 13+), `READ_MEDIA_VISUAL_USER_SELECTED` (Android 14+ partial access) and `READ_EXTERNAL_STORAGE` (Android 12 and older) for the library; `INTERNET` for streams and subtitles. The library asks once on first launch; if access is refused, the library explains how to allow it and single files can still be opened.

The actual playback support depends on the bundled mpv/FFmpeg build, OS, device, and media. No DRM bypass is provided. Android renders text subtitles in Flutter; styled ASS and picture-based subtitles are limited there. Network addresses use HTTPS by default. Plain HTTP requires a separate user setting. macOS sandbox is disabled in the supplied configuration for general local-file access. Review signing, licensing obligations for bundled libraries/codecs, permissions and privacy before distributing publicly. OpenSubtitles content is subject to its own terms.

## Validation status

**1.1.0 (library and online subtitles):** compiled with Flutter 3.50.3 into an Android arm64 APK and an Apple Silicon Mac app. `flutter analyze` reports no errors or warnings and all 28 unit tests pass. On the Mac the library, playback from a folder, the subtitle and audio sheets, the online-subtitles sheet (up to "Add API key") and both screenshot paths were checked in the running app. Fixed while testing: the Mac library no longer lists TypeScript `.ts`/`.mts` source files as videos (those extensions are now accepted only when the file starts with MPEG transport-stream packets), and the subtitle and audio sheets now mark the track mpv picked by itself. Not yet checked: the Android library and MediaStore permissions on a phone, and downloading from OpenSubtitles with a real API key. See `TEST_CHECKLIST.md`.

**1.0.x:** 53 host checks passed (8 Swift Foundation scanner cases, 12 Kotlin/JVM mocked screenshot cases, 15 host FFmpeg checks and 18 source configuration checks). See `QA_REPORT.md` and `qa/results/` for that evidence. These are not target-device or full app tests.

The build workflow runs Dart analysis and unit tests, then builds and inspects the artifacts. The separate **Deep platform tests** workflow runs only when requested and is intended to test Android API 24–37 emulators and macOS 15/26 Intel/ARM runners. Runner/image availability and Actions usage limits apply. Physical ARM phones and other supported Mac OS versions still require manual validation. The source is not a compiled installer or a certified production release.
