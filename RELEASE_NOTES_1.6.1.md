# FlexPlayer 1.6.1 (+10)

Player fixes and 30-second skip buttons.

## Downloads

| Platform | File |
|---|---|
| Android, most phones (64-bit ARM) | `FlexPlayer-v1.6.1-android-arm64-v8a.apk` |
| Android, older 32-bit phones | `FlexPlayer-v1.6.1-android-armeabi-v7a.apk` |
| Android, emulators / x86 Chromebooks | `FlexPlayer-v1.6.1-android-x86_64.apk` |
| macOS (Apple Silicon and Intel) | `FlexPlayer-v1.6.1-macOS.dmg` or `FlexPlayer-v1.6.1-macOS.zip` |
| Windows 10/11, 64-bit, installer | `FlexPlayer-v1.6.1-windows-x64-setup.exe` |
| Windows 10/11, 64-bit, portable | `FlexPlayer-v1.6.1-windows-x64.zip` |

- **Android:** signed with the same key as 1.6.0, so it installs over 1.6.0.
- **macOS:** not notarized. On first launch, open System Settings → Privacy & Security and choose **Open Anyway**.
- **Windows:** not code-signed. If SmartScreen warns, choose **More info → Run anyway**.

## Changes

| Area | Change | Where |
|---|---|---|
| Space bar (Mac and Windows) | Space now plays and pauses whenever the player is showing. Before, a video started from the library left keyboard focus on the hidden library, so Space did nothing until the video was clicked. Space no longer presses the last button clicked, and does nothing while typing in a text field or while a dialog is open. | `lib/main.dart` (`_onKey`, player `Shortcuts`, library `ExcludeFocus`) |
| 30-second skip | New **Back 30 seconds** and **Forward 30 seconds** buttons: beside Play/Pause on Mac and Windows, beside Fullscreen on Android. | `lib/main.dart` (`_skip`) |
| Mac disk image | The mounted FlexPlayer disk now shows the FlexPlayer logo on the desktop, in its Finder window and in Get Info (it was a plain drive). Finder's sidebar still draws it as a grey disk outline, as it does for every disk. | `packaging/macos/make_dmg.sh` |
