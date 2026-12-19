# FlexPlayer 1.7.1 owner-review folder

Everything needed to decide, build, sign and publish 1.7.1. Nothing is
published by any step here: CI makes run artifacts and, on a `v*` tag after
approval, a **draft** release that only you can publish.

| File | What it is |
|---|---|
| `RELEASE_DECISIONS.md` | GO / LIMITED BETA / HOLD per channel, with the gates still open |
| `BUILD_AND_SIGNING.md` | Reproducible build commands, provenance, signing manifest, owner-side signing |
| `COMPATIBILITY.md` | Platforms, architectures and what has been verified on each |
| `INSTALL_UPGRADE_ROLLBACK.md` | Clean install, upgrade from 1.6.x/1.7.0, rollback and forward-fix |
| `PRIVACY_DISCLOSURES.md` | What the app sends where, and draft store disclosures |
| `../THIRD_PARTY_NOTICES.md` | Components, licenses and the decisions they need |
| `../RELEASE_NOTES_1.7.1.md` | User-facing notes |
| `../QA_REPORT_RC1.md` | Test evidence and the blocked checks |

Expected layout of a filled review folder, once CI has run on the tag:

```
FlexPlayer-1.7.1-review/
  android/   FlexPlayer-v1.7.1-android-{arm64-v8a,armeabi-v7a,x86_64}.apk
             FlexPlayer-v1.7.1-android.aab            (Play upload only)
  macos/     FlexPlayer-v1.7.1-macOS.{dmg,zip}        (signed + notarized by you)
  windows/   FlexPlayer-v1.7.1-windows-x64-setup.exe, FlexPlayer-v1.7.1-windows-x64.zip
  SHA256SUMS.txt
  provenance-{android,macos,windows}.json             (commit, Flutter version, hashes, signing)
  native-inventory-{android,macos,windows}.json       (license evidence)
  docs/      this folder's files
```

Builds without the release key or signing identity are **engineering builds**:
fine for testing, not for public download.
