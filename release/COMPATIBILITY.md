# Compatibility (FlexPlayer 1.7.1)

| Platform | Artifact | Architectures claimed | OS range | Verified for 1.7.1 |
|---|---|---|---|---|
| Android | split APKs | arm64-v8a, armeabi-v7a, x86_64 | API 24–37 is the deep-test matrix (minSdk comes from Flutter's default) | Nothing yet. Deep tests cover x86_64 emulators only; ARM phones need a person |
| Android | App Bundle | same, split by Play | same | Nothing yet |
| macOS | DMG, ZIP | Apple Silicon and Intel (README) | Flutter's deployment target | Nothing yet. `lipo -archs` in the build log shows what was really built; advertise only that |
| Windows | installer, portable ZIP | x64 | Windows 10/11 | Nothing yet. No Windows integration tests exist in CI |

Earlier versions' evidence (1.1–1.7.0) is in `QA_REPORT.md` and `qa/results/`;
it does not carry over to 1.7.1 binaries.

Per-gate record to fill in (one row per artifact and device):

| Platform | Arch | Artifact SHA-256 | Signer | Environment (device/OS/page size) | Install | Play+seek+resume | Subtitle sync | Graceful failure | Upgrade | Evidence |
|---|---|---|---|---|---|---|---|---|---|---|
| | | | | | | | | | | |
