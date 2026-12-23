import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api.dart';
import '../db.dart';
import '../player.dart';
import '../theme.dart';
import '../widgets/recommendation_card.dart';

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

  Widget _artwork(BuildContext context, PlayerState state, double size) {
    final placeholder = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: AppPalette.brandGradient,
        borderRadius: BorderRadius.circular(28),
      ),
      child: Icon(
        Icons.album_rounded,
        size: size * 0.52,
        color: Colors.white.withValues(alpha: 0.92),
      ),
    );
    final artworkUrl = state.preview?.artworkUrl100;
    if (artworkUrl == null || artworkUrl.isEmpty) {
      return placeholder;
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(28),
      child: Image.network(
        artworkUrl,
        width: size,
        height: size,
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
    final isExternal = track?.isExternal ?? false;
    final canLike =
        track != null &&
        !track.isExternal &&
        !state.isBusy &&
        state.status != PlaybackStatus.error &&
        state.status != PlaybackStatus.idle;
    final canReplay =
        track != null &&
        state.status != PlaybackStatus.idle &&
        !state.isBusy &&
        state.status != PlaybackStatus.error;
    final artSize = (MediaQuery.sizeOf(context).height * 0.3).clamp(
      140.0,
      260.0,
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Now Playing')),
      body: track == null
          ? const Center(child: Text('Nothing is playing.'))
          : Container(
              decoration: const BoxDecoration(gradient: AppPalette.screenGlow),
              child: SafeArea(
                top: false,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(28),
                            boxShadow: [
                              BoxShadow(
                                color: AppPalette.primary.withValues(
                                  alpha: 0.38,
                                ),
                                blurRadius: 36,
                                offset: const Offset(0, 16),
                              ),
                            ],
                          ),
                          child: _artwork(context, state, artSize),
                        ),
                      ),
                      const SizedBox(height: 20),
                      Text(
                        track.trackName,
                        style: theme.textTheme.headlineSmall?.copyWith(
                          color: theme.colorScheme.onSurface,
                        ),
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        track.trackArtist,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        alignment: WrapAlignment.center,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 10,
                        runSpacing: 6,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.primary.withValues(
                                alpha: 0.16,
                              ),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              track.playlistGenre,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.primary,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          Text(
                            '30-second preview',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (state.isBusy)
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            const SizedBox(width: 10),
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
                      if (isExternal) ...[
                        const SizedBox(height: 8),
                        Text(
                          'External preview only - not used for recommendations',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ],
                      const SizedBox(height: 10),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value: state.progress,
                          minHeight: 6,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            formatMilliseconds(state.positionMs),
                            style: theme.textTheme.labelMedium,
                          ),
                          Text(
                            '${(state.progress * 100).round()}% • '
                            '${formatMilliseconds(state.durationMs)}',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      if (state.canPause || state.canResume)
                        Center(
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(168, 54),
                              shape: const StadiumBorder(),
                              backgroundColor: AppPalette.primary,
                              foregroundColor: Colors.white,
                            ),
                            onPressed: () => unawaited(
                              _run(
                                context,
                                state.canPause ? player.pause : player.resume,
                              ),
                            ),
                            icon: Icon(
                              state.canPause
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                            ),
                            label: Text(state.canPause ? 'Pause' : 'Play'),
                          ),
                        ),
                      const SizedBox(height: 14),
                      Row(
                        mainAxisAlignment: isExternal
                            ? MainAxisAlignment.center
                            : MainAxisAlignment.spaceEvenly,
                        children: [
                          if (!isExternal) ...[
                            _ActionButton(
                              icon: state.liked
                                  ? Icons.favorite_rounded
                                  : Icons.favorite_border_rounded,
                              label: state.liked ? 'Liked' : 'Like',
                              highlighted: state.liked,
                              onTap: canLike
                                  ? () => unawaited(
                                      _run(context, player.toggleLike),
                                    )
                                  : null,
                            ),
                            _ActionButton(
                              icon: Icons.skip_next_rounded,
                              label: 'Skip',
                              onTap: state.canFinalize
                                  ? () => unawaited(_run(context, player.skip))
                                  : null,
                            ),
                            _ActionButton(
                              icon: Icons.thumb_down_alt_rounded,
                              label: 'Dislike',
                              onTap: state.canFinalize
                                  ? () =>
                                        unawaited(_run(context, player.dislike))
                                  : null,
                            ),
                          ],
                          _ActionButton(
                            icon: Icons.replay_rounded,
                            label: 'Replay',
                            onTap: canReplay
                                ? () => unawaited(_run(context, player.replay))
                                : null,
                          ),
                        ],
                      ),
                      if (isExternal) ...[
                        const SizedBox(height: 18),
                        _SimilarExternalSection(
                          key: ValueKey(
                            '${track.trackId}|${track.previewUrl ?? ''}',
                          ),
                          track: track,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}

enum _SimilarPhase { idle, loading, success, error }

/// "More like this" flow for the currently playing external preview.
///
/// Only the external seed's metadata and preview URL are sent to the backend;
/// the seed never writes a listen event. Result rows are catalog tracks and
/// play through the normal catalog path.
class _SimilarExternalSection extends ConsumerStatefulWidget {
  const _SimilarExternalSection({super.key, required this.track});

  final Track track;

  @override
  ConsumerState<_SimilarExternalSection> createState() =>
      _SimilarExternalSectionState();
}

class _SimilarExternalSectionState
    extends ConsumerState<_SimilarExternalSection> {
  _SimilarPhase _phase = _SimilarPhase.idle;
  SimilarExternalResponse? _response;
  String? _error;
  String? _openingTrackId;

  Future<void> _load() async {
    if (_phase == _SimilarPhase.loading) {
      return;
    }
    final previewUrl = widget.track.previewUrl?.trim() ?? '';
    if (previewUrl.isEmpty) {
      setState(() {
        _phase = _SimilarPhase.error;
        _error = 'Preview not available for this track';
      });
      return;
    }
    setState(() {
      _phase = _SimilarPhase.loading;
      _error = null;
    });
    try {
      final settings = ref.read(settingsProvider);
      final db = ref.read(databaseProvider);
      final api = ref.read(apiClientProvider);
      final now = ref.read(clockProvider)();
      final events = await db.getRecentListenEvents(limit: 500);
      final sessionId = await db.currentSessionId(now);
      final response = await api.similarExternal(
        title: widget.track.trackName,
        artist: widget.track.trackArtist,
        primaryGenre: widget.track.primaryGenre,
        previewUrl: previewUrl,
        now: now,
        sessionId: sessionId,
        events: events,
        favoriteGenres: settings.favoriteGenres,
        limit: 20,
        mode: 'context',
      );
      if (!mounted) {
        return;
      }
      final seen = <String>{};
      final unique = <Recommendation>[
        for (final item in response.recommendations)
          if (seen.add(item.trackId)) item,
      ];
      setState(() {
        _phase = _SimilarPhase.success;
        _response = SimilarExternalResponse(
          modelVersion: response.modelVersion,
          mode: response.mode,
          recommendations: unique,
        );
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _phase = _SimilarPhase.error;
        _error = error is ApiException
            ? error.message
            : 'Could not load similar tracks';
      });
    }
  }

  Future<void> _openResult(Recommendation item) async {
    if (_openingTrackId != null) {
      return;
    }
    setState(() => _openingTrackId = item.trackId);
    try {
      final track = await ref.read(apiClientProvider).getTrack(item.trackId);
      if (!mounted) {
        return;
      }
      await ref
          .read(playerProvider.notifier)
          .play(track, source: 'recommendation');
    } on ApiException catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.message)));
    } catch (_) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not start playback')),
      );
    } finally {
      if (mounted) {
        setState(() => _openingTrackId = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final response = _response;
    final loading = _phase == _SimilarPhase.loading;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_phase == _SimilarPhase.idle ||
            _phase == _SimilarPhase.loading)
          Center(
            child: FilledButton.tonalIcon(
              onPressed: loading ? null : () => unawaited(_load()),
              icon: loading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.queue_music_rounded),
              label: const Text('More like this'),
            ),
          ),
        if (_phase == _SimilarPhase.error) ...[
          Text(
            _error ?? 'Could not load similar tracks',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.error,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Center(
            child: OutlinedButton.icon(
              onPressed: () => unawaited(_load()),
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Retry'),
            ),
          ),
        ],
        if (_phase == _SimilarPhase.success && response != null) ...[
          Text(
            'More like this',
            style: theme.textTheme.titleMedium,
            textAlign: TextAlign.center,
          ),
          if (response.isGenreOnly) ...[
            const SizedBox(height: 6),
            Text(
              'Approximate result (genre only)',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
          ],
          const SizedBox(height: 10),
          for (var i = 0; i < response.recommendations.length; i++)
            RecommendationCard(
              item: response.recommendations[i],
              index: i,
              loading: _openingTrackId == response.recommendations[i].trackId,
              onTap: () => unawaited(_openResult(response.recommendations[i])),
            ),
        ],
      ],
    );
  }
}

/// Circular icon action with a caption underneath.
class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.highlighted = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final enabled = onTap != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Opacity(
          opacity: enabled ? 1 : 0.4,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: highlighted
                        ? AppPalette.secondary.withValues(alpha: 0.2)
                        : theme.colorScheme.surfaceContainerHigh,
                    border: Border.all(
                      color: highlighted
                          ? AppPalette.secondary
                          : theme.colorScheme.outlineVariant,
                    ),
                  ),
                  child: Icon(
                    icon,
                    size: 22,
                    color: highlighted
                        ? AppPalette.secondary
                        : theme.colorScheme.onSurface,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: enabled
                        ? theme.colorScheme.onSurface
                        : theme.colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
