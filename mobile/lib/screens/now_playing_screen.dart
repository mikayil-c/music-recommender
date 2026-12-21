import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../player.dart';

/// Now Playing screen with real 30-second preview playback controls.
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
      case PlaybackStatus.resolving:
        return 'Finding preview...';
      case PlaybackStatus.loading:
        return 'Loading preview...';
      case PlaybackStatus.playing:
        return 'Playing';
      case PlaybackStatus.paused:
        return 'Paused';
      case PlaybackStatus.completed:
        return 'Completed';
      case PlaybackStatus.skipped:
        return 'Skipped';
      case PlaybackStatus.disliked:
        return 'Disliked';
      case PlaybackStatus.interrupted:
        return 'Partial listen saved';
      case PlaybackStatus.error:
        return 'Playback error';
    }
  }

  Widget _artwork(BuildContext context, PlayerState state) {
    final theme = Theme.of(context);
    final placeholder = Container(
      width: 160,
      height: 160,
      decoration: BoxDecoration(
        color: theme.colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(
        Icons.album,
        size: 96,
        color: theme.colorScheme.onSecondaryContainer,
      ),
    );
    final artworkUrl = state.preview?.artworkUrl100;
    if (artworkUrl == null || artworkUrl.isEmpty) {
      return placeholder;
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Image.network(
        artworkUrl,
        width: 160,
        height: 160,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) => placeholder,
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(playerProvider);
    final player = ref.read(playerProvider.notifier);
    final track = state.track;
    final theme = Theme.of(context);
    final canLike =
        track != null &&
        !state.isBusy &&
        state.status != PlaybackStatus.error &&
        state.status != PlaybackStatus.idle;
    final canReplay =
        track != null &&
        state.status != PlaybackStatus.idle &&
        !state.isBusy &&
        state.status != PlaybackStatus.error;
    return Scaffold(
      appBar: AppBar(title: const Text('Now Playing')),
      body: track == null
          ? const Center(child: Text('Nothing is playing.'))
          : SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(child: _artwork(context, state)),
                    const SizedBox(height: 24),
                    Text(
                      track.trackName,
                      style: theme.textTheme.headlineSmall,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      track.trackArtist,
                      style: theme.textTheme.titleMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      track.playlistGenre,
                      style: theme.textTheme.bodyMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '30-second preview',
                      style: theme.textTheme.labelMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    if (state.isBusy)
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          const SizedBox(width: 12),
                          Text(_statusLabel(state.status)),
                        ],
                      )
                    else if (state.status == PlaybackStatus.error)
                      Text(
                        state.errorMessage ??
                            'Preview not available for this track',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                        textAlign: TextAlign.center,
                      )
                    else
                      Text(
                        _statusLabel(state.status),
                        style: theme.textTheme.bodyMedium,
                        textAlign: TextAlign.center,
                      ),
                    const SizedBox(height: 20),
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
                    const SizedBox(height: 20),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (state.canPause || state.canResume)
                          OutlinedButton.icon(
                            onPressed: () => unawaited(
                              _run(
                                context,
                                state.canPause ? player.pause : player.resume,
                              ),
                            ),
                            icon: Icon(
                              state.canPause
                                  ? Icons.pause
                                  : Icons.play_arrow,
                            ),
                            label: Text(state.canPause ? 'Pause' : 'Play'),
                          ),
                        OutlinedButton.icon(
                          onPressed: state.canFinalize
                              ? () => unawaited(_run(context, player.skip))
                              : null,
                          icon: const Icon(Icons.skip_next),
                          label: const Text('Skip'),
                        ),
                        FilledButton.tonalIcon(
                          onPressed: canLike
                              ? () =>
                                    unawaited(_run(context, player.toggleLike))
                              : null,
                          icon: Icon(
                            state.liked
                                ? Icons.favorite
                                : Icons.favorite_border,
                          ),
                          label: Text(state.liked ? 'Liked' : 'Like'),
                        ),
                        OutlinedButton.icon(
                          onPressed: state.canFinalize
                              ? () => unawaited(_run(context, player.dislike))
                              : null,
                          icon: const Icon(Icons.thumb_down),
                          label: const Text('Dislike'),
                        ),
                        OutlinedButton.icon(
                          onPressed: canReplay
                              ? () => unawaited(_run(context, player.replay))
                              : null,
                          icon: const Icon(Icons.replay),
                          label: const Text('Replay'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
