# FlexPlayer 1.3.0 (+6)

Milestone 1.3 of the expanded QA audit, "core reliability & native capture". FP-01 to FP-04 were fixed in 1.2.0.

## Changes

| Area | Change | Where |
|---|---|---|
| Native capture | mpv writes the PNG itself (`screenshot-to-file`) with `screenshot-high-bit-depth` and `screenshot-tag-colorspace`: 16-bit for 10-bit/HDR sources, no pixel buffer in Dart. Used when the frame is not rotated and the engine has a PNG encoder (Android's libmpv does; the macOS media_kit FFmpeg build does not, so after one failed attempt the Mac goes straight to the 8-bit grab). | `lib/frame_grab.dart` `captureFrameToFile`, `markNativeCaptureUnsupported` |
| Validation | PNG signature, IHDR (size, legal bit depth/colour type) and a final IEND chunk are checked before a native capture is kept; failures delete the file. Android `saveImage` already rejects non-PNG data (FP-04). | `parsePngHeader`, `validatePngFile` |
| Rotation | The 8-bit grab is turned to match the display: file rotation tag plus the Rotation setting (`video-out-params/rotate`). Subtitles are left out on rotated video because mpv draws them before rotation (they would be sideways); the message says so. | `grabFrame`, `rotateImageClockwise`, `lib/main.dart` `_screenshot` |
| Anamorphic | Confirmed: captures use the display shape (720×480 at SAR 32:27 → 853×480). | probe |
| Frame identity | A capture is dropped, with a message, if the video, playlist entry or player state changed while it ran. Captures are refused while a file is opening or closing. Temporary files are always removed. | `_captureToken`, `_mediaGeneration` |
| Honest fallback | When a loaded video's frame cannot be read, the screen is captured and the message says so (from 1.2.0). Screen captures are capped at 3840 px exactly (was 3841 through rounding). | `_captureScreen` |
| File opening | Open, close and add-to-playlist go through a queue: one runs at a time, a new open or close replaces waiting ones (latest wins), adds keep their order, errors reach the caller. Replaces the old behaviour of silently ignoring a request that arrived while another was running. | `lib/action_queue.dart`, `_openItems`, `_closePlayer` |

## Verification

- `flutter analyze lib test integration_test qa/capture_probe.dart`: no errors or warnings (only the Flutter `material.dart` deprecation notice).
- `flutter test test`: 42 passed (new: open queue ×4, PNG header/file checks ×3, pixel-exact rotation).
- Host QA suites: config 18, folder 8, screenshot 14, subtitle 25, media 15 — all pass. Expanded audit `native_edge_test.py`: 4/4 PASS. Logs in `qa/results/v1.3.0/`.
- Capture probe (`qa/capture_probe.dart`, built as a separate Mac app, results in `qa/results/v1.3.0/capture_probe_macos.json`):

| Clip | Shown as | Capture | Time |
|---|---|---|---|
| 4K60 H.264 | 3840×2160 | 3840×2160 | 351 ms |
| 10-bit HEVC, BT.2020/PQ tags | 1920×1080 | 1920×1080, 8-bit (macOS engine has no PNG writer) | 114 ms |
| 1280×720 tagged 90° | 720×1280 | 720×1280, oriented as shown | 87 ms |
| 720×480 SAR 32:27 | 853×480 | 853×480 | 29 ms |
| 8K HEVC | 7680×4320 | 7680×4320 | 1368 ms |
| nothing loaded | – | no capture, no file left | – |

- Mac app (by hand): 4K capture 3840×2160 twice (native attempt, then remembered fallback); Rotation 90° → 2160×3840 matching the screen, subtitles left out with a note; rotated-file clip 720×1280; opening another file during an 8K capture → "The video changed during the capture, so the screenshot was not saved", no file; four files opened back to back → the last one plays, playlist 1 of 1.
- Android emulator (API 36, arm64, 16 KB pages): permission prompt, library with thumbnails/duration/quality badges, playback with subtitles, Take screenshot from the compact menu → saved to Pictures/FlexPlayer through MediaStore, with the "Video frame unavailable, saved a … screen capture" message, 1728×3840.

## Not verified / not done

- Android video-frame capture, including the 16-bit native path: the emulator cannot create mpv's GL context (EGL_BAD_ATTRIBUTE), so its video is black. Needs a real phone; with hardware decoding straight to the screen (mediacodec embed) mpv may have no frame to read, in which case the screen-capture fallback applies.
- HDR tone mapping of captures: the HDR test clip is synthetic; its capture matches what the app shows, but there is no separate tone-mapped SDR copy.
- High bit depth on the Mac needs a newer engine (mpv 0.37's `rgba64` raw format, or an FFmpeg build with the PNG encoder).
- Audit milestones 1.4 and later (PiP and background playback, native subtitle rendering on Android, seek preview, SQLite library, network browsing, signing and notarisation).
