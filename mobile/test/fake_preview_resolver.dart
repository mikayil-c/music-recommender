import 'package:music_recommender/api.dart';
import 'package:music_recommender/preview.dart';

/// Deterministic in-memory [PreviewResolver] used only by tests.
class FakePreviewResolver extends PreviewResolver {
  PreviewInfo? result;
  Object? failure;
  final List<String> requestedTrackIds = <String>[];

  @override
  Future<PreviewInfo> resolve(Track track) async {
    requestedTrackIds.add(track.trackId);
    final error = failure;
    if (error != null) {
      throw error;
    }
    return result ??
        const PreviewInfo(
          trackName: 'Test Song',
          artistName: 'Test Artist',
          previewUrl: 'https://example.test/preview.m4a',
          artworkUrl100: null,
        );
  }
}
