# FlexPlayer 1.2.0 (+5)

## Changes

| Area | Update |
|---|---|
| Theme | Shared Material 3 dark design system, high-contrast text, amber accent, rounded surfaces and consistent controls. Video background stays black. |
| Library | Branded header, directly accessible file/stream/refresh actions, improved folder cards, two columns on wide windows, better thumbnail placeholders, responsive grid and explicit details buttons. |
| Playback | Responsive toolbar; compact menus retain actions. Validated stream URL dialog, playlist count/active index, highlighted selected tracks and dismissible settings sheets. |
| Reliability | Clear library contents on denied access; show retry state after scan failures; reject stale thumbnail callbacks; catch synchronous thumbnail errors; enforce scan cap; guard concurrent open/close and late modal/subtitle callbacks. |
| Compatibility | Original Android and macOS native sources, app icon, fixtures, dependency versions, media engine, gestures, subtitle providers, and CI workflows retained. |

## Executed in this revision environment

All five host suites returned exit code 0. Logs are under `qa/results/v1.2.0/`.

| Suite | Passed | Scope |
|---|---:|---|
| Configuration / scaffold simulation | 18 | Manifest, plist, workflow YAML, channel, Swift syntax, fixture integrity and mock preparation |
| Swift folder scanner | 8 | Foundation-only scanner extracted from the native source |
| Kotlin screenshot harness | 12 | JVM tests with mock Android resolver, including failure handling |
| Subtitle query/hash cross-checks | 25 | Python checks of Dart regex data and hash algorithm; not Dart execution |
| FFmpeg fixtures | 15 | 14 valid media samples decoded and codec-checked; malformed file rejected |
| Total | 78 | Host tests, not a full application or UI runtime test |

Five additional Flutter tests were authored: narrow-screen actions/search/refresh, permission revocation, scan retry, desktop card/grid details, and thumbnail queue recovery. The test suite contains 33 `test`/`testWidgets` declarations including the existing tests. These new and existing Flutter tests have not been executed for 1.2.0.

## Limitations / required release checks

Flutter and Dart were not installed in the Linux revision container; SDK download was blocked by DNS/network availability. Android SDK/device and macOS/Xcode were not available. No Flutter analysis, compilation, visual screenshots, device playback, live OpenSubtitles API test, or signed binaries are claimed for this version. Host FFmpeg decoding is not proof of app decoding. The release is a source update pending target-platform validation. The original 1.1.0 QA report is retained as historical evidence.

## Build / test

Use Flutter stable and a configured platform toolchain. On Mac use `bash scripts/prepare.sh macos`; on Android use `bash scripts/prepare.sh android`. Then:

```sh
flutter analyze --no-fatal-infos --no-fatal-warnings lib test integration_test
flutter test test
# Android release binaries
flutter build apk --release --split-per-abi
# macOS release binary (on Mac)
flutter build macos --release
```

Alternatively upload the complete source directory, including `.github`, to a GitHub repository and run the existing **Build FlexPlayer** workflow. The workflow runs analysis and unit tests before generating APKs and the macOS app. Use the separate **Deep platform tests** workflow for integration tests where runners are available, and follow `TEST_CHECKLIST.md` for manual UI validation. Do not distribute the app as a validated release until these checks pass.

To repeat the host verification:

```sh
python3 qa/config_checks.py
python3 qa/folder_regression.py
python3 qa/screenshot_regression.py
python3 qa/library_subtitle_checks.py
python3 qa/verify_media_fixtures.py
```

## Build verification and fixes (after the QA audit)

Built with Flutter 3.50.3: Android arm64 APK (versionCode 2005, same signing key as 1.0.x/1.1.0, 16 KB aligned) and Apple Silicon Mac app. `flutter analyze lib test integration_test`: no errors or warnings (only the Flutter `material.dart` deprecation notice). `flutter test test`: 34 passed. The five host QA suites: all pass.

Fixed the four gaps reproduced in the expanded QA audit:

| ID | Fix | Where |
|---|---|---|
| FP-01 | Folder-open keeps `.ts`/`.mts`/`.m2ts` only when the file starts with MPEG transport-stream packets, matching the Dart library scan | `MainFlutterWindow.swift` `expand`, `isMediaFile` |
| FP-02 | Folder-open plays a file once even if it is chosen twice or also inside a chosen folder | `MainFlutterWindow.swift` `expand` |
| FP-03 | Screenshots never overwrite an earlier one: `_2`, `_3`… suffix on Android 24-28 and on the Mac (Android 10+ MediaStore already renames), written to a temporary file and renamed | `MainActivity.kt` `saveImage`, `lib/main.dart` `_screenshot`, `uniqueScreenshotName` |
| FP-04 | Android writer rejects data that is not a PNG (signature, IHDR, non-zero size) before creating any file | `MainActivity.kt` `isPng` |

Also from the audit: when a video is loaded but its frame cannot be read, the message now says a screen capture was saved instead of a full-resolution frame.

The audit's `tests/native_edge_test.py` prints 4/4 PASS on this source and 4/4 FAIL on the unfixed 1.2.0 source. `qa/screenshot_regression.py` now uses a real PNG payload and has two new checks (same name keeps both files, non-PNG rejected): 14/14 pass. New Flutter test: same-second screenshot names.

In the running Mac app: library (new design), folder playback with subtitles, a `.ts` TypeScript file in a video folder left out, 3840×2160 screenshots while paused, each kept. Not checked: Android on a phone, OpenSubtitles download with a real key. The larger roadmap items in the audit (PiP and background playback, native subtitle rendering, high-bit-depth capture, SQLite library, network browsing) are not part of this build.
