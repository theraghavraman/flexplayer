# FlexPlayer release candidate 1: QA report

Date: 2026-12-19. Scope: Prompt 1 (harden playback, prove supported features).
The candidate is versioned 1.7.1+12 (Prompt 2); this report describes the snapshot it started from.
Distribution, signing and store work are left for the owner's approval (Prompt 2).

## 1. Snapshot and environment

| Item | Value |
|---|---|
| Source | `flexplayer-main (1).zip`, SHA-256 `1c2b7d279883c4b061276e647e204c81a3758a3ca73f2e0b1253302e858ce50b`, 263 entries |
| Reported version | `1.7.0+11` (pubspec.yaml, lib/version.dart) |
| Lockfile SDK floor | Dart >= 3.14.0, Flutter >= 3.47.0. README records builds with Flutter 3.50.3. The workflows use `channel: stable` unpinned, so the exact Flutter version of a CI build is not fixed. |
| Engine | media_kit 1.2.6, media_kit_video 2.0.1, media_kit_libs_video 1.0.7 (android 1.3.8, macos 1.1.4, windows 1.0.11), sentry_flutter 10.8.0 |
| Targets claimed | Android arm64-v8a / armeabi-v7a / x86_64; macOS Apple Silicon and Intel; Windows 10/11 x64 |
| Build entry points | `scripts/prepare.sh <platform>` then `flutter build apk --release --split-per-abi` / `flutter build macos --release` / `flutter build windows --release`; CI: `.github/workflows/build.yml`, `.github/workflows/deep-test.yml` |
| This environment | Linux x86_64 container, 4 CPUs, Python 3, Node 22, FFmpeg 6.1.1. **No Flutter/Dart SDK**: the SDK download host is blocked by this environment's network policy. **No Android SDK, Xcode or Windows.** GitHub was not connected, so no CI run could be started from here. |

### Baseline
- **Baseline build: BLOCKED** (no Flutter SDK, see above). No APK, app or installer was produced here.
- Host QA suites on the untouched snapshot: `config_checks` 29/29, `library_subtitle_checks` 25/25, `verify_media_fixtures` 15/15, `media_fixtures` 14 formats + corrupt-file rejection: all PASS. Logs: `qa/results/v1.7.0-rc1/baseline/`.
- Not runnable here: `folder_regression.py` (needs swiftc), `screenshot_regression.py` (needs kotlinc), `verify_apks.py` / `audit_apk.sh` (need built APKs and the Android SDK).
- Historical evidence in `QA_REPORT.md`, `qa/results/v1.2.0`–`v1.5.0` and the release notes is left as it was.

## 2. What was done

A line-by-line review of playback, library, subtitles, network, diagnostics and
the Android native code found 30 candidate defects. 20 were fixed (see
`CHANGELOG_RC1.md`); the rest are listed in section 5 with the reason.

Because nothing could be compiled here, every changed Dart and Kotlin file was
checked with a tree-sitter parser (all 53 files parse with no errors, and the
checker was confirmed to flag deliberately broken files). That proves syntax
only, not types: **`flutter analyze` and `flutter test` must run before this
candidate is trusted.**

## 3. Final results in this environment

| Check | Result |
|---|---|
| `qa/config_checks.py` (now with the backup check) | PASS 30/30 |
| `qa/library_subtitle_checks.py` | PASS 25/25 |
| `qa/verify_media_fixtures.py` | PASS 15/15 |
| `qa/check_16kb_selftest.py` (synthetic APKs, incl. an intentional failing case) | PASS |
| `qa/subtitle_fixtures.py --check-only` (SRT, WebVTT, ASS, embedded SRT: exact cue times 0.5–1.5 s and 2.0–3.0 s, Unicode text) | PASS |
| Syntax parse of all Dart and Kotlin sources | PASS (syntax only) |
| `flutter analyze`, `flutter test test`, integration tests | BLOCKED here |

All of these are host-side checks. None is an emulator or device result.

## 4. Platform matrix

PASSED = verified here. FAILED = verified broken. BLOCKED = could not run here; the reason and the command to run are given.

| Area | Android | macOS | Windows |
|---|---|---|---|
| Compile + analyze | BLOCKED (no SDK) | BLOCKED | BLOCKED |
| Unit tests (85 existing + 11 new) | BLOCKED | BLOCKED | BLOCKED (also not run by CI on Windows) |
| Playback across 14 formats (`playback_test.dart`) | BLOCKED (emulator) | BLOCKED | BLOCKED (no Windows job in deep tests) |
| Subtitle timing, offset, speed, recovery (`subtitle_test.dart`) | BLOCKED (emulator) | BLOCKED | BLOCKED |
| Library scan, permissions, partial access | BLOCKED (device) | BLOCKED | BLOCKED |
| Start time and seek time per platform | BLOCKED (not measured) | BLOCKED | BLOCKED |
| Long session memory | BLOCKED (device) | BLOCKED | BLOCKED |
| Audio focus, notification, PiP | BLOCKED (device) | n/a | n/a |
| Open With, drag and drop, sleep/wake | n/a | BLOCKED | BLOCKED |
| 16 KB alignment | Checker PASSED on synthetic APKs; real APKs BLOCKED (need a build) | n/a | n/a |
| 16 KB runtime | BLOCKED (needs a 16 KB emulator or device) | n/a | n/a |
| Manifest/config hardening | PASSED (host config checks) | PASSED (plist/entitlements parse) | PASSED (prepare script rename) |
| Fixture integrity (media + subtitles) | PASSED on host FFmpeg | same | same |

Nothing is marked FAILED because nothing could be executed on a target.

## 5. Findings not fixed, and why

| Finding | Decision |
|---|---|
| A corrupt single file can leave the player showing "playing" with an empty screen (media_kit `playing` stays true after an end-file error). | Not changed: depends on media_kit internals that need a device to confirm. `subtitle_test.dart` adds a recovery test; check its result first. |
| Seeking back to 0:03 and closing keeps the old resume point. | Not changed: the obvious fix can erase a resume point when a file is switched before its resume seek finishes. Needs a device test. |
| "End of this video" sleep timer can miss files whose reported duration is longer than the stream. | Not changed: low impact, needs a real file to reproduce. |
| Sentry native (Kotlin/NDK) crash reports bypass the Dart privacy filter. | Not changed: README documents that native reports include device information. Owner decision for Prompt 2: keep, add a native `beforeSend`, or turn native crash capture off. |
| RTSP/RTMP/FTP/UDP are cleartext but are not covered by the "Allow plain HTTP" switch. | Not changed: gating them would break existing camera and IPTV use. Owner decision. |
| The OpenSubtitles API key passed with `--dart-define` is readable in any published APK or app; the tag workflow publishes automatically. | Not changed (release engineering). Treat the built-in key as public, or ship without one, before Prompt 2's release. |
| Release job uses `gh release upload --clobber`, which can replace assets on an existing tag. | Not changed: Prompt 2 task. |
| Flutter version unpinned in CI. | Not changed: Prompt 2 task (pin with `flutter-version`). |
| Desktop: a file grown or overwritten in place keeps its old size and date until its folder changes. | Not changed: low impact; Rebuild fixes it. |
| Favorites and playlists keep entries for files renamed or removed outside the app. | Not changed: needs a design choice (drop, mark missing, or relink). |

## 6. Exact commands still to run (in order)

```sh
# 1. Any machine with Flutter stable (pin the version you record):
flutter --version
bash scripts/prepare.sh android
flutter analyze --no-fatal-infos --no-fatal-warnings lib test integration_test
flutter test test
python3 qa/config_checks.py && python3 qa/library_subtitle_checks.py && python3 qa/check_16kb_selftest.py

# 2. Android build and static checks
flutter build apk --release --split-per-abi
python3 qa/verify_apks.py
python3 qa/check_16kb.py build/app/outputs/flutter-apk/app-arm64-v8a-release.apk build/app/outputs/flutter-apk/app-x86_64-release.apk
bash qa/audit_apk.sh build/app/outputs/flutter-apk/*-release.apk

# 3. Device / emulator (record device, OS, ABI and page size: adb shell getconf PAGE_SIZE)
flutter test integration_test/playback_test.dart -d <device>
flutter test integration_test/subtitle_test.dart -d <device>

# 4. macOS (on a Mac) and Windows (on Windows): same as 1 with the platform name,
#    then flutter test integration_test/playback_test.dart -d macos|windows
```

Easiest path without a local setup: push this source to the GitHub repository,
let **Build FlexPlayer** run (analyze, unit tests, three builds, APK checks and
the new 16 KB step), then run **Deep platform tests** by hand.

## 7. Artifacts
- Source: `flexplayer-main-rc1.zip` (this tree).
- Build artifacts: none (blocked). Anything built from this tree with Flutter's
  debug key or without the release key is an engineering build, not a release.
