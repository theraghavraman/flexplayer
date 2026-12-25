# Playback benchmark (macOS)

`qa/playback_benchmark.dart` is a separate test app, not part of FlexPlayer. It plays a list of clips in a real window and writes one JSON line per run: decoder, dropped frames, audio sync, processor and graphics use, start and seek times. Build it like the Mac app with this file as the target, then run it with `FLEX_BENCH_PLAN` and `FLEX_BENCH_OUT` (format at the top of the file).

Two things that mislead:

- **mpv's own drop count is not enough.** It stayed at 0 while a third of the frames never reached the screen. `drawn`, `late` and the gaps need a small library, loaded with `DYLD_INSERT_LIBRARIES`, that exports `flexbench_stats` and counts new buffers returned by `media_kit_video.SafeResizableTexture.copyPixelBuffer`. Without it they are null.
- **Keep the window visible.** macOS slows down covered windows, and every clip then drops frames.

## 1.7.2 against 1.7.3

MacBook with M2 and 8 GB, macOS 27.3, 60 Hz, 1600x1200 pixel window, 4 seconds per run, 26 December 2026. 60 fps clips unless noted. Clips: Big Buck Bunny (Blender Foundation, CC BY 3.0) at 4K60, re-encoded with ffmpeg; HDR10 and Dolby Vision from Jellyfin's test videos (CC BY-SA 4.0).

| Clip | Frames shown per second | Frames dropped by mpv | Graphics use |
|---|---|---|---|
| 1080p H.264 (control) | 59.6 -> 59.9 | 0 -> 0 | 10% -> 9% |
| 1440p H.264 | 42.2 -> 59.9 | 0 -> 0 | 14% -> 8% |
| 1440p HEVC | 49.8 -> 60.0 | 0 -> 0 | 15% -> 8% |
| 4K H.264, five starts | 40.8 to 59.8 -> 56.6 to 59.8 | 0 -> 0 | similar (full-size drawing in both) |
| 4K HEVC 10-bit | 59.6 -> 59.8 | 0 -> 0 | 24% -> 17% |
| 4K AV1 10-bit (software) | 56.1 -> 59.4 | 11 -> 0 | 18% -> 2% |
| 4K VP9 (software) | 59.7 -> 59.7 | 0 -> 0 | 17% -> 2% |
| 4K HDR10 HEVC | 59.6 -> 59.7 | 0 -> 0 | 51% -> 21% |
| 8K HEVC, 30 fps, two starts | 28.9, 29.7 -> 29.6, 30.1 | 0 -> 0 | 29% -> 16% |

The old frame loss depends on where frames fall between two refreshes, so it comes and goes: 4K HEVC 10-bit also ran at 46 and 47 in 1.7.2 on other starts.

Tried and left out, because it did not help: direct rendering, other decoder thread counts, skipping the loop filter, `hr-seek-framedrop`, and sharper downscaling.

Not measured: Android, Windows and Linux.
