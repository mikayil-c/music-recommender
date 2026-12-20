import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_recommender/api.dart';
import 'package:music_recommender/preview.dart';

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.body, {this.statusCode = 200});

  final Map<String, dynamic> body;
  final int statusCode;
  int calls = 0;
  RequestOptions? lastOptions;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls++;
    lastOptions = options;
    return ResponseBody.fromString(
      jsonEncode(body),
      statusCode,
      headers: const {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

PreviewResolver _resolverFor(_StubAdapter adapter) {
  final dio = Dio();
  dio.httpClientAdapter = adapter;
  return PreviewResolver(dio: dio);
}

void main() {
  group('normalizeTitle', () {
    test('cuts remix suffixes after " - "', () {
      expect(
        normalizeTitle('Bitter Sweet Symphony - Steve 80 Remix Edit'),
        'bitter sweet symphony',
      );
      expect(
        normalizeTitle('Hurts 2B Human (feat. Khalid) - Midnight Kids Remix'),
        'hurts 2b human',
      );
      expect(normalizeTitle('Suave (Remix)'), 'suave');
    });

    test('cuts feat and ft credits', () {
      expect(normalizeTitle('Love Me (feat. Mustard)'), 'love me');
      expect(normalizeTitle('Song feat. Somebody'), 'song');
      expect(normalizeTitle('Song ft. Somebody'), 'song');
      expect(normalizeTitle('Song feat Somebody'), 'song');
      expect(normalizeTitle('Feather'), 'feather');
    });

    test('removes text inside parentheses and brackets', () {
      expect(normalizeTitle('Song [Deluxe Edition] (Live)'), 'song');
      expect(
        normalizeTitle('Endnu (feat. Gilli, Benny Jamz & Branco)'),
        'endnu',
      );
    });

    test('preserves accents and removes punctuation', () {
      expect(normalizeTitle('Beyoncé - Single'), 'beyoncé');
      expect(normalizeTitle("Don't Wanna Love You"), 'dont wanna love you');
      expect(normalizeTitle('Triângulo!!'), 'triângulo');
      expect(normalizeTitle('P!nk'), 'pnk');
    });

    test('collapses whitespace and lowercases', () {
      expect(normalizeTitle('  The   Water   Dance  '), 'the water dance');
      expect(normalizeTitle('CRAZY ON YOU'), 'crazy on you');
    });
  });

  group('normalizeArtist', () {
    test('lowercases, removes punctuation and collapses whitespace', () {
      expect(normalizeArtist('Wisin & Yandel'), 'wisin yandel');
      expect(normalizeArtist("Manfred Mann's Earth Band"), 'manfred manns earth band');
      expect(normalizeArtist('  Rosalía,  J Balvin '), 'rosalía j balvin');
      expect(normalizeArtist('The Gap Band'), 'the gap band');
    });
  });

  group('isPreviewMatch', () {
    test('accepts a remix-suffixed catalog title with matching artist', () {
      expect(
        isPreviewMatch(
          trackName: 'Bitter Sweet Symphony - Steve 80 Remix Edit',
          trackArtist: 'Nicky Starr',
          candidateTitle: 'Bitter Sweet Symphony',
          candidateArtist: 'Nicky Starr',
          previewUrl: 'https://audio.example/preview.m4a',
        ),
        isTrue,
      );
    });

    test('accepts feat and bracket differences after normalization', () {
      expect(
        isPreviewMatch(
          trackName: 'Endnu (feat. Gilli, Benny Jamz & Branco)',
          trackArtist: 'Stepz',
          candidateTitle: 'Endnu',
          candidateArtist: 'Stepz',
          previewUrl: 'https://audio.example/preview.m4a',
        ),
        isTrue,
      );
    });

    test('accepts when one normalized artist contains the other', () {
      expect(
        isPreviewMatch(
          trackName: 'Heartless (feat. Mustard)',
          trackArtist: 'Polo G',
          candidateTitle: 'Heartless',
          candidateArtist: 'Polo G feat. Mustard',
          previewUrl: 'https://audio.example/preview.m4a',
        ),
        isTrue,
      );
    });

    test('accepts matching accented titles and artists', () {
      expect(
        isPreviewMatch(
          trackName: 'Triângulo',
          trackArtist: 'Les Gordon',
          candidateTitle: 'Triângulo',
          candidateArtist: 'Les Gordon',
          previewUrl: 'https://audio.example/preview.m4a',
        ),
        isTrue,
      );
    });

    test('rejects a different artist even when the title matches', () {
      expect(
        isPreviewMatch(
          trackName: 'Hello',
          trackArtist: 'Adele',
          candidateTitle: 'Hello',
          candidateArtist: 'Lionel Richie',
          previewUrl: 'https://audio.example/preview.m4a',
        ),
        isFalse,
      );
    });

    test('rejects a different title even when the artist matches', () {
      expect(
        isPreviewMatch(
          trackName: 'Love Me',
          trackArtist: 'Justin Bieber',
          candidateTitle: 'Love Me Not',
          candidateArtist: 'Justin Bieber',
          previewUrl: 'https://audio.example/preview.m4a',
        ),
        isFalse,
      );
    });

    test('rejects an empty or missing previewUrl', () {
      expect(
        isPreviewMatch(
          trackName: 'Love Me',
          trackArtist: 'Justin Bieber',
          candidateTitle: 'Love Me',
          candidateArtist: 'Justin Bieber',
          previewUrl: '',
        ),
        isFalse,
      );
      expect(
        isPreviewMatch(
          trackName: 'Love Me',
          trackArtist: 'Justin Bieber',
          candidateTitle: 'Love Me',
          candidateArtist: 'Justin Bieber',
          previewUrl: null,
        ),
        isFalse,
      );
    });

    test('rejects accented and unaccented spellings as different titles', () {
      expect(
        isPreviewMatch(
          trackName: 'Café del Mar',
          trackArtist: 'Artist',
          candidateTitle: 'Cafe del Mar',
          candidateArtist: 'Artist',
          previewUrl: 'https://audio.example/preview.m4a',
        ),
        isFalse,
      );
    });
  });

  group('PreviewResolver', () {
    const track = Track(
      trackId: 'track-1',
      trackName: 'Hurts 2B Human (feat. Khalid) - Midnight Kids Remix',
      trackArtist: 'P!nk',
      playlistGenre: 'pop',
      durationMs: 190000,
    );

    test('queries iTunes with the normalized term and caches the match', () async {
      final adapter = _StubAdapter({
        'resultCount': 2,
        'results': [
          {
            'trackName': 'Hurts 2B Human',
            'artistName': 'Different Artist',
            'previewUrl': 'https://audio.example/wrong.m4a',
            'artworkUrl100': 'https://art.example/wrong.jpg',
          },
          {
            'trackName': 'Hurts 2B Human (feat. Khalid)',
            'artistName': 'P!nk',
            'previewUrl': 'https://audio.example/right.m4a',
            'artworkUrl100': 'https://art.example/right.jpg',
          },
        ],
      });
      final resolver = _resolverFor(adapter);

      final first = await resolver.resolve(track);
      expect(first.previewUrl, 'https://audio.example/right.m4a');
      expect(first.artworkUrl100, 'https://art.example/right.jpg');
      expect(adapter.lastOptions?.queryParameters, {
        'term': 'hurts 2b human pnk',
        'media': 'music',
        'entity': 'song',
        'limit': '10',
        'country': 'US',
      });

      final second = await resolver.resolve(track);
      expect(second.previewUrl, 'https://audio.example/right.m4a');
      expect(adapter.calls, 1);
    });

    test('throws PreviewNotFound when no result matches strictly', () async {
      final adapter = _StubAdapter({
        'resultCount': 1,
        'results': [
          {
            'trackName': 'Hurts 2B Human',
            'artistName': 'Different Artist',
            'previewUrl': 'https://audio.example/wrong.m4a',
          },
        ],
      });
      final resolver = _resolverFor(adapter);

      await expectLater(
        resolver.resolve(track),
        throwsA(isA<PreviewNotFound>()),
      );
    });

    test('throws PreviewServiceError on HTTP errors', () async {
      final adapter = _StubAdapter({'error': 'bad'}, statusCode: 500);
      final resolver = _resolverFor(adapter);

      await expectLater(
        resolver.resolve(track),
        throwsA(
          isA<PreviewServiceError>().having(
            (error) => error.message,
            'message',
            'Preview service error (HTTP 500)',
          ),
        ),
      );
    });
  });
}
