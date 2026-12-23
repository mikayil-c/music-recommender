import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../api.dart';
import '../db.dart';
import '../external_search.dart';
import '../player.dart';
import '../preview.dart';
import '../theme.dart';

/// Combined catalog and external search results for one query.
class SearchResults {
  const SearchResults({
    required this.catalog,
    required this.external,
    this.catalogError,
    this.externalError,
  });

  final List<Track> catalog;
  final List<Track> external;
  final String? catalogError;
  final String? externalError;

  bool get isEmpty => catalog.isEmpty && external.isEmpty;
}

String _trackKey(Track track) {
  return '${normalizeTitle(track.trackName)}|'
      '${normalizeArtist(track.trackArtist)}';
}

/// Search results for the current query, combining the backend catalog with
/// playable external previews.
final searchResultsProvider = FutureProvider.autoDispose
    .family<SearchResults, String>((ref, query) async {
      final trimmed = query.trim();
      if (trimmed.isEmpty) {
        return const SearchResults(catalog: [], external: []);
      }
      final catalogFuture = ref
          .watch(apiClientProvider)
          .searchTracks(trimmed, limit: 20);
      final externalFuture = ref.watch(externalSearchProvider).search(trimmed);

      List<Track> catalog = const <Track>[];
      String? catalogError;
      try {
        catalog = await catalogFuture;
      } catch (error) {
        catalogError = '$error';
      }

      List<Track> external = const <Track>[];
      String? externalError;
      try {
        external = await externalFuture;
      } catch (error) {
        externalError = '$error';
      }

      final catalogKeys = catalog.map(_trackKey).toSet();
      final uniqueExternal = external
          .where((track) => !catalogKeys.contains(_trackKey(track)))
          .toList();
      return SearchResults(
        catalog: catalog,
        external: uniqueExternal,
        catalogError: catalogError,
        externalError: externalError,
      );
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

  void _openTrack(Track track) {
    unawaited(ref.read(playerProvider.notifier).play(track, source: 'search'));
    context.push('/now-playing');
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
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
            child: TextField(
              controller: _controller,
              onChanged: _onChanged,
              onSubmitted: _submit,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded),
                hintText: 'Search tracks or artists',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: const BorderSide(
                    color: AppPalette.primary,
                    width: 1.6,
                  ),
                ),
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
        icon: Icons.search_rounded,
        title: 'Find your next favorite',
        message: 'Search the catalog and external previews by track or artist.',
      );
    }
    final results = ref.watch(searchResultsProvider(_query));
    return results.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, stackTrace) => _ErrorState(
        message: '$error\nBackend: $backendUrl',
        onRetry: () => ref.invalidate(searchResultsProvider(_query)),
      ),
      data: (results) => _buildData(context, results, backendUrl),
    );
  }

  Widget _buildData(
    BuildContext context,
    SearchResults results,
    String backendUrl,
  ) {
    if (results.isEmpty) {
      if (results.catalogError != null) {
        return _ErrorState(
          message: '${results.catalogError}\nBackend: $backendUrl',
          onRetry: () => ref.invalidate(searchResultsProvider(_query)),
        );
      }
      if (results.externalError != null) {
        return _ErrorState(
          message: results.externalError!,
          onRetry: () => ref.invalidate(searchResultsProvider(_query)),
        );
      }
      return const _MessageState(
        icon: Icons.music_off,
        title: 'No matches',
        message: 'No catalog or external tracks found.',
      );
    }

    final children = <Widget>[];
    if (results.catalogError != null) {
      children.add(
        _InlineNotice(message: 'Catalog unavailable: ${results.catalogError}'),
      );
    } else if (results.externalError != null) {
      children.add(
        _InlineNotice(
          message: 'External search unavailable: ${results.externalError}',
        ),
      );
    }
    if (results.catalog.isNotEmpty) {
      children.add(
        const _ResultSectionHeader(
          title: 'In catalog',
          subtitle: 'Included in your recommendations',
        ),
      );
      for (final track in results.catalog) {
        children.add(
          _TrackResultCard(track: track, onTap: () => _openTrack(track)),
        );
      }
    }
    if (results.external.isNotEmpty) {
      children.add(
        const _ResultSectionHeader(
          title: 'Outside catalog',
          subtitle: 'Preview only - not used for recommendations',
        ),
      );
      for (final track in results.external) {
        children.add(
          _TrackResultCard(track: track, onTap: () => _openTrack(track)),
        );
      }
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
      children: children,
    );
  }
}

class _ResultSectionHeader extends StatelessWidget {
  const _ResultSectionHeader({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 8, 2, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: theme.textTheme.titleMedium),
          const SizedBox(height: 2),
          Text(subtitle, style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }
}

class _InlineNotice extends StatelessWidget {
  const _InlineNotice({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Row(
        children: [
          Icon(
            Icons.cloud_off,
            size: 18,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(message, style: theme.textTheme.bodySmall)),
        ],
      ),
    );
  }
}

class _TrackResultCard extends StatelessWidget {
  const _TrackResultCard({required this.track, required this.onTap});

  final Track track;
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
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(
                  Icons.music_note_rounded,
                  color: theme.colorScheme.primary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      track.trackName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontSize: 16,
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      track.isExternal
                          ? '${track.trackArtist} • '
                                '${track.playlistGenre} preview'
                          : '${track.trackArtist} • ${track.playlistGenre} • '
                                '${formatMilliseconds(track.durationMs)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: track.isExternal
                      ? [
                          Icon(
                            Icons.play_circle_outline_rounded,
                            size: 14,
                            color: theme.colorScheme.primary,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            'Preview',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSurface,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ]
                      : [
                          Icon(
                            Icons.local_fire_department_rounded,
                            size: 14,
                            color: theme.colorScheme.secondary,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            '${track.trackPopularity}',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSurface,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MessageState extends StatelessWidget {
  const _MessageState({
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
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
              width: 88,
              height: 88,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: AppPalette.brandGradient,
                boxShadow: [
                  BoxShadow(
                    color: AppPalette.primary.withValues(alpha: 0.35),
                    blurRadius: 24,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: Icon(icon, size: 40, color: Colors.white),
            ),
            const SizedBox(height: 20),
            Text(title, style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium,
            ),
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
                Icons.cloud_off,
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
