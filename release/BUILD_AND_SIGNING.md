# Build, provenance and signing (FlexPlayer 1.7.1)

## Release identity
- One source: `version:` in `pubspec.yaml` (now `1.7.1+12`). Change it only with
  `python3 scripts/set_version.py X.Y.Z+N`, which also updates `lib/version.dart`
  and refuses a build number that does not increase.
- Android `versionName`/`versionCode`, macOS `CFBundleShortVersionString`/`CFBundleVersion`
  and the Windows version resource come from it through Flutter; the installer
  gets it from the workflow. Split APKs use versionCode = ABI code × 1000 + 12
  (armeabi-v7a 1012, arm64-v8a 2012, x86_64 4012); the App Bundle uses 12.
- Package and app identifiers: Android `com.flexplayer.flexplayer`; Windows
  installer AppId `{5B7E2C1A-8F3D-4C6B-9A2E-F1E0C7D4B9A3}` (unchanged, so upgrades replace in place).
- `qa/config_checks.py` fails if `lib/version.dart` or `RELEASE_NOTES_<version>.md` is out of step.

## What the workflow does now
| Trigger | Result |
|---|---|
| Push, pull request, manual run | Analyze, unit tests, build all platforms, APK audits, 16 KB checks (warning), native inventory, provenance. Run artifacts only. |
| Tag `vX.Y.Z` | The same, then the `release` job waits for approval in the **release** environment, checks the tag matches `pubspec.yaml` and every platform's provenance commit, refuses if a release for the tag already exists, and creates a **draft** with `SHA256SUMS.txt`. The App Bundle is left out of the public release. |

Owner setup (once, in repository settings):
1. Environments → `release` → Required reviewers: you. Without this the job runs without waiting (the release is still only a draft).
2. Variables: `FLUTTER_VERSION` (pin, e.g. the version in `provenance-*.json` of a good run), `MIN_TARGET_SDK` (Play's current floor), `SENTRY_DSN` (optional).
3. Secrets: `ANDROID_KEYSTORE_B64`, `ANDROID_KEYSTORE_PASSWORD`, `OPENSUBTITLES_API_KEY` (optional, see THIRD_PARTY_NOTICES §3.3).
4. Rulesets: protect tags `v*` from deletion and force-push, so a published tag cannot be moved.

Corrections always get a new version (`1.7.2+13`); existing tags and assets stay as they are.

## Reproduce a build
```sh
git checkout <commit from provenance-*.json>
flutter --version            # must match provenance "flutter.frameworkVersion"
bash scripts/prepare.sh android
flutter analyze --no-fatal-infos --no-fatal-warnings lib test integration_test
flutter test test
flutter build apk --release --split-per-abi
flutter build appbundle --release
python3 qa/verify_apks.py
python3 qa/check_16kb.py build/app/outputs/flutter-apk/app-arm64-v8a-release.apk build/app/outputs/flutter-apk/app-x86_64-release.apk build/app/outputs/bundle/release/app-release.aab
EXPECT_VERSION=1.7.1+12 MIN_TARGET_SDK=<n> bash qa/audit_apk.sh build/app/outputs/flutter-apk/*-release.apk
python3 qa/inventory_native.py build/app/outputs/flutter-apk/*-release.apk --json native-inventory-android.json
```
Same for macOS (`prepare.sh macos`, `flutter build macos --release`) and Windows
(`prepare.sh windows`, `flutter build windows --release`, Inno Setup as in the workflow).
Builds are not bit-for-bit reproducible (timestamps, signing); compare file lists,
versions and the native inventory rather than hashes.

## Signing manifest (fill in per release)

| Artifact | Signer | Status today | Owner-side check |
|---|---|---|---|
| Android APKs | FlexPlayer key (PKCS12, alias `flexplayer`, SHA-256 `C2:D7:37:8A:…:7E:36:D7`) | Signed in CI only when the keystore secret is set; otherwise Flutter debug key = engineering build | `apksigner verify --print-certs <apk>`; `bash qa/compare_signing.sh <1.7.0.apk> <1.7.1.apk>` |
| Android App Bundle | Upload key for Play App Signing | Not set up | Play Console → App integrity |
| macOS app, ZIP, DMG | Developer ID Application (your team) | Unsigned / ad-hoc | `DEVELOPER_ID=… NOTARY_PROFILE=… bash packaging/macos/sign_and_notarize.sh FlexPlayer.app 1.7.1 out/` |
| Windows EXE, DLLs, installer | Your Authenticode certificate | Unsigned | `$env:FLEXPLAYER_CERT_THUMBPRINT=…; $env:FLEXPLAYER_TIMESTAMP_URL=…; pwsh packaging/windows/sign.ps1 -Release <Release> -Installer <setup.exe>` |

Credentials named here stay in your keychain, certificate store or repository
secrets; none are in the source, the artifacts or this report.

macOS note: the app ships with the hardened runtime after signing. If playback
fails only in the signed build, the media engine may need
`com.apple.security.cs.allow-jit` or `com.apple.security.cs.disable-library-validation`
in `native/macos/Runner/Release.entitlements`; add only what a failing test shows is needed.
