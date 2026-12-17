import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../db.dart';
import '../player.dart';

/// Now Playing screen with the simulated player controls.
class NowPlayingScreen extends ConsumerWidget {
  const NowPlayingScreen({super.key});

  Future<void> _run(
    BuildContext context,
    Future<void> Function() action,
  ) async {
    try {
      await action();
    } catch (_) {
      if (!context.mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not update playback')),
      );
    }
  }

  String _statusLabel(PlaybackStatus status) {
    switch (status) {
      case PlaybackStatus.idle:
        return 'Nothing playing';
      case PlaybackStatus.playing:
        return 'Playing';
      case PlaybackStatus.completed:
        return 'Completed';
      case PlaybackStatus.skipped:
        return 'Skipped';
      case PlaybackStatus.disliked:
        return 'Disliked';
      case PlaybackStatus.interrupted:
        return 'Partial listen saved';
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(playerProvider);
    final player = ref.read(playerProvider.notifier);
    final speed = ref.watch(settingsProvider).speedMultiplier;
    final track = state.track;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Now Playing')),
      body: track == null
          ? const Center(child: Text('Nothing is playing.'))
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Spacer(),
                    Icon(
                      Icons.album,
                      size: 112,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(height: 24),
                    Text(
                      track.trackName,
                      style: theme.textTheme.headlineSmall,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '${track.trackArtist} • ${track.playlistGenre}',
                      style: theme.textTheme.titleMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '${_statusLabel(state.status)} • ${speed}x',
                      style: theme.textTheme.bodyMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 24),
                    LinearProgressIndicator(value: state.progress),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(formatMilliseconds(state.positionMs)),
                        Text(
                          '${(state.progress * 100).round()}% • '
                          '${formatMilliseconds(state.durationMs)}',
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: state.eventRecorded
                              ? null
                              : () => unawaited(_run(context, player.skip)),
                          icon: const Icon(Icons.skip_next),
                          label: const Text('Skip'),
                        ),
                        FilledButton.tonalIcon(
                          onPressed: () =>
                              unawaited(_run(context, player.toggleLike)),
                          icon: Icon(
                            state.liked
                                ? Icons.favorite
                                : Icons.favorite_border,
                          ),
                          label: Text(state.liked ? 'Liked' : 'Like'),
                        ),
                        OutlinedButton.icon(
                          onPressed: state.eventRecorded
                              ? null
                              : () => unawaited(_run(context, player.dislike)),
                          icon: const Icon(Icons.thumb_down),
                          label: const Text('Dislike'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () =>
                              unawaited(_run(context, player.replay)),
                          icon: const Icon(Icons.replay),
                          label: const Text('Replay'),
                        ),
                      ],
                    ),
                    const Spacer(),
                  ],
                ),
              ),
            ),
    );
  }
}
