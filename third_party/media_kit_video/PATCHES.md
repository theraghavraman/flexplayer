# Changes to media_kit_video 2.0.1

A copy of https://pub.dev/packages/media_kit_video/versions/2.0.1 (MIT, see
LICENSE) without its example. Used through `dependency_overrides` in the app's
pubspec.yaml. Every change is marked "FlexPlayer patch".

- **macOS, `TextureHW.swift`, `SwappableObjectManager.swift`, `VideoOutput.swift`:**
  up to two finished frames wait and each screen refresh takes one, with five
  buffers instead of three. Before, only the newest frame was kept, which lost
  up to a third of the frames of 60 fps video when they finished close to a refresh.
- **macOS, `VideoOutput.swift`:** `setSize` redraws at once, also while paused.
- **Desktop, `native_video_controller/real.dart`:** a size from `setSize` or the
  configuration is no longer replaced by the video's own size.
- **Android, `android_video_controller/real.dart`:** the surface is at most the
  size of the screen, or of the configured width and height.
- `fit_video_size.dart` is new and exported; the minimum Dart version is 3.0.

Only the copies under `macos/Classes/plugin/common` were changed, not
`common/darwin` or `ios`, which FlexPlayer does not build.

To update: copy the new version here, apply these changes again and run
`qa/playback_benchmark.dart`.
