# Capture probe (macOS)

`qa/capture_probe.dart` is a separate test app, not part of FlexPlayer. It plays every video in a folder, pauses, captures the frame with the app's own capture code (`captureFrameToFile` and `grabFrame`) and writes what mpv reports showing and what each capture produced to a JSON file, then quits.

Build it like the Mac app, with `qa/capture_probe.dart` as the target file, then run:

    FLEX_PROBE_FIXTURES=/path/to/clips FLEX_PROBE_OUT=/path/to/results.json FlexProbe.app/Contents/MacOS/FlexPlayer

The 1.3.0 clips were made with FFmpeg 7.1: `testsrc2` as 4K60 H.264; 10-bit HEVC tagged BT.2020/PQ with `setparams`; 1280×720 H.264 remuxed with `-display_rotation 90`; 720×480 with `setsar=32/27`; 8K HEVC. Results: `qa/results/v1.3.0/capture_probe_macos.json`.
