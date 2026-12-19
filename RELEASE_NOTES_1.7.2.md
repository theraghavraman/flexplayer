# FlexPlayer 1.7.2 (+13)

Delete comes to the Mac and Windows library.

| Download | File |
|---|---|
| Android, most phones (64-bit ARM) | `FlexPlayer-v1.7.2-android-arm64-v8a.apk` |
| Android, older 32-bit phones | `FlexPlayer-v1.7.2-android-armeabi-v7a.apk` |
| Android, emulators / x86 Chromebooks | `FlexPlayer-v1.7.2-android-x86_64.apk` |
| macOS | `FlexPlayer-v1.7.2-macOS.dmg` or `FlexPlayer-v1.7.2-macOS.zip` |
| Windows 10/11, 64-bit, installer | `FlexPlayer-v1.7.2-windows-x64-setup.exe` |
| Windows 10/11, 64-bit, portable | `FlexPlayer-v1.7.2-windows-x64.zip` |

Check a download against `SHA256SUMS.txt` in the release.

## Library
- **Delete on Mac and Windows.** A video's details sheet now has Delete on desktop too. The file moves to the Trash (macOS) or the Recycle Bin (Windows), so you can restore it from there. The library, favorites, playlists and watch history forget it, as on Android.

Everything in 1.7.1 is included; see `RELEASE_NOTES_1.7.1.md`.

## Upgrading
Installs over 1.6.x, 1.7.0 and 1.7.1 when signed with the same FlexPlayer key. Builds
before 1.6.0 used a different key: uninstall that copy first (watch history and
settings are not carried over).
