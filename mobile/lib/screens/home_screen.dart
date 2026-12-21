import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../api.dart';
import '../db.dart';
import '../player.dart';
import '../theme.dart';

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

/// Maximum seed accepted by the backend (`2**32 - 1`).
const int maxRecommendSeed = 4294967295;

/// Number of tracks requested for the general recommendations carousel.
const int generalRecommendationLimit = 10;

/// Largest seed the backend accepts; keep in sync with `MAX_SEED`.
int _maskSeed(int value) => value & maxRecommendSeed;

/// Build a backend seed from the refresh counter, event history and mode.
///
/// Every pull-to-refresh increments [refreshCount] (so the seed rotates), and
/// any new listen event changes the event fingerprint (so refreshed lists
/// reflect the latest selection too). The result always fits `MAX_SEED`.
int computeRecommendSeed({
  required int refreshCount,
  required List<ListenEvent> events,
  required String mode,
}) {
  var hash = 0x811c9dc5;
  void mix(int value) {
    hash = _maskSeed(hash ^ (value & 0xffffffff));
    hash = _maskSeed(hash * 0x01000193);
  }

  mix(refreshCount + 1);
  mix(mode == 'general' ? 0x9e3779b9 : 0x85ebca6b);
  mix(events.length);
  for (final event in events) {
    for (final code in event.eventId.codeUnits) {
      mix(code);
    }
    for (final code in event.trackId.codeUnits) {
      mix(code);
    }
    for (final code in event.action.codeUnits) {
      mix(code);
    }
  }
  return hash == 0 ? 1 : hash;
}

/// Refresh counter bumped by pull-to-refresh to rotate recommendation seeds.
final recommendationRefreshProvider =
    NotifierProvider<RecommendationRefreshController, int>(
      RecommendationRefreshController.new,
    );

/// Holds how many times the Home list has been refreshed this session.
class RecommendationRefreshController extends Notifier<int> {
  @override
  int build() => 0;

  /// Advance the counter so the next requests pick a new seed.
  void bump() => state = state + 1;
}

/// Fetch recommendations from `/recommend` and cache them locally.
///
/// When the backend is unreachable, the last cached list is returned with
/// [RecommendationsView.offline] set instead.
final recommendationsProvider = FutureProvider<RecommendationsView>((ref) async {
  final settings = ref.watch(settingsProvider);
  final db = ref.watch(databaseProvider);
  final api = ref.watch(apiClientProvider);
  final refreshCount = ref.watch(recommendationRefreshProvider);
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
      seed: computeRecommendSeed(
        refreshCount: refreshCount,
        events: events,
        mode: 'context',
      ),
      mode: 'context',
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

/// Fetch general (time-independent) recommendations with a rotating seed.
///
/// The general list is not cached; when offline it resolves to an empty view
/// so the offline banner stays attached to the cached context list.
final generalRecommendationsProvider =
    FutureProvider<RecommendationsView>((ref) async {
  final settings = ref.watch(settingsProvider);
  final db = ref.watch(databaseProvider);
  final api = ref.watch(apiClientProvider);
  final refreshCount = ref.watch(recommendationRefreshProvider);
  final now = ref.read(clockProvider)();
  final events = await db.getRecentListenEvents(limit: 500);
  final sessionId = await db.currentSessionId(now);
  try {
    final response = await api.recommend(
      now: now,
      sessionId: sessionId,
      events: events,
      favoriteGenres: settings.favoriteGenres,
      limit: generalRecommendationLimit,
      seed: computeRecommendSeed(
        refreshCount: refreshCount,
        events: events,
        mode: 'general',
      ),
      mode: 'general',
    );
    return RecommendationsView(
      recommendations: response.recommendations,
      offline: false,
      fetchedAt: localIso8601(now),
      modelVersion: response.modelVersion,
    );
  } on ApiException {
    return const RecommendationsView(
      recommendations: [],
      offline: true,
      fetchedAt: null,
      modelVersion: null,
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
    ref.read(recommendationRefreshProvider.notifier).bump();
    final contextFuture = ref.read(recommendationsProvider.future);
    final generalFuture = ref.read(generalRecommendationsProvider.future);
    try {
      await contextFuture;
    } catch (_) {
      // The provider error state is rendered by the screen.
    }
    try {
      await generalFuture;
    } catch (_) {
      // The general section simply stays hidden when unavailable.
    }
  }

  Future<void> _openRecommendation(Recommendation item) async {
    if (_openingTrackId != null) {
      return;
    }
    setState(() => _openingTrackId = item.trackId);
    try {
      final track = await ref.read(apiClientProvider).getTrack(item.trackId);
      if (!mounted) {
        return;
      }
      unawaited(
        ref.read(playerProvider.notifier).play(track, source: 'recommendation'),
      );
      context.push('/now-playing');
    } on ApiException catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('$error')));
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
    final generalRecommendations = ref.watch(generalRecommendationsProvider);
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
              padding: EdgeInsets.only(top: 120),
              child: Center(child: CircularProgressIndicator()),
            ),
          ),
          error: (error, stackTrace) => _buildMessageList(
            context,
            bucket: bucket,
            child: Padding(
              padding: const EdgeInsets.only(top: 72),
              child: _ErrorCard(
                message: '$error',
                onRetry: () => unawaited(_refresh()),
              ),
            ),
          ),
          data: (view) => _buildContent(
            context,
            view,
            bucket,
            generalRecommendations.asData?.value.recommendations ?? const [],
          ),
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
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
      children: [_HomeHero(bucket: bucket), const SizedBox(height: 20), child],
    );
  }

  Widget _buildContent(
    BuildContext context,
    RecommendationsView view,
    String bucket,
    List<Recommendation> general,
  ) {
    final theme = Theme.of(context);
    final count = view.recommendations.length;
    final seenTrackIds = view.recommendations
        .map((item) => item.trackId)
        .toSet();
    final generalPicks = general
        .where((item) => !seenTrackIds.contains(item.trackId))
        .toList();
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
      children: [
        _HomeHero(
          bucket: bucket,
          modelVersion: view.modelVersion,
          trackCount: count,
        ),
        const SizedBox(height: 20),
        if (view.offline) ...[
          _OfflineBanner(fetchedAt: view.fetchedAt),
          const SizedBox(height: 16),
        ],
        if (view.recommendations.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 56),
            child: _EmptyState(
              offline: view.offline,
            ),
          )
        else ...[
          Row(
            children: [
              Text('Your mix', style: theme.textTheme.titleLarge),
              const Spacer(),
              Text(
                '$count ${count == 1 ? 'track' : 'tracks'}',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          for (var i = 0; i < view.recommendations.length; i++)
            _RecommendationCard(
              item: view.recommendations[i],
              index: i,
              loading: _openingTrackId == view.recommendations[i].trackId,
              onTap: () =>
                  unawaited(_openRecommendation(view.recommendations[i])),
            ),
        ],
        if (count > 0 && view.fetchedAt != null)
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
        if (generalPicks.isNotEmpty) ...[
          const SizedBox(height: 24),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'General picks',
                      style: theme.textTheme.titleLarge,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Taste picks not tied to the time of day.',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Shuffle general picks',
                icon: const Icon(Icons.shuffle),
                onPressed: () => unawaited(_refresh()),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 188,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: generalPicks.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, index) {
                final item = generalPicks[index];
                return _GeneralRecommendationCard(
                  item: item,
                  index: index,
                  loading: _openingTrackId == item.trackId,
                  onTap: () => unawaited(_openRecommendation(item)),
                );
              },
            ),
          ),
        ],
      ],
    );
  }
}

/// Gradient hero banner with the current time bucket and model version.
class _HomeHero extends StatelessWidget {
  const _HomeHero({
    required this.bucket,
    this.modelVersion,
    this.trackCount = 0,
  });

  final String bucket;
  final String? modelVersion;
  final int trackCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        gradient: AppPalette.brandGradient,
        borderRadius: BorderRadius.circular(26),
        boxShadow: [
          BoxShadow(
            color: AppPalette.primary.withValues(alpha: 0.35),
            blurRadius: 28,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      child: Stack(
        children: [
          Positioned(
            right: -36,
            top: -48,
            child: Container(
              width: 150,
              height: 150,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.12),
              ),
            ),
          ),
          Positioned(
            right: 28,
            bottom: -54,
            child: Container(
              width: 110,
              height: 110,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.08),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.schedule,
                        size: 15,
                        color: Colors.white,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        bucket,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Recommended for you now',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'A fresh mix tuned to your listening and this time of day.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: Colors.white.withValues(alpha: 0.82),
                  ),
                ),
                if ((modelVersion != null && modelVersion!.isNotEmpty) ||
                    trackCount > 0) ...[
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      if (trackCount > 0) ...[
                        const Icon(
                          Icons.queue_music,
                          size: 16,
                          color: Colors.white70,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '$trackCount picks',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: Colors.white70,
                          ),
                        ),
                      ],
                      const Spacer(),
                      if (modelVersion != null && modelVersion!.isNotEmpty)
                        Text(
                          'model $modelVersion',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: Colors.white70,
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _OfflineBanner extends StatelessWidget {
  const _OfflineBanner({required this.fetchedAt});

  final String? fetchedAt;

  @override
  Widget build(BuildContext context) {
    final suffix = fetchedAt == null
        ? ''
        : ' (updated ${_formatTimestamp(fetchedAt)})';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF2B2110),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF4A3A16)),
      ),
      child: Row(
        children: [
          const Icon(Icons.cloud_off, color: Color(0xFFF6C453), size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Offline - showing cached recommendations$suffix',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: const Color(0xFFF6DFAF),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.offline});

  final bool offline;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Column(
        children: [
          Container(
            width: 84,
            height: 84,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: AppPalette.brandGradient,
            ),
            child: const Icon(
              Icons.music_off,
              size: 38,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 18),
          Text(
            'Nothing queued yet',
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
          Text(
            offline
                ? 'No cached recommendations yet. Connect to the backend '
                      'and pull to refresh.'
                : 'No recommendations yet. Pull down to refresh.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium,
          ),
        ],
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Column(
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
          Text('Could not load recommendations', style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            message,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh),
            label: const Text('Retry'),
          ),
        ],
      ),
    );
  }
}

class _RecommendationCard extends StatelessWidget {
  const _RecommendationCard({
    required this.item,
    required this.index,
    required this.loading,
    required this.onTap,
  });

  final Recommendation item;
  final int index;
  final bool loading;
  final VoidCallback onTap;

  static const List<LinearGradient> _artGradients = [
    LinearGradient(
      colors: [Color(0xFF8B5CF6), Color(0xFFEC4899)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    LinearGradient(
      colors: [Color(0xFF38BDF8), Color(0xFF6366F1)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    LinearGradient(
      colors: [Color(0xFFF97316), Color(0xFFEC4899)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    LinearGradient(
      colors: [Color(0xFF14B8A6), Color(0xFF3B82F6)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final gradient = _artGradients[index % _artGradients.length];
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: loading ? null : onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  gradient: gradient,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(Icons.music_note, color: Colors.white),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.trackName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontSize: 16,
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${item.trackArtist} • ${item.playlistGenre}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (loading)
                const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                Column(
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
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          'Explore',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onTertiaryContainer,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    if (item.explore) const SizedBox(height: 4),
                    Text(
                      item.score.toStringAsFixed(2),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.w700,
                      ),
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

class _GeneralRecommendationCard extends StatelessWidget {
  const _GeneralRecommendationCard({
    required this.item,
    required this.index,
    required this.loading,
    required this.onTap,
  });

  final Recommendation item;
  final int index;
  final bool loading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final gradient =
        AppPalette.artGradients[index % AppPalette.artGradients.length];
    return SizedBox(
      width: 148,
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: loading ? null : onTap,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: double.infinity,
                  height: 104,
                  decoration: BoxDecoration(
                    gradient: gradient,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Center(
                    child: loading
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(
                            Icons.music_note,
                            color: Colors.white,
                            size: 30,
                          ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  item.trackName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 2),
                Text(
                  item.trackArtist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
                const Spacer(),
                Text(
                  '${item.playlistGenre} • ${item.score.toStringAsFixed(2)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.primary,
                    fontWeight: FontWeight.w700,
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
