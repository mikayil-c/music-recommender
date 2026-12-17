import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../api.dart';
import '../db.dart';
import '../player.dart';

/// Search results for the current query, fetched from the backend.
final searchResultsProvider = FutureProvider.autoDispose
    .family<List<Track>, String>((ref, query) async {
      final trimmed = query.trim();
      if (trimmed.isEmpty) {
        return const <Track>[];
      }
      return ref.watch(apiClientProvider).searchTracks(trimmed, limit: 20);
    });

/// Search screen backed by `GET /tracks/search`.
class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final TextEditingController _controller = TextEditingController();
  Timer? _debounce;
  String _query = '';

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      setState(() => _query = '');
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 350), () {
      if (!mounted) {
        return;
      }
      setState(() => _query = trimmed);
    });
  }

  void _submit(String value) {
    _debounce?.cancel();
    setState(() => _query = value.trim());
  }

  Future<void> _openTrack(Track track) async {
    try {
      await ref.read(playerProvider.notifier).play(track, source: 'search');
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
    final hasActiveTrack = ref.watch(
      playerProvider.select((state) => state.track != null),
    );
    final backendUrl = ref.watch(settingsProvider).backendUrl;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Search'),
        actions: [
          if (hasActiveTrack)
            IconButton(
              tooltip: 'Now Playing',
              icon: const Icon(Icons.graphic_eq),
              onPressed: () => context.push('/now-playing'),
            ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              controller: _controller,
              onChanged: _onChanged,
              onSubmitted: _submit,
              textInputAction: TextInputAction.search,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Search tracks or artists',
                border: OutlineInputBorder(),
              ),
            ),
          ),
          Expanded(child: _buildResults(context, backendUrl)),
        ],
      ),
    );
  }

  Widget _buildResults(BuildContext context, String backendUrl) {
    if (_query.isEmpty) {
      return const _MessageState(
        icon: Icons.search,
        message: 'Search the catalog by track or artist.',
      );
    }
    final results = ref.watch(searchResultsProvider(_query));
    return results.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, stackTrace) => _ErrorState(
        message: '$error\nBackend: $backendUrl',
        onRetry: () => ref.invalidate(searchResultsProvider(_query)),
      ),
      data: (tracks) {
        if (tracks.isEmpty) {
          return const _MessageState(
            icon: Icons.music_off,
            message: 'No tracks found.',
          );
        }
        return ListView.separated(
          itemCount: tracks.length,
          separatorBuilder: (context, index) => const Divider(height: 1),
          itemBuilder: (context, index) {
            final track = tracks[index];
            return ListTile(
              title: Text(track.trackName),
              subtitle: Text(
                '${track.trackArtist} • ${track.playlistGenre} • '
                '${formatMilliseconds(track.durationMs)}',
              ),
              trailing: Text('${track.trackPopularity}'),
              onTap: () => _openTrack(track),
            );
          },
        );
      },
    );
  }
}

class _MessageState extends StatelessWidget {
  const _MessageState({required this.icon, required this.message});

  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message, required this.onRetry});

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
            const Icon(Icons.cloud_off, size: 48),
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
