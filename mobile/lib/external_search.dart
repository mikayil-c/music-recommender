import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api.dart';
import 'preview.dart';

/// Deezer Search API endpoint used as a fallback for external tracks.
const String deezerSearchUrl = 'https://api.deezer.com/search';

/// Deezer track endpoint used to refresh an expired preview URL by id.
const String deezerTrackUrl = 'https://api.deezer.com/track';

/// Deezer track ids are numeric.
final RegExp _deezerTrackIdPattern = RegExp(r'^\d+$');

/// Timeout for one external search request.
const Duration externalSearchTimeout = Duration(seconds: 8);

/// Maximum number of external tracks returned for one query.
const int externalSearchLimit = 20;

/// Raised when the external search service cannot return results.
class ExternalSearchError implements Exception {
  const ExternalSearchError(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Searches iTunes with a Deezer fallback for tracks outside the catalog.
///
/// Only results with a playable preview URL are returned. These tracks are
/// meant for search and playback only and never enter recommendations.
class ExternalSearchService {
  ExternalSearchService({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: externalSearchTimeout,
              receiveTimeout: externalSearchTimeout,
              sendTimeout: externalSearchTimeout,
            ),
          );

  final Dio _dio;

  /// Return external tracks matching [query], or throw [ExternalSearchError].
  Future<List<Track>> search(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return const <Track>[];
    }

    ExternalSearchError? itunesError;
    try {
      final tracks = await _searchItunes(trimmed);
      if (tracks.isNotEmpty) {
        return tracks;
      }
    } on ExternalSearchError catch (error) {
      itunesError = error;
    }

    try {
      return await _searchDeezer(trimmed);
    } on ExternalSearchError catch (error) {
      throw itunesError ?? error;
    }
  }

  Future<List<Track>> _searchItunes(String query) async {
    final body = await _getJson(
      itunesSearchUrl,
      queryParameters: {
        'term': query,
        'media': 'music',
        'entity': 'song',
        'limit': '$externalSearchLimit',
        'country': 'US',
      },
      serviceName: 'iTunes',
    );
    final rawResults = body['results'];
    if (rawResults is! List) {
      throw const ExternalSearchError(
        'iTunes search returned an invalid response',
      );
    }
    final tracks = <Track>[];
    final seen = <String>{};
    for (final rawResult in rawResults) {
      if (rawResult is! Map) {
        continue;
      }
      final result = Map<String, dynamic>.from(rawResult);
      final previewUrl = (result['previewUrl'] ?? '').toString().trim();
      final title = (result['trackName'] ?? '').toString().trim();
      final artist = (result['artistName'] ?? '').toString().trim();
      if (previewUrl.isEmpty || title.isEmpty || artist.isEmpty) {
        continue;
      }
      if (!_addUnique(seen, title, artist)) {
        continue;
      }
      final rawId = (result['trackId'] ?? '').toString().trim();
      final rawDuration = result['trackTimeMillis'];
      final durationMs = rawDuration is num && rawDuration > 0
          ? rawDuration.round()
          : 30000;
      final artwork = (result['artworkUrl100'] ?? '').toString().trim();
      final primaryGenre = (result['primaryGenreName'] ?? '')
          .toString()
          .trim();
      tracks.add(
        Track(
          trackId: 'itunes:${rawId.isEmpty ? previewUrl : rawId}',
          trackName: title,
          trackArtist: artist,
          playlistGenre: 'iTunes',
          durationMs: durationMs,
          isExternal: true,
          previewUrl: previewUrl,
          artworkUrl100: artwork.isEmpty ? null : artwork,
          primaryGenre: primaryGenre.isEmpty ? null : primaryGenre,
        ),
      );
      if (tracks.length >= externalSearchLimit) {
        break;
      }
    }
    return tracks;
  }

  Future<List<Track>> _searchDeezer(String query) async {
    final body = await _getJson(
      deezerSearchUrl,
      queryParameters: {'q': query, 'limit': '$externalSearchLimit'},
      serviceName: 'Deezer',
    );
    final rawResults = body['data'];
    if (rawResults is! List) {
      throw const ExternalSearchError(
        'Deezer search returned an invalid response',
      );
    }
    final tracks = <Track>[];
    final seen = <String>{};
    for (final rawResult in rawResults) {
      if (rawResult is! Map) {
        continue;
      }
      final result = Map<String, dynamic>.from(rawResult);
      final previewUrl = (result['preview'] ?? '').toString().trim();
      final title = (result['title'] ?? '').toString().trim();
      final rawArtist = result['artist'];
      final artist = rawArtist is Map
          ? (rawArtist['name'] ?? '').toString().trim()
          : '';
      if (previewUrl.isEmpty || title.isEmpty || artist.isEmpty) {
        continue;
      }
      if (!_addUnique(seen, title, artist)) {
        continue;
      }
      final rawId = (result['id'] ?? '').toString().trim();
      final rawDuration = result['duration'];
      final durationMs = rawDuration is num && rawDuration > 0
          ? (rawDuration * 1000).round()
          : 30000;
      final rawAlbum = result['album'];
      final artwork = rawAlbum is Map
          ? (rawAlbum['cover_medium'] ?? '').toString().trim()
          : '';
      tracks.add(
        Track(
          trackId: 'deezer:${rawId.isEmpty ? previewUrl : rawId}',
          trackName: title,
          trackArtist: artist,
          playlistGenre: 'Deezer',
          durationMs: durationMs,
          isExternal: true,
          previewUrl: previewUrl,
          artworkUrl100: artwork.isEmpty ? null : artwork,
        ),
      );
      if (tracks.length >= externalSearchLimit) {
        break;
      }
    }
    return tracks;
  }

  /// Re-fetch a Deezer track by id to obtain a fresh preview URL.
  ///
  /// Called once when an external Deezer track fails to load because Deezer
  /// preview URLs include an expiry time. Throws [ExternalSearchError] if the
  /// track id is missing or the response has no usable preview URL.
  Future<PreviewInfo> refreshDeezerPreview(Track track) async {
    final id = _deezerTrackId(track.trackId);
    if (id == null) {
      throw const ExternalSearchError('Deezer track id is missing');
    }
    final body = await _getJson(
      '$deezerTrackUrl/$id',
      queryParameters: const <String, dynamic>{},
      serviceName: 'Deezer',
    );
    final previewUrl = (body['preview'] ?? '').toString().trim();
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

  String? _deezerTrackId(String trackId) {
    const prefix = 'deezer:';
    if (!trackId.startsWith(prefix)) {
      return null;
    }
    final id = trackId.substring(prefix.length);
    return _deezerTrackIdPattern.hasMatch(id) ? id : null;
  }

  bool _addUnique(Set<String> seen, String title, String artist) {
    final key = '${normalizeTitle(title)}|${normalizeArtist(artist)}';
    return seen.add(key);
  }

  Future<Map<String, dynamic>> _getJson(
    String url, {
    required Map<String, dynamic> queryParameters,
    required String serviceName,
  }) async {
    final dynamic data;
    try {
      final response = await _dio
          .get<dynamic>(
            url,
            queryParameters: queryParameters,
            options: Options(responseType: ResponseType.json),
          )
          .timeout(externalSearchTimeout);
      data = response.data;
    } on TimeoutException {
      throw ExternalSearchError('$serviceName search timed out');
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      if (status != null) {
        throw ExternalSearchError('$serviceName search error (HTTP $status)');
      }
      if (error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.receiveTimeout ||
          error.type == DioExceptionType.sendTimeout) {
        throw ExternalSearchError('$serviceName search timed out');
      }
      throw ExternalSearchError('Cannot reach $serviceName search');
    } catch (_) {
      throw ExternalSearchError(
        '$serviceName search returned an invalid response',
      );
    }

    try {
      if (data is Map<String, dynamic>) {
        return data;
      }
      if (data is Map) {
        return Map<String, dynamic>.from(data);
      }
      if (data is String) {
        final decoded = jsonDecode(data);
        if (decoded is Map) {
          return Map<String, dynamic>.from(decoded);
        }
      }
      throw const FormatException();
    } catch (_) {
      throw ExternalSearchError(
        '$serviceName search returned an invalid response',
      );
    }
  }
}

/// App-wide external search service.
final externalSearchProvider = Provider<ExternalSearchService>(
  (ref) => ExternalSearchService(),
);
