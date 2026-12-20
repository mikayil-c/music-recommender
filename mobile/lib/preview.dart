import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api.dart';

/// iTunes Search API endpoint used for 30-second preview lookups.
const String itunesSearchUrl = 'https://itunes.apple.com/search';

/// Timeout for one preview lookup request.
const Duration previewLookupTimeout = Duration(seconds: 8);

/// Preview metadata returned by the iTunes Search API.
class PreviewInfo {
  const PreviewInfo({
    required this.trackName,
    required this.artistName,
    required this.previewUrl,
    required this.artworkUrl100,
  });

  final String trackName;
  final String artistName;
  final String previewUrl;
  final String? artworkUrl100;
}

/// Raised when no strict-match preview exists for a track.
class PreviewNotFound implements Exception {
  const PreviewNotFound();

  @override
  String toString() => 'Preview not available for this track';
}

/// Raised when the preview lookup fails because of network or API errors.
class PreviewServiceError implements Exception {
  const PreviewServiceError(this.message);

  final String message;

  @override
  String toString() => message;
}

final RegExp _bracketText = RegExp(r'\([^)]*\)|\[[^\]]*\]');
final RegExp _featureCredit = RegExp(r'\b(?:feat\b\.?|ft\.)');
final RegExp _punctuation = RegExp(r'[^\p{L}\p{N}_\s]', unicode: true);
final RegExp _whitespace = RegExp(r'\s+');

/// Normalize a track title for strict preview matching.
///
/// Lowercases, removes bracketed text, cuts at " - ", cuts from a
/// "feat"/"feat."/"ft." credit onward, removes punctuation and collapses
/// whitespace.
String normalizeTitle(String value) {
  var text = value.toLowerCase();
  text = text.replaceAll(_bracketText, ' ');
  final dashIndex = text.indexOf(' - ');
  if (dashIndex >= 0) {
    text = text.substring(0, dashIndex);
  }
  final featureMatch = _featureCredit.firstMatch(text);
  if (featureMatch != null) {
    text = text.substring(0, featureMatch.start);
  }
  text = text.replaceAll(_punctuation, '');
  return text.replaceAll(_whitespace, ' ').trim();
}

/// Normalize an artist name for strict preview matching.
String normalizeArtist(String value) {
  var text = value.toLowerCase();
  text = text.replaceAll(_punctuation, '');
  return text.replaceAll(_whitespace, ' ').trim();
}

/// Whether one iTunes result is an accepted preview for a track.
///
/// Requires a non-empty preview URL, equal normalized titles and one
/// normalized artist string containing the other.
bool isPreviewMatch({
  required String trackName,
  required String trackArtist,
  required String? candidateTitle,
  required String? candidateArtist,
  required String? previewUrl,
}) {
  if (previewUrl == null || previewUrl.trim().isEmpty) {
    return false;
  }
  if (normalizeTitle(candidateTitle ?? '') != normalizeTitle(trackName)) {
    return false;
  }
  final trackArtistNorm = normalizeArtist(trackArtist);
  final candidateArtistNorm = normalizeArtist(candidateArtist ?? '');
  return trackArtistNorm.contains(candidateArtistNorm) ||
      candidateArtistNorm.contains(trackArtistNorm);
}

/// Resolves 30-second previews with the iTunes Search API and an in-memory
/// session cache. Preview URLs are never persisted.
class PreviewResolver {
  PreviewResolver({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: previewLookupTimeout,
              receiveTimeout: previewLookupTimeout,
              sendTimeout: previewLookupTimeout,
            ),
          );

  final Dio _dio;
  final Map<String, PreviewInfo> _cache = <String, PreviewInfo>{};

  /// Return the preview for [track], or throw [PreviewNotFound] or
  /// [PreviewServiceError].
  Future<PreviewInfo> resolve(Track track) async {
    final cached = _cache[track.trackId];
    if (cached != null) {
      return cached;
    }
    final term =
        '${normalizeTitle(track.trackName)} '
        '${normalizeArtist(track.trackArtist)}';
    final dynamic data;
    try {
      final response = await _dio
          .get<dynamic>(
            itunesSearchUrl,
            queryParameters: {
              'term': term,
              'media': 'music',
              'entity': 'song',
              'limit': '10',
              'country': 'US',
            },
            options: Options(responseType: ResponseType.json),
          )
          .timeout(previewLookupTimeout);
      data = response.data;
    } on TimeoutException {
      throw const PreviewServiceError('Preview lookup timed out');
    } on DioException catch (error) {
      throw PreviewServiceError(_describe(error));
    } catch (_) {
      throw const PreviewServiceError(
        'Preview service returned an invalid response',
      );
    }

    final Map<String, dynamic> body;
    try {
      if (data is Map<String, dynamic>) {
        body = data;
      } else if (data is Map) {
        body = Map<String, dynamic>.from(data);
      } else if (data is String) {
        body = jsonDecode(data) as Map<String, dynamic>;
      } else {
        throw const FormatException();
      }
    } catch (_) {
      throw const PreviewServiceError(
        'Preview service returned an invalid response',
      );
    }

    final rawResults = body['results'];
    if (rawResults is! List) {
      throw const PreviewServiceError(
        'Preview service returned an invalid response',
      );
    }

    for (final rawResult in rawResults) {
      if (rawResult is! Map) {
        continue;
      }
      final result = Map<String, dynamic>.from(rawResult);
      final previewUrl = (result['previewUrl'] ?? '').toString().trim();
      final candidateTitle = result['trackName']?.toString();
      final candidateArtist = result['artistName']?.toString();
      if (!isPreviewMatch(
        trackName: track.trackName,
        trackArtist: track.trackArtist,
        candidateTitle: candidateTitle,
        candidateArtist: candidateArtist,
        previewUrl: previewUrl,
      )) {
        continue;
      }
      final artwork = result['artworkUrl100']?.toString().trim();
      final info = PreviewInfo(
        trackName: candidateTitle ?? '',
        artistName: candidateArtist ?? '',
        previewUrl: previewUrl,
        artworkUrl100: artwork == null || artwork.isEmpty ? null : artwork,
      );
      _cache[track.trackId] = info;
      return info;
    }

    throw const PreviewNotFound();
  }

  String _describe(DioException error) {
    final status = error.response?.statusCode;
    if (status != null) {
      return 'Preview service error (HTTP $status)';
    }
    if (error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.receiveTimeout ||
        error.type == DioExceptionType.sendTimeout) {
      return 'Preview lookup timed out';
    }
    return 'Cannot reach the preview service';
  }
}

/// App-wide preview resolver with a session-only in-memory cache.
final previewResolverProvider = Provider<PreviewResolver>(
  (ref) => PreviewResolver(),
);
