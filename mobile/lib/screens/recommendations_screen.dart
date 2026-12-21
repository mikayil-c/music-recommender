import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api.dart';
import '../theme.dart';
import '../widgets/recommendation_card.dart';
import 'home_screen.dart';

/// Full-screen list of every context-aware recommendation.
///
/// Home shows a short preview of the same list; tapping a track here starts
/// playback through the shared recommendation action.
class RecommendationsScreen extends ConsumerStatefulWidget {
  const RecommendationsScreen({super.key});

  @override
  ConsumerState<RecommendationsScreen> createState() =>
      _RecommendationsScreenState();
}

class _RecommendationsScreenState extends ConsumerState<RecommendationsScreen> {
  String? _openingTrackId;

  Future<void> _refresh() async {
    ref.read(recommendationRefreshProvider.notifier).bump();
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
      await playRecommendation(context: context, ref: ref, item: item);
    } finally {
      if (mounted) {
        setState(() => _openingTrackId = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final recommendations = ref.watch(recommendationsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('All recommendations')),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: recommendations.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, stackTrace) => ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(24),
            children: [
              const SizedBox(height: 48),
              Icon(
                Icons.error_outline,
                size: 40,
                color: Theme.of(context).colorScheme.error,
              ),
              const SizedBox(height: 12),
              Text(
                'Could not load recommendations',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              Text(
                '$error',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 16),
              Center(
                child: OutlinedButton.icon(
                  onPressed: () => unawaited(_refresh()),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Retry'),
                ),
              ),
            ],
          ),
          data: (view) => _buildList(context, view),
        ),
      ),
    );
  }

  Widget _buildList(BuildContext context, RecommendationsView view) {
    final theme = Theme.of(context);
    final items = view.recommendations;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
      children: [
        Row(
          children: [
            Expanded(
              child: Text('Your mix', style: theme.textTheme.headlineSmall),
            ),
            Text(
              '${items.length} ${items.length == 1 ? 'track' : 'tracks'}',
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          'Tuned to your listening and this time of day.',
          style: theme.textTheme.bodyMedium,
        ),
        if (view.offline) ...[
          const SizedBox(height: 16),
          _OfflineNotice(fetchedAt: view.fetchedAt),
        ],
        const SizedBox(height: 20),
        if (items.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 48),
            child: Column(
              children: [
                Container(
                  width: 84,
                  height: 84,
                  decoration: const BoxDecoration(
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
                Text('Nothing queued yet', style: theme.textTheme.titleMedium),
                const SizedBox(height: 6),
                Text(
                  view.offline
                      ? 'No cached recommendations yet. Connect to the '
                            'backend and pull to refresh.'
                      : 'No recommendations yet. Pull down to refresh.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium,
                ),
              ],
            ),
          )
        else
          for (var i = 0; i < items.length; i++)
            RecommendationCard(
              item: items[i],
              index: i,
              loading: _openingTrackId == items[i].trackId,
              onTap: () => unawaited(_openRecommendation(items[i])),
            ),
      ],
    );
  }
}

class _OfflineNotice extends StatelessWidget {
  const _OfflineNotice({required this.fetchedAt});

  final String? fetchedAt;

  @override
  Widget build(BuildContext context) {
    final suffix = fetchedAt == null
        ? ''
        : ' (updated ${_formatFetchedAt(fetchedAt)})';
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

String _formatFetchedAt(String? value) {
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
