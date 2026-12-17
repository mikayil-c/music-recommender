import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../api.dart';
import '../db.dart';
import '../player.dart';

/// Library screen with liked tracks and listening history.
class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  Future<void> _playTrack(
    String trackId,
    String trackName,
    String trackArtist,
    String genre,
    int durationMs,
  ) async {
    final track = Track(
      trackId: trackId,
      trackName: trackName,
      trackArtist: trackArtist,
      playlistGenre: genre,
      durationMs: durationMs,
    );
    try {
      await ref.read(playerProvider.notifier).play(track, source: 'library');
      if (!mounted) {
        return;
      }
      context.push('/now-playing');
    } catch (_) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Could not start playback')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Library'),
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Liked', icon: Icon(Icons.favorite)),
              Tab(text: 'History', icon: Icon(Icons.history)),
            ],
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
          return const Center(child: Text('No liked tracks yet.'));
        }
        return ListView.separated(
          itemCount: tracks.length,
          separatorBuilder: (context, index) => const Divider(height: 1),
          itemBuilder: (context, index) {
            final track = tracks[index];
            return ListTile(
              leading: const Icon(Icons.favorite),
              title: Text(track.trackName),
              subtitle: Text(
                '${track.trackArtist} • ${track.playlistGenre} • '
                '${formatMilliseconds(track.durationMs)}',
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
          return const Center(child: Text('No listening history yet.'));
        }
        return ListView.separated(
          itemCount: events.length,
          separatorBuilder: (context, index) => const Divider(height: 1),
          itemBuilder: (context, index) => _HistoryTile(event: events[index]),
        );
      },
    );
  }
}

class _LibraryError extends StatelessWidget {
  const _LibraryError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 48),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: onRetry, child: const Text('Retry')),
          ],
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
    final lookup = ref.watch(trackLookupProvider(event.trackId));
    final track = lookup.asData?.value;
    final title = track?.trackName ?? event.trackId;
    final artistPrefix = track == null ? '' : '${track.trackArtist} • ';
    final percent = (event.completionRatio * 100).round();
    return ListTile(
      leading: Icon(_actionIcon(event.action)),
      title: Text(title),
      subtitle: Text(
        '$artistPrefix${_actionLabel(event.action)} • $percent% listened\n'
        '${formatMilliseconds(event.listenedMs)} / '
        '${formatMilliseconds(event.durationMs)} • '
        '${_formatTimestamp(event.startedAt)}',
      ),
      isThreeLine: true,
    );
  }
}
