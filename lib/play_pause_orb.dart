import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import 'app_theme.dart';

/// The big play/pause button over the video: a warm gradient disc with the
/// icon cut out of it, so it reads at a glance over any picture.
class PlayPauseOrb extends StatelessWidget {
  const PlayPauseOrb({super.key, required this.player, this.size = 72});

  final Player player;
  final double size;

  @override
  Widget build(BuildContext context) => StreamBuilder<bool>(
        stream: player.stream.playing,
        initialData: player.state.playing,
        builder: (context, snap) {
          final playing = snap.data ?? false;
          return Semantics(
            button: true,
            label: playing ? 'Pause' : 'Play',
            child: Tooltip(
              message: playing ? 'Pause' : 'Play',
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: FlexTheme.accentGradient,
                  boxShadow: [BoxShadow(color: Color(0x66FF6A3D), blurRadius: 24, offset: Offset(0, 6))],
                ),
                child: Material(
                  type: MaterialType.transparency,
                  shape: const CircleBorder(),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: player.playOrPause,
                    child: SizedBox(
                      width: size,
                      height: size,
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 160),
                        transitionBuilder: (child, a) => ScaleTransition(scale: a, child: child),
                        child: Icon(
                          playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                          key: ValueKey(playing),
                          size: size * 0.56,
                          color: FlexTheme.canvas,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      );
}
