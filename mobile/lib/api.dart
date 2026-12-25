import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'db.dart';

/// Catalog track metadata returned by the backend.
class Track {
  const Track({
    required this.trackId,
    required this.trackName,
    required this.trackArtist,
    required this.playlistGenre,
    required this.durationMs,
    this.trackPopularity = 0,
    this.playlistSubgenre = '',
    this.isExternal = false,
    this.previewUrl,
    this.artworkUrl100,
    this.primaryGenre,
  });

  factory Track.fromJson(Map<String, dynamic> json) {
    return Track(
      trackId: json['track_id'].toString(),
      trackName: json['track_name'].toString(),
      trackArtist: json['track_artist'].toString(),
      playlistGenre: json['playlist_genre'].toString(),
      durationMs: (json['duration_ms'] as num).toInt(),
      trackPopularity: (json['track_popularity'] as num?)?.toInt() ?? 0,
      playlistSubgenre: (json['playlist_subgenre'] ?? '').toString(),
    );
  }

  final String trackId;
  final String trackName;
  final String trackArtist;
  final String playlistGenre;
  final int durationMs;
  final int trackPopularity;
  final String playlistSubgenre;

  /// Whether this track comes from an external preview search provider.
  ///
  /// External tracks can be searched and played, but are excluded from
  /// listening history, likes and recommendations.
  final bool isExternal;

  /// Direct 30-second preview URL for external tracks.
  final String? previewUrl;

  /// Cover artwork URL returned by the external search provider.
  final String? artworkUrl100;

  /// Provider genre name (iTunes `primaryGenreName`), or null when unknown.
  ///
  /// This is never set to the provider name itself; Deezer results leave it
  /// null.
  final String? primaryGenre;
}

/// One recommended track returned by `POST /recommend`.
class Recommendation {
  const Recommendation({
    required this.trackId,
    required this.trackName,
    required this.trackArtist,
    required this.playlistGenre,
    required this.score,
    required this.explore,
  });

  factory Recommendation.fromJson(Map<String, dynamic> json) {
    return Recommendation(
      trackId: json['track_id'].toString(),
      trackName: json['track_name'].toString(),
      trackArtist: json['track_artist'].toString(),
      playlistGenre: json['playlist_genre'].toString(),
      score: (json['score'] as num).toDouble(),
      explore: json['explore'] == true,
    );
  }

  /// Build a recommendation from a locally cached row.
  factory Recommendation.fromCache(CachedRecommendationRow row) {
    return Recommendation(
      trackId: row.trackId,
      trackName: row.trackName,
      trackArtist: row.trackArtist,
      playlistGenre: row.playlistGenre,
      score: row.score,
      explore: row.explore,
    );
  }

  final String trackId;
  final String trackName;
  final String trackArtist;
  final String playlistGenre;
  final double score;
  final bool explore;

  /// Convert into the compact entry stored in the offline cache.
  CachedRecommendationEntry toCacheEntry() {
    return CachedRecommendationEntry(
      trackId: trackId,
      trackName: trackName,
      trackArtist: trackArtist,
      playlistGenre: playlistGenre,
      score: score,
      explore: explore,
    );
  }
}

/// Response body of `POST /recommend`.
class RecommendResponse {
  const RecommendResponse({
    required this.modelVersion,
    required this.recommendations,
  });

  factory RecommendResponse.fromJson(Map<String, dynamic> json) {
    final rows = json['recommendations'] as List<dynamic>? ?? const [];
    return RecommendResponse(
      modelVersion: json['model_version'].toString(),
      recommendations: rows
          .map((row) => Recommendation.fromJson(row as Map<String, dynamic>))
          .toList(),
    );
  }

  final String modelVersion;
  final List<Recommendation> recommendations;
}

/// Response body of `POST /similar/external`.
class SimilarExternalResponse {
  const SimilarExternalResponse({
    required this.modelVersion,
    required this.mode,
    required this.recommendations,
  });

  factory SimilarExternalResponse.fromJson(Map<String, dynamic> json) {
    final rows = json['recommendations'] as List<dynamic>? ?? const [];
    return SimilarExternalResponse(
      modelVersion: json['model_version'].toString(),
      mode: json['mode'].toString(),
      recommendations: rows
          .map((row) => Recommendation.fromJson(row as Map<String, dynamic>))
          .toList(),
    );
  }

  final String modelVersion;

  /// `audio` for the normal preview-vector path, `genre_only` for fallback.
  final String mode;
  final List<Recommendation> recommendations;

  bool get isGenreOnly => mode == 'genre_only';
}

/// Build the JSON body sent to `POST /recommend`.
///
/// [mode] is `context` for time-bucket ranking or `general` for overall taste.
Map<String, dynamic> buildRecommendPayload({
  required DateTime now,
  required String sessionId,
  required List<ListenEvent> events,
  required List<String> favoriteGenres,
  int limit = 20,
  int? seed,
  String mode = 'context',
}) {
  return {
    'now': localIso8601(now),
    'limit': limit,
    'session_id': sessionId,
    'events': events
        .map(
          (event) => {
            'event_id': event.eventId,
            'user_id': event.userId,
            'track_id': event.trackId,
            'started_at': event.startedAt,
            'listened_ms': event.listenedMs,
            'duration_ms': event.durationMs,
            'completion_ratio': event.completionRatio,
            'action': event.action,
            'source': event.source,
            'session_id': event.sessionId,
          },
        )
        .toList(),
    'favorite_genres': favoriteGenres,
    'seed': ?seed,
    'mode': mode,
  };
}

/// Build the JSON body sent to `POST /similar/external`.
///
/// Extends the recommend payload with the external seed metadata.
Map<String, dynamic> buildSimilarExternalPayload({
  required String title,
  required String artist,
  String? primaryGenre,
  String? previewUrl,
  required DateTime now,
  required String sessionId,
  required List<ListenEvent> events,
  required List<String> favoriteGenres,
  int limit = 20,
  int? seed,
  String mode = 'context',
}) {
  return {
    ...buildRecommendPayload(
      now: now,
      sessionId: sessionId,
      events: events,
      favoriteGenres: favoriteGenres,
      limit: limit,
      seed: seed,
      mode: mode,
    ),
    'title': title,
    'artist': artist,
    'primary_genre': primaryGenre,
    'preview_url': previewUrl ?? '',
  };
}

/// Error raised when the backend cannot be reached or rejects a request.
class ApiException implements Exception {
  const ApiException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Minimal HTTP client for the stateless recommender backend.
class ApiClient {
  ApiClient({required String baseUrl, Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              baseUrl: baseUrl,
              connectTimeout: const Duration(seconds: 5),
              receiveTimeout: const Duration(seconds: 10),
            ),
          );

  final Dio _dio;

  /// Search tracks by name or artist, ordered by popularity on the server.
  Future<List<Track>> searchTracks(
    String query, {
    int limit = 20,
    int offset = 0,
    String? genre,
  }) async {
    try {
      final response = await _dio.get<List<dynamic>>(
        '/tracks/search',
        queryParameters: {
          'q': query,
          'limit': limit,
          'offset': offset,
          if (genre != null && genre != 'All') 'genre': genre,
        },
      );
      final rows = response.data ?? const [];
      return rows
          .map((item) => Track.fromJson(item as Map<String, dynamic>))
          .toList();
    } on DioException catch (error) {
      throw ApiException(_describe(error));
    } on ApiException {
      rethrow;
    } catch (_) {
      throw const ApiException('Backend returned an invalid response');
    }
  }

  /// Look up metadata for one track id.
  Future<Track> getTrack(String trackId) async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '/tracks/${Uri.encodeComponent(trackId)}',
      );
      return Track.fromJson(response.data!);
    } on DioException catch (error) {
      throw ApiException(_describe(error));
    } on ApiException {
      rethrow;
    } catch (_) {
      throw const ApiException('Backend returned an invalid response');
    }
  }

  /// Request recommendations from the stateless backend.
  ///
  /// [mode] selects time-bucket (`context`) or overall-taste (`general`)
  /// ranking. Pass a fresh [seed] to rotate the returned list.
  Future<RecommendResponse> recommend({
    required DateTime now,
    required String sessionId,
    required List<ListenEvent> events,
    required List<String> favoriteGenres,
    int limit = 20,
    int? seed,
    String mode = 'context',
  }) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '/recommend',
        data: buildRecommendPayload(
          now: now,
          sessionId: sessionId,
          events: events,
          favoriteGenres: favoriteGenres,
          limit: limit,
          seed: seed,
          mode: mode,
        ),
      );
      return RecommendResponse.fromJson(response.data!);
    } on DioException catch (error) {
      throw ApiException(_describe(error));
    } on ApiException {
      rethrow;
    } catch (_) {
      throw const ApiException('Backend returned an invalid response');
    }
  }

  /// Find catalog tracks similar to one external preview.
  Future<SimilarExternalResponse> similarExternal({
    required String title,
    required String artist,
    String? primaryGenre,
    String? previewUrl,
    required DateTime now,
    required String sessionId,
    required List<ListenEvent> events,
    required List<String> favoriteGenres,
    int limit = 20,
    int? seed,
    String mode = 'context',
  }) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '/similar/external',
        data: buildSimilarExternalPayload(
          title: title,
          artist: artist,
          primaryGenre: primaryGenre,
          previewUrl: previewUrl,
          now: now,
          sessionId: sessionId,
          events: events,
          favoriteGenres: favoriteGenres,
          limit: limit,
          seed: seed,
          mode: mode,
        ),
        options: Options(receiveTimeout: const Duration(seconds: 35)),
      );
      return SimilarExternalResponse.fromJson(response.data!);
    } on DioException catch (error) {
      throw ApiException(_describe(error));
    } on ApiException {
      rethrow;
    } catch (_) {
      throw const ApiException('Backend returned an invalid response');
    }
  }

  String _describe(DioException error) {
    final status = error.response?.statusCode;
    if (status == 422) {
      return 'Backend rejected the request (HTTP 422)';
    }
    if (status != null && status >= 500) {
      return 'Backend error (HTTP $status)';
    }
    if (status != null) {
      return 'Backend returned HTTP $status';
    }
    if (error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.receiveTimeout ||
        error.type == DioExceptionType.sendTimeout) {
      return 'Backend request timed out';
    }
    return 'Cannot reach backend';
  }
}

/// API client rebuilt whenever the backend URL setting changes.
final apiClientProvider = Provider<ApiClient>((ref) {
  final settings = ref.watch(settingsProvider);
  return ApiClient(baseUrl: settings.backendUrl);
});

/// Look up track metadata through the backend, returning null when offline.
///
/// Results are cached in memory for the app session, so rebuilding or
/// scrolling history rows does not repeat the lookup for the same track id.
final trackLookupProvider = FutureProvider.family<Track?, String>((
  ref,
  trackId,
) async {
  try {
    return await ref.watch(apiClientProvider).getTrack(trackId);
  } catch (_) {
    return null;
  }
});
