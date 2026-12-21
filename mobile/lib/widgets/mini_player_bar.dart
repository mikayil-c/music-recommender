import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../player.dart';
import '../theme.dart';

/// Compact playback bar shown above the bottom navigation while a track
/// is loaded.
class MiniPlayerBar extends ConsumerWidget {
  const MiniPlayerBar({super.key});

  Future<void> _toggle(WidgetRef ref, PlayerState state) async {
    final player = ref.read(playerProvider.notifier);
    try {
      await (state.canPause ? player.pause() : player.resume());
    } catch (_) {
      // Playback errors are surfaced by the Now Playing screen.
    }
  }

  Widget _artwork(PlayerState state) {
    final fallback = Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        gradient: AppPalette.brandGradient,
        borderRadius: BorderRadius.circular(12),
      ),
      child: const Icon(Icons.music_note, color: Colors.white, size: 22),
    );
    final url = state.preview?.artworkUrl100;
    if (url == null || url.isEmpty) {
      return fallback;
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Image.network(
        url,
        width: 44,
        height: 44,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) => fallback,
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(playerProvider);
    final track = state.track;
    if (track == null) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final canToggle = state.canPause || state.canResume;
    return Material(
      color: theme.colorScheme.surfaceContainerHigh,
      child: InkWell(
        onTap: () => context.push('/now-playing'),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRect(
              child: Align(
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: state.progress.clamp(0.0, 1.0),
                  child: Container(
                    height: 2,
                    color: theme.colorScheme.primary,
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
              child: Row(
                children: [
                  _artwork(state),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          track.trackName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          track.trackArtist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: canToggle
                        ? () => unawaited(_toggle(ref, state))
                        : null,
                    tooltip: state.canPause ? 'Pause preview' : 'Play preview',
                    iconSize: 34,
                    color: theme.colorScheme.primary,
                    icon: Icon(
                      state.canPause
                          ? Icons.pause_circle_filled
                          : Icons.play_circle_fill,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
