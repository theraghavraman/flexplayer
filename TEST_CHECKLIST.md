# Release test checklist (target-device tests NOT EXECUTED)

See the detailed matrix and expected results in `QA_REPORT.md` (sections 5–6). Use the synthetic files under `qa/fixtures/` and collect logs from each target OS/ABI. Host checks in `qa/results/` are separate from app acceptance.

- [ ] Release APKs and macOS app build successfully and have correct architectures and signatures.
- [ ] Dart unit and native integration tests pass on the intended device matrix.
- [ ] Physical phone and Mac tests: codecs, local files, streaming, audio/subtitles, gestures, fullscreen, screenshots, resume, error handling and long-duration stress.
- [ ] Confirm release signing, notarization, 16 KB Android page-size compatibility, and licensing obligations.

## 1.1.0 additions (NOT EXECUTED)

- [ ] First launch on Android 13+, 14+ and 12 or older: the permission prompt appears once; "Allow" lists videos by folder; "Don't allow" shows the explanation with Allow access, Open settings, Open files and Open network stream.
- [ ] Android 14 "Select photos and videos": only picked videos appear, with the "Choose more" notice.
- [ ] Folders match the phone's file manager (Camera, WhatsApp Video, Telegram, Download, SD card); counts, sizes and thumbnails are right; folder and video sorting, grid/list and search work; pull to refresh picks up a newly recorded video.
- [ ] Tapping a video plays the folder from that video; Next/Previous move through the folder; Back returns to the folder, then to the folder list, then leaves the app.
- [ ] Continue watching shows partly watched videos with the right remaining time; "Play from start" ignores the saved position.
- [ ] A folder with more than 500 videos opens quickly (the playlist is a 500-video window).
- [ ] Android 10: library videos play (direct file paths rely on `requestLegacyExternalStorage`); otherwise they fall back to content URIs.
- [ ] Online subtitles without a key show the setup card; with a key the section searches as soon as the Subtitles sheet opens; results show "Matches this file" for hash matches; tapping one downloads it, selects it and shows it in the track list; the subtitle loads again when the video is reopened.
- [ ] Automatic download: a 15+ minute movie without subtitles in the preferred language gets an exact-match subtitle by itself; camera/chat videos and short clips do not trigger a search.
- [ ] Sign-in raises the daily limit; an expired sign-in falls back to a guest download; the daily-limit message (HTTP 406) is readable.
- [ ] Mac: the library lists Movies/Downloads/Desktop videos, macOS folder prompts appear once, File → Library returns from the player.


## 1.2.0 UI and reliability checks (target-device checks pending)

- [ ] Launch at a narrow phone width (~320 dp) and a wide desktop window (1280 px); verify folder cards, search, and quick actions without clipped labels.
- [ ] Increase system text size; verify search, sorting, grid/list rows, sheets and buttons remain usable.
- [ ] Play a file; resize the desktop window or rotate a phone; verify title and available controls, including compact More menu, screenshot, subtitle and playlist actions.
- [ ] Try an invalid URL in the stream dialog; verify inline validation without dismissing it. Cancel, then open a valid stream.
- [ ] Revoke media permission with a folder open; resume the app and verify old folder content disappears. Grant access again and verify rescan.
- [ ] Simulate a failed media scan and retry. Verify previously available items stay usable on transient refresh errors.
- [ ] Open and dismiss the subtitle/audio/playlist sheets during asynchronous actions; verify no disposed-state errors and no subtitle applied to a different video.
- [ ] Start, close and reopen media; verify correct resume position, no hidden playback, and repeated open/close does not break the player.
- [ ] Run `flutter analyze --no-fatal-infos --no-fatal-warnings lib test integration_test` and `flutter test test` on Flutter stable.
- [ ] Run the existing native integration playback tests on Android and macOS. Verify the new UI visually on actual devices.
