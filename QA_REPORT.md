# FlexPlayer 1.0.1 — deep QA report

**Assessment date:** 17 December 2026 (IST)  
**Original:** 1.0.0+1; **candidate:** 1.0.1+2  
**Disposition:** source-level regression checks passed; not release-certified.

## 1. Executed tests and evidence

Tests executed on Linux x86_64, using Swift Foundation, Kotlin/JVM with a fake Android resolver, Python and FFmpeg 7.1.5. Swift parser checks do not type-check against Cocoa or FlutterMacOS. The JVM tests extract the screenshot function from the actual source and substitute the Android interfaces; they do not run on Android. Host FFmpeg is not the native media_kit decoder bundled with a release APK or macOS app.

| Suite | Original 1.0.0 | Revised 1.0.1 | Evidence |
|---|---:|---:|---|
| Swift folder scanner | 6/8 pass | 8/8 pass | qa/results/original_swift.log, revised_swift.log |
| Screenshot function, JVM fake resolver | 5/12 pass | 12/12 pass | qa/results/original_kotlin.log, revised_kotlin.log |
| FFmpeg positive codec fixtures | Not run separately | 14/14 pass (host only) | qa/results/ffmpeg.log |
| Malformed media rejection | Not run separately | 1/1 pass (host only) | qa/results/ffmpeg.log |
| Configuration/source checks | Not run as this suite | 18/18 pass | qa/results/config.log |
| **Candidate total** | — | **53/53 host checks** | Logs listed above |

Do not interpret 53/53 as 53 real-device tests. Neither release compilation nor actual app playback was executed. Flutter, Dart, Android SDK/emulator, macOS/Xcode and network SDK downloads were unavailable here (download DNS resolution failed). No APK or app binary was generated. No crash-free rate, performance, codec coverage, or OS compatibility is certified.

## 2. Original defects demonstrated by executable tests

- macOS scanner returned directories ending in a media extension and nonexistent paths. Both cases now return no invalid items. Other tested behavior: natural numeric sorting, case-insensitive extension filtering, Unicode/spaces, explicit files, empty directories and empty input.
- Android API 29+ screenshot writer could report success when the output stream was null; failed writes left inserted MediaStore rows; images were not marked pending before completion; no check for publish failure. The revised function marks pending, writes and closes, publishes and checks update count, and attempts rollback when an exception occurs. Tests cover successful bytes, pending/publish, insert/open/write/publish errors and cleanup. This is simulated MediaStore behavior, pending device validation.
- Screenshot filenames were unchecked; the revised writer rejects non-PNG names and traversal characters. Old API 24–28 file behavior was retained and tested against the local filesystem via the JVM harness.

## 3. Additional source-review fixes (not independently runtime-tested)

- Mobile toolbar condensed to Open, Playlist and Playback settings to reduce small-screen overflow. All audio, subtitle, speed and video settings remain accessible. Visual layout and modal behavior need device testing.
- Surface subtitle read errors instead of treating them as cancellation; reject empty screenshot data; wrap screenshot capture in error handler.
- Validate network URLs and reject unsupported incoming Android schemes. Existing HTTP support remains intentional; this is not a security audit. Network playlist security and handling of untrusted media are not proven.
- Save current position before replacing playlist, handle preference initialization failures and avoid some updates after widget disposal; factor resume threshold policy into testable Dart functions. Resume ordering around automatic transitions, equal-duration clips, completed files and application exit needs integration tests.
- Add Dart regression and Flutter integration tests, separate optional device test workflow, and APK integrity/ELF verification in release CI. macOS build logs architecture and verifies bundle code signature; it is not a notarization step.
- Version incremented to 1.0.1+2 without changing media_kit dependencies. The Flutter stable channel and caret dependencies remain unpinned; capture `flutter --version`, `flutter pub deps` and resolved `pubspec.lock` after successful builds, then pin a known-good combination before distribution.

## 4. Codec evidence

Synthetic 3-second low-resolution video and audio samples generated, probed for expected stream codecs, and fully decoded on host FFmpeg with `-xerror`:

| Fixture | Video | Audio | Host result |
|---|---|---|---|
| h264.mp4 | H.264 | AAC | PASS |
| hevc.mkv | HEVC | AAC | PASS |
| vp9.webm | VP9 | Opus | PASS |
| av1.mkv | AV1 | Opus | PASS |
| mpeg4.avi | MPEG-4 Part 2 | MP3 | PASS |
| mpeg2.ts | MPEG-2 | MP2 | PASS |
| wmv.wmv | WMV2 | WMA2 | PASS |
| prores.mov | ProRes | PCM | PASS |
| mp3.mp3 | — | MP3 | PASS |
| flac.flac | — | FLAC | PASS |
| opus.ogg | — | Opus | PASS |
| pcm.wav | — | PCM | PASS |
| dts.mka | — | DTS | PASS |
| truehd.mka | — | TrueHD | PASS |
| corrupt.mp4 | malformed | — | Rejected as expected |

Fixtures are available under `qa/fixtures/`. The integration test embeds the 14 valid synthetic media payloads in test-only Dart source; config checks verify they match the actual tested bytes. This does not add them to the production application's assets.

## 5. Device and OS compatibility matrix — pending

Current official Flutter 3.50 documentation lists Android API 24–37 and macOS 12–27. These are framework support ranges, not a claim that FlexPlayer supports every target. Resolved plugins and built binaries may narrow the range. macOS 27 is Apple Silicon-only. Android ABI targets are arm64-v8a, armeabi-v7a and x86_64; the actual split APKs must be inspected. Current macOS 15/26 GitHub runners have both Intel and ARM labels.

| Target | Planned method | Status |
|---|---|---|
| Android API 24,25,26,27,28,29,30,31,32,33,34,35,36,37 | `Deep platform tests`, x86_64 emulator (image availability may vary) | NOT RUN |
| Android arm64-v8a | Release APK + physical phone tests | NOT RUN |
| Android armeabi-v7a | Release APK + supported physical 32-bit phone | NOT RUN |
| Android x86_64 | APK integrity plus emulator launch/codec tests | NOT RUN |
| macOS 15 and 26, Apple Silicon and Intel | `Deep platform tests`, hosted runners | NOT RUN |
| macOS 12, 13, 14, 27 (applicable hardware) | Physical Mac or compatible self-hosted runner | NOT RUN |
| macOS release .app | Build, inspect slices, check all native libraries, launch on each architecture | NOT RUN |
| Dart unit tests | `flutter test test` | NOT RUN |
| Flutter integration tests (UI landing/cancel and native codec playback; video frame capture, sample seek/rate test) | `flutter test integration_test/playback_test.dart` | NOT RUN |
| Signing/notarization and app store compliance | Signed release builds and platform validation | NOT RUN |

The CI workflow is prepared, not executed. Some runner labels/images may be unavailable on a particular GitHub plan; the optional matrix can consume considerable Actions minutes. The emulator workflow tests debug builds; release performance and install behavior need separate tests. The x86_64 emulator does not validate ARM hardware decoding or 32-bit native libraries. API 35+ 16 KB page-size compatibility must also be checked on relevant devices and APK ELF alignment. macOS deployment minimum and each embedded framework architecture must be inspected after a real build. Test older OS versions on real compatible hardware, rather than treating a successful build as proof.

## 6. Manual release acceptance (required before distribution)

| Area | Cases to execute | Expected result |
|---|---|---|
| Install/startup | Fresh install, upgrade 1.0.0 to 1.0.1 with same key, reinstall, rotate/relaunch, Intel/ARM | No crash; expected version; no loss of history on update |
| Local files | Android SAF local/cloud/USB, denied and revoked URI permissions, Finder Open With, drops, folders, Unicode, long path, duplicates | Correct file; cancellation harmless; errors visible |
| Codecs | All 14 fixtures; 720p/1080p/4K, 10-bit HEVC/AV1, variable frame rate, long and large files | Correct decoded frame and audio; no hang; graceful unsupported format |
| Invalid media | corrupt.mp4, empty/truncated file, missing file, unavailable URI | Clear error; next valid file works |
| Audio | Track change, stereo/multichannel, volume, output device changes, A/V delay, mute | Correct output and sync |
| Subtitles | Embedded and external SRT/ASS, Unicode/RTL, multiple tracks, missing subtitle, subtitle delay, Mac PGS/VobSub | Correct text/timing; documented Android picture/styled limits |
| Playback | Pause/play, seek ends and midpoint, speed 0.25x–4x, skip, repeat, shuffle, add/remove/jump, same-duration consecutive tracks | No stale state, unexpected skips, or crash |
| Resume | Same basename in different folders, same file after restart, playlist transitions, seek to start/end, background, force close | Correct independent history; completed files do not resume near end |
| Network | HTTPS, HTTP, HLS VOD/live, RTSP, unavailable endpoint, timeout, redirect, expired URL, network changes | Correct playback or actionable error, no hang |
| UI | Small phone, portrait/landscape, fullscreen, touch gestures, native Mac menu shortcuts, file dialog cancel, high text scaling | All controls reachable and no overflow |
| Screenshot | Android API 24–28 and 29+, denied storage, disk full, Mac Pictures, capture with no video | Valid PNG or clear error; no orphaned image |
| Hardware | Toggle hardware/software, GPU-specific decode, 16 KB page size, thermal and battery checks | No crash or visual corruption; verify fallback |
| Stress | 2-hour playback, 100 playlist entries, repeated file opens, background/foreground cycles | No runaway memory/file descriptors or sustained UI hang |
| Release | APK signatures, actual native ABI slices, Mac signing/notarization, third-party license notices | Valid distributable artifacts and documented support |

No manual acceptance row above is marked passed. Capture device model, OS/API, CPU architecture, app build/hash, test result and log for each case.

## 7. Reproduction

From this source directory:

```bash
# Source-only checks (Python with PyYAML; Swift and Kotlin/JDK for native functions)
python3 qa/config_checks.py
python3 qa/folder_regression.py
python3 qa/screenshot_regression.py
python3 qa/media_fixtures.py  # requires FFmpeg/ffprobe with the listed encoders

# With Flutter SDK and target build tools installed
bash scripts/prepare.sh android  # or macos on a Mac
flutter test test
flutter devices
flutter test integration_test/playback_test.dart -d DEVICE_ID
```

GitHub Actions: upload project contents, including `.github`. Run **Build FlexPlayer** to analyze, unit-test, compile and check release artifacts. Manually run **Deep platform tests** to launch the OS matrix. Review each job individually (including failed, skipped, canceled and unavailable runners) before approving release.

## 8. Reference documents (consulted 17 December 2026)

- Flutter platform support: https://docs.flutter.dev/reference/supported-platforms
- Flutter integration tests: https://docs.flutter.dev/testing/integration-tests
- media_kit package: https://pub.dev/packages/media_kit/versions/1.2.6
- Video controls: https://pub.dev/documentation/media_kit_video/latest/
- Shared preferences platform requirements: https://pub.dev/packages/shared_preferences
- GitHub runner availability: https://github.com/actions/runner-images
- Android emulator runner configuration: https://github.com/ReactiveCircus/android-emulator-runner

**Final status:** Candidate source passes the executed host checks. Platform compatibility and production readiness remain blocked on real builds, integration tests and device acceptance.
