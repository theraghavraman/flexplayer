# FlexPlayer 1.7.3 (+14)

Smoother 2K, 4K and 8K video.

| Download | File |
|---|---|
| Android, most phones (64-bit ARM) | `FlexPlayer-v1.7.3-android-arm64-v8a.apk` |
| Android, older 32-bit phones | `FlexPlayer-v1.7.3-android-armeabi-v7a.apk` |
| Android, emulators / x86 Chromebooks | `FlexPlayer-v1.7.3-android-x86_64.apk` |
| macOS | `FlexPlayer-v1.7.3-macOS.dmg` or `FlexPlayer-v1.7.3-macOS.zip` |
| Windows 10/11, 64-bit, installer | `FlexPlayer-v1.7.3-windows-x64-setup.exe` |
| Windows 10/11, 64-bit, portable | `FlexPlayer-v1.7.3-windows-x64.zip` |

Check a download against `SHA256SUMS.txt` in the release.

## Mac
- **Steadier frame timing.** Frames that finished just before and just after a screen refresh used to replace each other, so 1440p and 4K at 60 fps could show only 41 to 50 frames a second while the player counted no drops. Each refresh now takes the next frame.
- **4K AV1 without hitches.** The decoder works slightly ahead, so one heavy frame no longer freezes the picture on Macs without an AV1 decoder (before the M3).
- **Less graphics work.** Video larger than the window is drawn at window size. Screenshots keep the video's full size.
- **Dolby Vision profile 5 colours.** These files showed green or purple and now look natural. Saved screenshots of them still have the old colours.
- 10-bit video is dithered, which hides colour bands.

## Android
- 2K, 4K and 8K video, and the seek preview, are drawn at the size of the screen instead of at full size. **Not yet tried on a phone.**

## All platforms
- If a video keeps stuttering, FlexPlayer says why once, and offers to turn hardware decoding on when it was off. Drop counts from one playlist entry no longer carry into the next.

## Known limits
- VP9 is decoded on the processor on the Mac, because the bundled media engine has no VP9 hardware support. 4K at 60 fps plays smoothly on an M2.
- Seeking in 4K AV1 can take a few seconds when the file has few keyframes.
- Dolby Vision's per-scene brightness data is not applied.

Measurements: `qa/README_playback_benchmark.md`. Everything in 1.7.2 is included; see `RELEASE_NOTES_1.7.2.md`.

## Upgrading
Installs over 1.6.x and 1.7.x when signed with the same FlexPlayer key. Builds
before 1.6.0 used a different key: uninstall that copy first (watch history and
settings are not carried over).
