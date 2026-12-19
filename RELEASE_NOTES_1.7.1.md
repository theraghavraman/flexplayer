# FlexPlayer 1.7.1 (+12)

A reliability and privacy update. No new screens; things you already use work
more dependably.

| Download | File |
|---|---|
| Android, most phones (64-bit ARM) | `FlexPlayer-v1.7.1-android-arm64-v8a.apk` |
| Android, older 32-bit phones | `FlexPlayer-v1.7.1-android-armeabi-v7a.apk` |
| Android, emulators / x86 Chromebooks | `FlexPlayer-v1.7.1-android-x86_64.apk` |
| macOS | `FlexPlayer-v1.7.1-macOS.dmg` or `FlexPlayer-v1.7.1-macOS.zip` |
| Windows 10/11, 64-bit, installer | `FlexPlayer-v1.7.1-windows-x64-setup.exe` |
| Windows 10/11, 64-bit, portable | `FlexPlayer-v1.7.1-windows-x64.zip` |

Check a download against `SHA256SUMS.txt` in the release.

## Playback
- A finished episode no longer resumes near its end when the playlist moved on by itself.
- A-B repeat and zoom no longer carry over to the next video or a live stream.
- The lock screen and Now Playing show the right position after a seek while paused and after a speed change.

## Android
- No more playing over a phone call; a video you paused yourself after an interruption stays paused.
- The media notification no longer sticks after opening and closing a video at once.
- Choosing a subtitle file no longer freezes the app; files over 20 MB are refused.
- Broken thumbnails after a full disk are fixed.
- Stream passwords never appear in titles or on the lock screen.
- App data is no longer included in Android backups or phone-to-phone transfers (stream addresses can contain passwords).

## Library
- Folders you allow later (for example after a macOS permission prompt) now appear without a rebuild.
- Adding a folder, rebuilding or deleting during a scan is no longer lost.
- An offline network share no longer freezes the app on desktop.
- With "selected videos only" on Android 14+, videos you stopped sharing are not shown at launch.

## Subtitles, network and privacy
- An interrupted subtitle download is never used as a broken file.
- An OpenSubtitles key problem no longer signs you out.
- The optional error log hides passwords, link tokens and your folder names.
- Media-server search only follows answers on your own network; large folders stop at 5,000 items.
- Settings → **Licenses** lists the open-source licenses.

## Upgrading
Installs over 1.6.x and 1.7.0 when signed with the same FlexPlayer key. Builds
before 1.6.0 used a different key: uninstall that copy first (watch history and
settings are not carried over).
