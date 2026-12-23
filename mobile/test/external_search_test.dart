import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_recommender/api.dart';
import 'package:music_recommender/external_search.dart';

class _StubResponse {
  const _StubResponse(this.body, {this.statusCode = 200});

  final Map<String, dynamic> body;
  final int statusCode;
}

class _RoutedAdapter implements HttpClientAdapter {
  _RoutedAdapter(this.responses);

  final Map<String, _StubResponse> responses;
  final List<RequestOptions> requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final response = responses[options.uri.host];
    if (response == null) {
      return ResponseBody.fromString(
        jsonEncode({'error': 'missing route'}),
        404,
        headers: const {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    return ResponseBody.fromString(
      jsonEncode(response.body),
      response.statusCode,
      headers: const {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test(
    'parses iTunes results with previews and skips unusable entries',
    () async {
      final adapter = _RoutedAdapter({
        'itunes.apple.com': const _StubResponse({
          'resultCount': 4,
          'results': [
            {
              'trackId': 1,
              'trackName': 'Aşkın Sen Koy',
              'artistName': 'Müslüm Gürses',
              'previewUrl': 'https://audio.example/askin.m4a',
              'artworkUrl100': 'https://art.example/askin.jpg',
              'trackTimeMillis': 241000,
              'primaryGenreName': 'Rock',
            },
            {
              'trackId': 2,
              'trackName': 'Aşkın Sen Koy',
              'artistName': 'Müslüm Gürses',
              'previewUrl': 'https://audio.example/duplicate.m4a',
            },
            {
              'trackId': 3,
              'trackName': 'No Preview',
              'artistName': 'Müslüm Gürses',
            },
            {
              'trackId': 4,
              'trackName': 'Seni Yazdım',
              'artistName': 'Müslüm Gürses',
              'previewUrl': 'https://audio.example/seni.m4a',
              'trackTimeMillis': 198000,
            },
          ],
        }),
      });
      final dio = Dio();
      dio.httpClientAdapter = adapter;
      final service = ExternalSearchService(dio: dio);

      final results = await service.search('Müslüm Gürses');

      expect(results, hasLength(2));
      expect(results[0].trackName, 'Aşkın Sen Koy');
      expect(results[0].trackArtist, 'Müslüm Gürses');
      expect(results[0].trackId, 'itunes:1');
      expect(results[0].playlistGenre, 'iTunes');
      expect(results[0].durationMs, 241000);
      expect(results[0].isExternal, isTrue);
      expect(results[0].previewUrl, 'https://audio.example/askin.m4a');
      expect(results[0].artworkUrl100, 'https://art.example/askin.jpg');
      expect(results[0].primaryGenre, 'Rock');
      expect(results[1].trackName, 'Seni Yazdım');
      expect(results[1].primaryGenre, isNull);
      expect(adapter.requests, hasLength(1));
      final request = adapter.requests.single;
      expect(request.uri.host, 'itunes.apple.com');
      expect(request.queryParameters['term'], 'Müslüm Gürses');
      expect(request.queryParameters['country'], 'US');
    },
  );

  test('falls back to Deezer when iTunes returns no tracks', () async {
    final adapter = _RoutedAdapter({
      'itunes.apple.com': const _StubResponse({
        'resultCount': 0,
        'results': [],
      }),
      'api.deezer.com': const _StubResponse({
        'data': [
          {
            'id': 42,
            'title': 'Nilüfer',
            'artist': {'name': 'Müslüm Gürses'},
            'album': {'cover_medium': 'https://art.example/nilufer.jpg'},
            'preview': 'https://audio.example/nilufer.mp3',
            'duration': 235,
          },
        ],
      }),
    });
    final dio = Dio();
    dio.httpClientAdapter = adapter;
    final service = ExternalSearchService(dio: dio);

    final results = await service.search('Müslüm Gürses');

    expect(results, hasLength(1));
    expect(results.single.trackName, 'Nilüfer');
    expect(results.single.trackArtist, 'Müslüm Gürses');
    expect(results.single.trackId, 'deezer:42');
    expect(results.single.playlistGenre, 'Deezer');
    expect(results.single.primaryGenre, isNull);
    expect(results.single.durationMs, 235000);
    expect(results.single.previewUrl, 'https://audio.example/nilufer.mp3');
    expect(results.single.artworkUrl100, 'https://art.example/nilufer.jpg');
    expect(adapter.requests.map((request) => request.uri.host), [
      'itunes.apple.com',
      'api.deezer.com',
    ]);
  });

  test('falls back to Deezer when iTunes fails', () async {
    final adapter = _RoutedAdapter({
      'itunes.apple.com': const _StubResponse({
        'error': 'rate limited',
      }, statusCode: 503),
      'api.deezer.com': const _StubResponse({
        'data': [
          {
            'id': 7,
            'title': 'Affet',
            'artist': {'name': 'Müslüm Gürses'},
            'preview': 'https://audio.example/affet.mp3',
          },
        ],
      }),
    });
    final dio = Dio();
    dio.httpClientAdapter = adapter;
    final service = ExternalSearchService(dio: dio);

    final results = await service.search('Müslüm Gürses');

    expect(results, hasLength(1));
    expect(results.single.trackName, 'Affet');
  });

  test('throws ExternalSearchError when both services fail', () async {
    final adapter = _RoutedAdapter({
      'itunes.apple.com': const _StubResponse({
        'error': 'rate limited',
      }, statusCode: 503),
      'api.deezer.com': const _StubResponse({'error': 'down'}, statusCode: 500),
    });
    final dio = Dio();
    dio.httpClientAdapter = adapter;
    final service = ExternalSearchService(dio: dio);

    await expectLater(
      service.search('Müslüm Gürses'),
      throwsA(
        isA<ExternalSearchError>().having(
          (error) => error.message,
          'message',
          'iTunes search error (HTTP 503)',
        ),
      ),
    );
  });

  test('refreshes a Deezer preview using the track id endpoint', () async {
    final adapter = _RoutedAdapter({
      'api.deezer.com': const _StubResponse({
        'id': 42,
        'title': 'Nilüfer',
        'preview': 'https://audio.example/fresh.mp3',
      }),
    });
    final dio = Dio();
    dio.httpClientAdapter = adapter;
    final service = ExternalSearchService(dio: dio);
    const track = Track(
      trackId: 'deezer:42',
      trackName: 'Nilüfer',
      trackArtist: 'Müslüm Gürses',
      playlistGenre: 'Deezer',
      durationMs: 235000,
      isExternal: true,
      previewUrl: 'https://audio.example/expired.mp3',
      artworkUrl100: 'https://art.example/nilufer.jpg',
    );

    final preview = await service.refreshDeezerPreview(track);

    expect(preview.trackName, 'Nilüfer');
    expect(preview.artistName, 'Müslüm Gürses');
    expect(preview.previewUrl, 'https://audio.example/fresh.mp3');
    expect(preview.artworkUrl100, 'https://art.example/nilufer.jpg');
    expect(adapter.requests, hasLength(1));
    final request = adapter.requests.single;
    expect(request.method, 'GET');
    expect(request.uri.host, 'api.deezer.com');
    expect(request.uri.path, '/track/42');
    expect(request.queryParameters, isEmpty);
  });

  test('rejects a Deezer refresh without a numeric track id', () async {
    final adapter = _RoutedAdapter({});
    final dio = Dio();
    dio.httpClientAdapter = adapter;
    final service = ExternalSearchService(dio: dio);
    const track = Track(
      trackId: 'deezer:https://audio.example/expired.mp3',
      trackName: 'Nilüfer',
      trackArtist: 'Müslüm Gürses',
      playlistGenre: 'Deezer',
      durationMs: 235000,
      isExternal: true,
      previewUrl: 'https://audio.example/expired.mp3',
    );

    await expectLater(
      service.refreshDeezerPreview(track),
      throwsA(isA<ExternalSearchError>()),
    );
    expect(adapter.requests, isEmpty);
  });

  test('throws when a refreshed Deezer track has no preview', () async {
    final adapter = _RoutedAdapter({
      'api.deezer.com': const _StubResponse({'id': 42, 'title': 'Nilüfer'}),
    });
    final dio = Dio();
    dio.httpClientAdapter = adapter;
    final service = ExternalSearchService(dio: dio);
    const track = Track(
      trackId: 'deezer:42',
      trackName: 'Nilüfer',
      trackArtist: 'Müslüm Gürses',
      playlistGenre: 'Deezer',
      durationMs: 235000,
      isExternal: true,
      previewUrl: 'https://audio.example/expired.mp3',
    );

    await expectLater(
      service.refreshDeezerPreview(track),
      throwsA(
        isA<ExternalSearchError>().having(
          (error) => error.message,
          'message',
          'Deezer track has no refreshed preview',
        ),
      ),
    );
  });
}
