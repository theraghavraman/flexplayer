# FlexPlayer 1.4.0 (+7)

Milestone 1.4 of the expanded QA audit, "premium daily playback".

## Changes

| Feature | Android | Mac | Where |
|---|---|---|---|
| Seek bar with chapter/bookmark marks, A-B range, live preview | ✓ (drag) | ✓ (hover, drag) | `lib/seek_bar.dart` |
| Chapters: list, next/previous | ✓ | ✓ (⇧⌘←/→) | `_readChapters`, `_jumpChapter` |
| Bookmarks per video | ✓ | ✓ (⌘D, ⇧⌘D) | `BookmarkStore` |
| A-B repeat (mpv `ab-loop-a/b`) | ✓ | ✓ (⌘R) | `AbLoop`, `_toggleAbLoop` |
| Sleep timer: minutes or end of video | ✓ | ✓ | `SleepTimer` |
| 5-band equalizer with presets, remembered | ✓ | ✓ | `equalizerFilter` (FFmpeg `equalizer` only: the macOS engine has no `volume` filter) |
| Subtitle style: size, colour, box, height, remembered | ✓ (Flutter text) | ✓ (libass: `sub-scale`, `sub-color`, `sub-back-color` box, `sub-pos`) | `SubtitleStyle` |
| Picture-in-picture: auto on Home, button, back 10 s / play-pause / forward 10 s | ✓ | – (not practical for a Flutter video surface) | `MainActivity` |
| Media notification, lock screen, headset buttons | ✓ (`PlaybackService`, framework MediaSession) | ✓ (Now Playing, media keys) | `PlaybackService.kt`, `NowPlaying` (Swift) |
| Audio focus (calls, other apps), unplugged headphones | ✓ | – | `PlaybackService.kt` |
| Play in background (opt-in) | ✓ | – | `PlayerSettings.backgroundPlay` |
| Screen lock (touches and Back blocked) | ✓ | – | `_LockOverlay` |
| Screen rotation lock: auto, landscape, portrait, match video | ✓ | – | `_applyOrientation` |
| Pinch to zoom (mpv `video-zoom`, 1–4×) | ✓ (two fingers) | ✓ (trackpad) | `_pinchZoom` |
| Keep window on top | – | ✓ (⌘T) | `setKeepOnTop` |
| Remembered hardware decoding, deinterlacing | ✓ | ✓ | `PlayerSettings` |

New Android permissions: `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_MEDIA_PLAYBACK`; the activity supports picture-in-picture. No new Gradle or pub dependencies (framework APIs only).

## Fixed while testing

- The seek bar inside the player controls overflowed its bar, so it and the play button could not be clicked; fixed heights.
- media_kit keeps the controls it was first given, so marks, the A-B range, the sleep indicator and the top bar were stale (the top bar kept its portrait layout after rotating, and showed "FlexPlayer" instead of the file name); they now update through a `ValueNotifier` and a self-measuring top bar.
- The equalizer used FFmpeg's `volume` filter, missing from the macOS engine ("Audio filter initialization failed"); headroom now comes from lowering all bands.
- The subtitle box used an ASS style override that mpv 0.36 ignores at runtime; it now uses `sub-back-color`.
- media_kit paused playback by itself when the app went to the background, defeating "Play in background"; the app's own lifecycle handling decides now.
- Mac menus were rebuilt on every state change, so a menu click could be lost; they are built once.

## Verification

- `flutter analyze lib test integration_test qa/capture_probe.dart`: no errors or warnings (only the `material.dart` deprecation notice). `flutter test test`: 53 passed (new: equalizer, subtitle style, settings, bookmarks, A-B, chapters, sleep timer). Host QA suites 18/8/14/25/15 pass; audit edge test 4/4. Logs in `qa/results/v1.4.0/`.
- Mac app: seek bar click-to-seek, chapter ticks and bookmark tick, Previous Chapter, A-B loop (stays between the marks), bookmark, Cinema/Bass boost presets without errors, subtitle style (150%, yellow, box, raised) applied live and after relaunch, Keep on Top (window level 3, back to 0), Now Playing (title, duration, elapsed, rate) and a media play/pause command, sleep timer pausing at 1:59.5 of a 2:00 clip.
- Android emulator (API 36, arm64): media session PLAYING with title, foreground service type mediaPlayback, media notification; MEDIA_PAUSE / PLAY / HEADSETHOOK / PLAY_PAUSE / NEXT keys; screen lock overlay, taps and Back blocked, unlock; Home → picture-in-picture (pinned, 16:9) with its buttons, expand back; play in background (still PLAYING after Home, position advancing); landscape lock (ROTATION_90); equalizer preset applied without error; landscape top bar.

## Not verified

- The seek preview picture and pinch zoom: they need real hover/touch input, and the emulator cannot show video.
- Audio focus with a real phone call, and unplugging headphones (system broadcasts that cannot be sent from the shell).
- Android 8–11 picture-in-picture on Home (only Android 16 was tested).
