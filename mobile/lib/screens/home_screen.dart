import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../api.dart';
import '../db.dart';
import '../player.dart';

/// Time bucket label for a local timestamp (PLAN section 6).
String timeBucketLabel(DateTime localTime) {
  final hour = localTime.hour;
  if (hour >= 5 && hour <= 11) {
    return 'Morning';
  }
  if (hour >= 12 && hour <= 16) {
    return 'Afternoon';
  }
  if (hour >= 17 && hour <= 21) {
    return 'Evening';
  }
  return 'Night';
}

/// Recommendations plus their source, rendered by the Home screen.
class RecommendationsView {
  const RecommendationsView({
    required this.recommendations,
    required this.offline,
    required this.fetchedAt,
    required this.modelVersion,
  });

  final List<Recommendation> recommendations;
  final bool offline;
  final String? fetchedAt;
  final String? modelVersion;
}

/// Fetch recommendations from `/recommend` and cache them locally.
///
/// When the backend is unreachable, the last cached list is returned with
/// [RecommendationsView.offline] set instead.
final recommendationsProvider = FutureProvider<RecommendationsView>((
  ref,
) async {
  final settings = ref.watch(settingsProvider);
  final db = ref.watch(databaseProvider);
  final api = ref.watch(apiClientProvider);
  final now = ref.read(clockProvider)();
  final events = await db.getRecentListenEvents(limit: 500);
  final sessionId = await db.currentSessionId(now);
  try {
    final response = await api.recommend(
      now: now,
      sessionId: sessionId,
      events: events,
      favoriteGenres: settings.favoriteGenres,
      limit: 20,
    );
    final fetchedAt = localIso8601(now);
    await db.replaceCachedRecommendations(
      response.recommendations.map((item) => item.toCacheEntry()).toList(),
      fetchedAt: fetchedAt,
      modelVersion: response.modelVersion,
    );
    return RecommendationsView(
      recommendations: response.recommendations,
      offline: false,
      fetchedAt: fetchedAt,
      modelVersion: response.modelVersion,
    );
  } on ApiException {
    final cached = await db.getCachedRecommendations();
    return RecommendationsView(
      recommendations: cached.map(Recommendation.fromCache).toList(),
      offline: true,
      fetchedAt: cached.isEmpty ? null : cached.first.fetchedAt,
      modelVersion: cached.isEmpty ? null : cached.first.modelVersion,
    );
  }
});

/// Home screen showing context-aware recommendations for the current time.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  String? _openingTrackId;

  Future<void> _refresh() async {
    ref.invalidate(recommendationsProvider);
    try {
      await ref.read(recommendationsProvider.future);
    } catch (_) {
      // The provider error state is rendered by the screen.
    }
  }

  Future<void> _openRecommendation(Recommendation item) async {
    if (_openingTrackId != null) {
      return;
    }
    setState(() => _openingTrackId = item.trackId);
    try {
      final track = await ref.read(apiClientProvider).getTrack(item.trackId);
      await ref
          .read(playerProvider.notifier)
          .play(track, source: 'recommendation');
      if (!mounted) {
        return;
      }
      context.push('/now-playing');
    } on ApiException catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('$error')));
    } catch (_) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Could not start playback')));
    } finally {
      if (mounted) {
        setState(() => _openingTrackId = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bucket = timeBucketLabel(ref.watch(clockProvider)());
    final recommendations = ref.watch(recommendationsProvider);
    final hasActiveTrack = ref.watch(
      playerProvider.select((state) => state.track != null),
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('Home'),
        actions: [
          if (hasActiveTrack)
            IconButton(
              tooltip: 'Now Playing',
              icon: const Icon(Icons.graphic_eq),
              onPressed: () => context.push('/now-playing'),
            ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: recommendations.when(
          loading: () => _buildMessageList(
            context,
            bucket: bucket,
            child: const Padding(
              padding: EdgeInsets.only(top: 160),
              child: Center(child: CircularProgressIndicator()),
            ),
          ),
          error: (error, stackTrace) => _buildMessageList(
            context,
            bucket: bucket,
            child: Padding(
              padding: const EdgeInsets.only(top: 120),
              child: Column(
                children: [
                  const Icon(Icons.error_outline, size: 48),
                  const SizedBox(height: 12),
                  Text('$error', textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  OutlinedButton(
                    onPressed: () => unawaited(_refresh()),
                    child: const Text('Retry'),
                  ),
                ],
              ),
            ),
          ),
          data: (view) => _buildContent(context, view, bucket),
        ),
      ),
    );
  }

  Widget _buildMessageList(
    BuildContext context, {
    required String bucket,
    required Widget child,
  }) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      children: [
        _HomeHeader(bucket: bucket),
        const SizedBox(height: 12),
        child,
      ],
    );
  }

  Widget _buildContent(
    BuildContext context,
    RecommendationsView view,
    String bucket,
  ) {
    final theme = Theme.of(context);
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: [
        _HomeHeader(bucket: bucket, modelVersion: view.modelVersion),
        const SizedBox(height: 12),
        if (view.offline) ...[
          _OfflineBanner(fetchedAt: view.fetchedAt),
          const SizedBox(height: 12),
        ],
        if (view.recommendations.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 96),
            child: Center(
              child: Text(
                view.offline
                    ? 'No cached recommendations yet. Connect to the backend '
                          'and pull to refresh.'
                    : 'No recommendations yet. Pull down to refresh.',
                textAlign: TextAlign.center,
              ),
            ),
          )
        else
          for (final item in view.recommendations)
            _RecommendationCard(
              item: item,
              loading: _openingTrackId == item.trackId,
              onTap: () => unawaited(_openRecommendation(item)),
            ),
        if (view.recommendations.isNotEmpty && view.fetchedAt != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Center(
              child: Text(
                view.offline
                    ? 'Cached ${_formatTimestamp(view.fetchedAt)}'
                    : 'Updated ${_formatTimestamp(view.fetchedAt)}',
                style: theme.textTheme.bodySmall,
              ),
            ),
          ),
      ],
    );
  }
}

/// Heading with the current time bucket and optional model version.
class _HomeHeader extends StatelessWidget {
  const _HomeHeader({required this.bucket, this.modelVersion});

  final String bucket;
  final String? modelVersion;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Recommended for you now', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 6),
        Row(
          children: [
            Icon(Icons.schedule, size: 18, color: theme.colorScheme.primary),
            const SizedBox(width: 6),
            Text(bucket, style: theme.textTheme.titleMedium),
            if (modelVersion != null && modelVersion!.isNotEmpty) ...[
              const Spacer(),
              Text('model $modelVersion', style: theme.textTheme.labelSmall),
            ],
          ],
        ),
      ],
    );
  }
}

class _OfflineBanner extends StatelessWidget {
  const _OfflineBanner({required this.fetchedAt});

  final String? fetchedAt;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final suffix = fetchedAt == null
        ? ''
        : ' (updated ${_formatTimestamp(fetchedAt)})';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(Icons.cloud_off, color: theme.colorScheme.onErrorContainer),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Offline - showing cached recommendations$suffix',
              style: TextStyle(color: theme.colorScheme.onErrorContainer),
            ),
          ),
        ],
      ),
    );
  }
}

class _RecommendationCard extends StatelessWidget {
  const _RecommendationCard({
    required this.item,
    required this.loading,
    required this.onTap,
  });

  final Recommendation item;
  final bool loading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: const CircleAvatar(child: Icon(Icons.music_note)),
        title: Text(item.trackName),
        subtitle: Text('${item.trackArtist} • ${item.playlistGenre}'),
        trailing: loading
            ? const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (item.explore)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.tertiaryContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        'Explore',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onTertiaryContainer,
                        ),
                      ),
                    ),
                  if (item.explore) const SizedBox(height: 4),
                  Text(
                    item.score.toStringAsFixed(2),
                    style: theme.textTheme.labelSmall,
                  ),
                ],
              ),
        onTap: loading ? null : onTap,
      ),
    );
  }
}

/// Format an ISO timestamp as `YYYY-MM-DD HH:mm` local time.
String _formatTimestamp(String? value) {
  if (value == null) {
    return '';
  }
  final parsed = DateTime.tryParse(value);
  if (parsed == null) {
    return value;
  }
  final local = parsed.toLocal();
  String two(int part) => part.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}
