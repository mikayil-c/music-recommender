import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../api.dart';
import '../db.dart';
import '../player.dart';
import '../theme.dart';

/// Library screen with liked tracks and listening history.
class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  void _playTrack(
    String trackId,
    String trackName,
    String trackArtist,
    String genre,
    int durationMs,
  ) {
    final track = Track(
      trackId: trackId,
      trackName: trackName,
      trackArtist: trackArtist,
      playlistGenre: genre,
      durationMs: durationMs,
    );
    unawaited(ref.read(playerProvider.notifier).play(track, source: 'library'));
    context.push('/now-playing');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Library'),
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(56),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainer,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: theme.colorScheme.outlineVariant),
                ),
                child: TabBar(
                  tabs: const [
                    Tab(height: 38, text: 'Liked'),
                    Tab(height: 38, text: 'History'),
                  ],
                ),
              ),
            ),
          ),
        ),
        body: TabBarView(
          children: [_buildLiked(context), _buildHistory(context)],
        ),
      ),
    );
  }

  Widget _buildLiked(BuildContext context) {
    final liked = ref.watch(likedTracksProvider);
    return liked.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, stackTrace) => _LibraryError(
        message: '$error',
        onRetry: () => ref.invalidate(likedTracksProvider),
      ),
      data: (tracks) {
        if (tracks.isEmpty) {
          return const _LibraryEmpty(
            icon: Icons.favorite_border,
            message: 'No liked tracks yet.',
          );
        }
        return ListView.builder(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          itemCount: tracks.length,
          itemBuilder: (context, index) {
            final track = tracks[index];
            return _LibraryTrackCard(
              title: track.trackName,
              subtitle:
                  '${track.trackArtist} • ${track.playlistGenre} • '
                  '${formatMilliseconds(track.durationMs)}',
              leading: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  gradient: AppPalette.brandGradient,
                  borderRadius: BorderRadius.circular(13),
                ),
                child: const Icon(
                  Icons.favorite,
                  color: Colors.white,
                  size: 20,
                ),
              ),
              onTap: () => _playTrack(
                track.trackId,
                track.trackName,
                track.trackArtist,
                track.playlistGenre,
                track.durationMs,
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildHistory(BuildContext context) {
    final history = ref.watch(listenHistoryProvider);
    return history.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, stackTrace) => _LibraryError(
        message: '$error',
        onRetry: () => ref.invalidate(listenHistoryProvider),
      ),
      data: (events) {
        if (events.isEmpty) {
          return const _LibraryEmpty(
            icon: Icons.history,
            message: 'No listening history yet.',
          );
        }
        return ListView.builder(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          itemCount: events.length,
          itemBuilder: (context, index) => _HistoryTile(event: events[index]),
        );
      },
    );
  }
}

class _LibraryEmpty extends StatelessWidget {
  const _LibraryEmpty({required this.icon, required this.message});

  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 76,
              height: 76,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: theme.colorScheme.surfaceContainerHigh,
                border: Border.all(color: theme.colorScheme.outlineVariant),
              ),
              child: Icon(icon, size: 34, color: theme.colorScheme.primary),
            ),
            const SizedBox(height: 16),
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge,
            ),
          ],
        ),
      ),
    );
  }
}

class _LibraryError extends StatelessWidget {
  const _LibraryError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: theme.colorScheme.errorContainer,
              ),
              child: Icon(
                Icons.error_outline,
                size: 34,
                color: theme.colorScheme.onErrorContainer,
              ),
            ),
            const SizedBox(height: 16),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Rounded card listing a single liked track.
class _LibraryTrackCard extends StatelessWidget {
  const _LibraryTrackCard({
    required this.title,
    required this.subtitle,
    required this.leading,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final Widget leading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              leading,
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontSize: 16,
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.play_circle_outline_rounded,
                color: theme.colorScheme.primary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HistoryTile extends ConsumerWidget {
  const _HistoryTile({required this.event});

  final ListenEvent event;

  IconData _actionIcon(String action) {
    switch (action) {
      case 'like':
        return Icons.favorite;
      case 'dislike':
        return Icons.thumb_down;
      case 'skip':
        return Icons.skip_next;
      case 'replay':
        return Icons.replay;
      default:
        return Icons.play_arrow;
    }
  }

  String _actionLabel(String action) {
    if (action.isEmpty) {
      return action;
    }
    return action[0].toUpperCase() + action.substring(1);
  }

  String _formatTimestamp(String startedAt) {
    final parsed = DateTime.tryParse(startedAt);
    if (parsed == null) {
      return startedAt;
    }
    final local = parsed.toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final lookup = ref.watch(trackLookupProvider(event.trackId));
    final track = lookup.asData?.value;
    final isLoading = lookup.isLoading && track == null;
    final isUnknown = !isLoading && track == null;
    final title = isLoading
        ? 'Loading track...'
        : track?.trackName ?? 'Unknown track';
    final artistPrefix = track == null ? '' : '${track.trackArtist} • ';
    final percent = (event.completionRatio * 100).round();
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(13),
              ),
              child: Icon(
                _actionIcon(event.action),
                size: 20,
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontSize: 15,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                  if (isUnknown) ...[
                    const SizedBox(height: 2),
                    Text(
                      event.trackId,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 11,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  const SizedBox(height: 3),
                  Text(
                    '$artistPrefix${_actionLabel(event.action)} • '
                    '$percent% listened\n'
                    '${formatMilliseconds(event.listenedMs)} / '
                    '${formatMilliseconds(event.durationMs)} • '
                    '${_formatTimestamp(event.startedAt)}',
                    style: theme.textTheme.bodySmall?.copyWith(height: 1.35),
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
