# FlexPlayer 1.7.1: release decisions

Date: 2026-12-19. Basis: source review, host checks and static tooling only.
No binary of 1.7.1 has been built, installed or run yet (no Flutter SDK or
GitHub access in the preparation environment). A passing build alone would
not clear install, runtime, signing or store gates.

| Channel | Decision | Why |
|---|---|---|
| Android direct download (APK) | **HOLD** | Not compiled; unit, integration and device tests not run; 16 KB alignment of the real APKs unknown; release-key signing and upgrade from 1.6.x/1.7.0 not verified; media engine license not confirmed |
| Android Google Play (AAB) | **HOLD** | All of the above, plus current target API level, 16 KB runtime on a 16 KB device, Play App Signing enrolment and the Data safety form |
| macOS (DMG / ZIP) | **HOLD** | Not built; no Developer ID signing or notarization; Intel and Apple Silicon not tested |
| Windows (installer / ZIP) | **HOLD** | Not built; unsigned; first launch as a standard user, upgrade, uninstall and file associations not tested |

## Path to LIMITED BETA (engineering builds, known testers only)
1. Push this source; the **Build FlexPlayer** run passes analyze, unit tests and all three builds.
2. **Deep platform tests** pass `playback_test.dart` and `subtitle_test.dart` on at least one Android API level and one Mac.
3. One person installs each artifact on a clean device and plays a video, seeks, resumes and loads a subtitle (section 6 of Prompt 2).
4. `native-inventory-*.json` shows no `--enable-nonfree`.

## Path to GO, per channel
- **Android direct:** LIMITED BETA gates; APKs signed with the FlexPlayer key (fingerprint `C2:D7:37:…:36:D7` in the workflow); `qa/compare_signing.sh` against the published 1.7.0 APK passes; `qa/check_16kb.py` passes on the 64-bit APKs; license decision 1 in `THIRD_PARTY_NOTICES.md` made and its source/offer published.
- **Android Play:** direct gates; `MIN_TARGET_SDK` repository variable set to Play's current requirement and the audit passes; the app runs on a 16 KB-page emulator or device (`adb shell getconf PAGE_SIZE` → 16384); Data safety form filled from `PRIVACY_DISCLOSURES.md`.
- **macOS:** LIMITED BETA gates; `packaging/macos/sign_and_notarize.sh` succeeds; `spctl` accepts the app and DMG; playback tested on Apple Silicon and Intel (or only the tested architecture is advertised).
- **Windows:** LIMITED BETA gates; `packaging/windows/sign.ps1` signs and verifies; install as a standard user, upgrade over 1.7.0 keeps settings, uninstall leaves no files in Program Files.

## Not decided by engineering
- Media engine license and source obligations (`THIRD_PARTY_NOTICES.md` §3.1).
- Codec patent position per country/channel (§3.2).
- Built-in OpenSubtitles key in distributed binaries (§3.3).
- Native (Kotlin/NDK) Sentry crash reports are not filtered by the app's Dart privacy filter; keep, add a native filter, or turn native crash capture off.
- Android backup of app data is now off (1.7.1); reverse it if you prefer backups.
