import 'package:music_recommender/api.dart';
import 'package:music_recommender/external_search.dart';
import 'package:music_recommender/preview.dart';

/// Deterministic in-memory [ExternalSearchService] used only by tests.
class FakeExternalSearchService extends ExternalSearchService {
  FakeExternalSearchService({
    this.results = const <Track>[],
    this.failure,
    this.refreshedPreviewUrl,
    this.refreshFailure,
  });

  final List<Track> results;
  final Object? failure;
  String? refreshedPreviewUrl;
  Object? refreshFailure;
  final List<String> queries = <String>[];
  final List<String> refreshTrackIds = <String>[];

  @override
  Future<List<Track>> search(String query) async {
    queries.add(query);
    final error = failure;
    if (error != null) {
      throw error;
    }
    return results;
  }

  @override
  Future<PreviewInfo> refreshDeezerPreview(Track track) async {
    refreshTrackIds.add(track.trackId);
    final error = refreshFailure;
    if (error != null) {
      throw error;
    }
    final previewUrl = refreshedPreviewUrl?.trim() ?? '';
    if (previewUrl.isEmpty) {
      throw const ExternalSearchError('Deezer track has no refreshed preview');
    }
    return PreviewInfo(
      trackName: track.trackName,
      artistName: track.trackArtist,
      previewUrl: previewUrl,
      artworkUrl100: track.artworkUrl100,
    );
  }
}
