import 'package:media_kit/media_kit.dart';

import 'playback_policy.dart';

Future<void> applyPlaybackSafety(NativePlayer player) async {
  const optional = {'load-scripts': 'no', 'ytdl': 'no'};
  final settings = {...playbackSafetyOptions};
  // Script-free engine builds do not expose these properties.
  for (final option in optional.entries) {
    if ((await player.getProperty(option.key)).isNotEmpty)
      settings[option.key] = option.value;
  }
  for (final option in settings.entries) {
    await player.setProperty(option.key, option.value);
    if (await player.getProperty(option.key) != option.value) {
      throw StateError(
        'The media engine did not accept a required safety setting.',
      );
    }
  }
}

/// media_kit's standard open writes a playlist file for mpv to parse. Use
/// individual loadfile commands so playlist-file expansion can stay disabled.
Future<void> loadApprovedQueue(
  NativePlayer player,
  List<Media> media,
  int index, {
  bool play = true,
}) async {
  await player.stop();
  player.current = [];
  await player.setProperty('pause', 'yes');
  for (final item in media) {
    await player.add(item);
  }
  await player.setProperty('playlist-pos', '$index');
  if (play) await player.play();
}
