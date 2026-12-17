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
  Future<List<Track>> searchTracks(String query, {int limit = 20}) async {
    try {
      final response = await _dio.get<List<dynamic>>(
        '/tracks/search',
        queryParameters: {'q': query, 'limit': limit},
      );
      final rows = response.data ?? const [];
      return rows
          .map((item) => Track.fromJson(item as Map<String, dynamic>))
          .toList();
    } on DioException catch (error) {
      throw ApiException(_describe(error));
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
    }
  }

  String _describe(DioException error) {
    final status = error.response?.statusCode;
    if (status != null) {
      return 'Backend returned HTTP $status';
    }
    if (error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.receiveTimeout) {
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
final trackLookupProvider = FutureProvider.autoDispose.family<Track?, String>((
  ref,
  trackId,
) async {
  try {
    return await ref.watch(apiClientProvider).getTrack(trackId);
  } catch (_) {
    return null;
  }
});
