# FlexPlayer 1.6.0 (+9)

Windows support and the first public release builds for Android, macOS and Windows.

## Downloads

| Platform | File |
|---|---|
| Android, most phones (64-bit ARM) | `FlexPlayer-v1.6.0-android-arm64-v8a.apk` |
| Android, older 32-bit phones | `FlexPlayer-v1.6.0-android-armeabi-v7a.apk` |
| Android, emulators / x86 Chromebooks | `FlexPlayer-v1.6.0-android-x86_64.apk` |
| macOS (Apple Silicon and Intel) | `FlexPlayer-v1.6.0-macOS.dmg` or `FlexPlayer-v1.6.0-macOS.zip` |
| Windows 10/11, 64-bit, installer | `FlexPlayer-v1.6.0-windows-x64-setup.exe` |
| Windows 10/11, 64-bit, portable | `FlexPlayer-v1.6.0-windows-x64.zip` |

- **Android:** these APKs are signed with the FlexPlayer release key. A copy built before 1.6.0 used a different key, so uninstall it once before installing this one; later versions will then update in place.
- **macOS:** not notarized. On first launch, open System Settings → Privacy & Security and choose **Open Anyway**.
- **Windows:** not code-signed. If SmartScreen warns, choose **More info → Run anyway**. The installer needs no administrator rights and adds FlexPlayer to the Start menu and the "Open with" list.

## Changes

| Area | Change | Where |
|---|---|---|
| Windows app | New Windows runner with the same native bridge as the Mac: Open Media (multiple files), Load Subtitle and Add Folder dialogs; files and folders dropped on the window or passed on the command line ("Open with") play in Explorer's order; keep window on top. | `native/windows/runner/flutter_window.cpp` |
| Secrets on Windows | OpenSubtitles API key and sign-in token are kept in Windows Credential Manager (`FlexPlayer/<key>`), not in plain settings. | `flutter_window.cpp` |
| Windows paths | Local files such as `C:\Videos\film.mkv` are accepted on Windows only; network share paths stay blocked as on other platforms. Library cache, error log and downloaded subtitles go to `%APPDATA%\FlexPlayer`; screenshots to `Pictures\FlexPlayer`, with **Show in Explorer**. | `playback_policy.dart`, `native_bridge.dart`, `main.dart` |
| Releases | One workflow builds all three platforms on every push; a `vX.Y.Z` tag publishes a GitHub release with signed APKs, a Mac disk image and zip, and a Windows installer and portable zip (with the Visual C++ runtime included). | `.github/workflows/build.yml`, `packaging/windows/FlexPlayer.iss` |

## Validation

The CI builds every platform and runs `flutter analyze` on all of them, plus the Dart tests and the APK architecture check on Android and the tests on macOS. A new test covers Windows paths. The Windows app has been compiled in CI but not yet tried by hand on a Windows PC.
