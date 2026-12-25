import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../api.dart';
import '../db.dart';
import '../player.dart';
import '../widgets/recommendation_card.dart';

const int _pageSize = 50;
const List<String> _genres = ['All', ...kGenreOptions];

/// Browse the processed catalog without entering a search query.
class CatalogScreen extends ConsumerStatefulWidget {
  const CatalogScreen({super.key});

  @override
  ConsumerState<CatalogScreen> createState() => _CatalogScreenState();
}

class _CatalogScreenState extends ConsumerState<CatalogScreen> {
  final ScrollController _scrollController = ScrollController();
  String _genre = 'All';
  List<Track> _tracks = [];
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    unawaited(_loadPage(reset: true));
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.position.extentAfter < 500 &&
        !_loading &&
        !_loadingMore &&
        _hasMore) {
      unawaited(_loadPage(reset: false));
    }
  }

  Future<void> _loadPage({required bool reset}) async {
    if (_loadingMore || (!reset && !_hasMore)) return;
    setState(() {
      _error = null;
      if (reset) {
        _loading = true;
        _tracks = [];
        _hasMore = true;
      } else {
        _loadingMore = true;
      }
    });
    try {
      final page = await ref.read(apiClientProvider).searchTracks(
        '',
        limit: _pageSize,
        offset: reset ? 0 : _tracks.length,
        genre: _genre,
      );
      if (!mounted) return;
      setState(() {
        _tracks = [...(reset ? <Track>[] : _tracks), ...page];
        _hasMore = page.length == _pageSize;
        _loading = false;
        _loadingMore = false;
      });
      if (_scrollController.hasClients &&
          _scrollController.position.extentAfter < 500 &&
          _hasMore) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_loadPage(reset: false));
        });
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '$error';
        _loading = false;
        _loadingMore = false;
      });
    }
  }

  Future<void> _openTrack(Track track) async {
    await ref.read(playerProvider.notifier).play(track, source: 'search');
    if (mounted) context.push('/now-playing');
  }

  void _selectGenre(String genre) {
    if (genre == _genre) return;
    setState(() {
      _genre = genre;
      _tracks = [];
      _hasMore = true;
    });
    unawaited(_loadPage(reset: true));
  }

  @override
  Widget build(BuildContext context) {
    final visible = _tracks;
    return Scaffold(
      appBar: AppBar(title: const Text('Browse catalog')),
      body: Column(
        children: [
          SizedBox(
            height: 56,
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              scrollDirection: Axis.horizontal,
              children: [
                for (final genre in _genres)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(genre),
                      selected: _genre == genre,
                      onSelected: (_) => _selectGenre(genre),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null && _tracks.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_error!, textAlign: TextAlign.center),
                          const SizedBox(height: 12),
                          FilledButton(
                            onPressed: () => _loadPage(reset: true),
                            child: const Text('Retry'),
                          ),
                        ],
                      ),
                    ),
                  )
                : RefreshIndicator(
                    onRefresh: () => _loadPage(reset: true),
                    child: ListView.builder(
                      controller: _scrollController,
                      padding: const EdgeInsets.all(16),
                      itemCount: visible.length + (_hasMore ? 1 : 0),
                      itemBuilder: (context, index) {
                        if (index == visible.length) {
                          return const Padding(
                            padding: EdgeInsets.all(20),
                            child: Center(child: CircularProgressIndicator()),
                          );
                        }
                        final track = visible[index];
                        return RecommendationTile(
                          item: Recommendation(
                            trackId: track.trackId,
                            trackName: track.trackName,
                            trackArtist: track.trackArtist,
                            playlistGenre: track.playlistGenre,
                            score: track.trackPopularity.toDouble(),
                            explore: false,
                          ),
                          index: index,
                          loading: false,
                          onTap: () => unawaited(_openTrack(track)),
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
