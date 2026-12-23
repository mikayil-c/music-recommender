import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:music_recommender/api.dart';
import 'package:music_recommender/db.dart';
import 'package:music_recommender/external_search.dart';
import 'package:music_recommender/main.dart';
import 'package:music_recommender/player.dart';
import 'package:music_recommender/preview.dart';
import 'package:music_recommender/screens/home_screen.dart';
import 'package:music_recommender/screens/settings_screen.dart';

import 'fake_audio_backend.dart';
import 'fake_external_search.dart';
import 'fake_preview_resolver.dart';

const AppSettings testSettings = AppSettings(
  favoriteGenres: ['pop'],
  backendUrl: 'http://fake',
  userId: 'user-1',
);

class _RecordedRecommendCall {
  const _RecordedRecommendCall({
    required this.mode,
    required this.seed,
    required this.now,
    required this.sessionId,
    required this.events,
    required this.genres,
  });

  final String mode;
  final int? seed;
  final DateTime now;
  final String sessionId;
  final List<ListenEvent> events;
  final List<String> genres;
}

class _FakeRecommenderApi extends ApiClient {
  _FakeRecommenderApi({
    this.response,
    this.generalResponse,
    this.error,
    this.getTrackError,
  }) : super(baseUrl: 'http://fake');

  RecommendResponse? response;
  RecommendResponse? generalResponse;
  ApiException? error;
  ApiException? getTrackError;
  final List<_RecordedRecommendCall> calls = [];
  DateTime? lastNow;
  String? lastSessionId;
  List<ListenEvent>? lastEvents;
  List<String>? lastGenres;
  String? lastMode;
  int? lastSeed;

  int get recommendCalls => calls.length;

  List<_RecordedRecommendCall> callsFor(String mode) =>
      calls.where((call) => call.mode == mode).toList();

  @override
  Future<RecommendResponse> recommend({
    required DateTime now,
    required String sessionId,
    required List<ListenEvent> events,
    required List<String> favoriteGenres,
    int limit = 20,
    int? seed,
    String mode = 'context',
  }) async {
    calls.add(
      _RecordedRecommendCall(
        mode: mode,
        seed: seed,
        now: now,
        sessionId: sessionId,
        events: events,
        genres: favoriteGenres,
      ),
    );
    lastNow = now;
    lastSessionId = sessionId;
    lastEvents = events;
    lastGenres = favoriteGenres;
    lastMode = mode;
    lastSeed = seed;
    final failure = error;
    if (failure != null) {
      throw failure;
    }
    if (mode == 'general' && generalResponse != null) {
      return generalResponse!;
    }
    return response ??
        const RecommendResponse(
          modelVersion: 'v0.6',
          recommendations: <Recommendation>[],
        );
  }

  @override
  Future<List<Track>> searchTracks(String query, {int limit = 20}) async {
    return const <Track>[];
  }

  @override
  Future<Track> getTrack(String trackId) async {
    final failure = getTrackError;
    if (failure != null) {
      throw failure;
    }
    return Track(
      trackId: trackId,
      trackName: 'Track $trackId',
      trackArtist: 'Artist',
      playlistGenre: 'pop',
      durationMs: 100000,
    );
  }
}

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.response);

  final ResponseBody response;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return response;
  }

  @override
  void close({bool force = false}) {}
}

Dio stubDio(ResponseBody response) {
  final dio = Dio(BaseOptions(baseUrl: 'http://fake'));
  dio.httpClientAdapter = _StubAdapter(response);
  return dio;
}

Future<ProviderContainer> pumpApp(
  WidgetTester tester, {
  required AppDatabase db,
  required ApiClient api,
  AppSettings settings = testSettings,
  DateTime Function()? clock,
  List<Override> overrides = const [],
}) async {
  final container = ProviderContainer(
    overrides: [
      databaseProvider.overrideWithValue(db),
      initialSettingsProvider.overrideWithValue(settings),
      apiClientProvider.overrideWithValue(api),
      audioBackendProvider.overrideWithValue(FakeAudioBackend()),
      previewResolverProvider.overrideWithValue(FakePreviewResolver()),
      externalSearchProvider.overrideWithValue(FakeExternalSearchService()),
      if (clock != null) clockProvider.overrideWithValue(clock),
      ...overrides,
    ],
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(container: container, child: const MusicApp()),
  );
  await tester.pumpAndSettle();
  return container;
}

Future<void> disposeApp(
  WidgetTester tester,
  AppDatabase db,
  ProviderContainer container,
) async {
  await tester.pumpWidget(const SizedBox());
  container.dispose();
  await db.close();
}

void main() {
  test('timeBucketLabel follows the PLAN section 6 boundaries', () {
    expect(timeBucketLabel(DateTime(2026, 12, 17, 5)), 'Morning');
    expect(timeBucketLabel(DateTime(2026, 12, 17, 11, 59)), 'Morning');
    expect(timeBucketLabel(DateTime(2026, 12, 17, 12)), 'Afternoon');
    expect(timeBucketLabel(DateTime(2026, 12, 17, 16, 59)), 'Afternoon');
    expect(timeBucketLabel(DateTime(2026, 12, 17, 17)), 'Evening');
    expect(timeBucketLabel(DateTime(2026, 12, 17, 21, 59)), 'Evening');
    expect(timeBucketLabel(DateTime(2026, 12, 17, 22)), 'Night');
    expect(timeBucketLabel(DateTime(2026, 12, 17, 4, 59)), 'Night');
  });

  test('buildRecommendPayload maps events, genres and optional seed', () {
    final now = DateTime(2026, 12, 17, 8, 30);
    const event = ListenEvent(
      eventId: 'ev-1',
      userId: 'user-1',
      trackId: 'track-1',
      startedAt: '2026-12-17T08:20:00+03:00',
      listenedMs: 5000,
      durationMs: 100000,
      completionRatio: 0.05,
      action: 'skip',
      source: 'search',
      sessionId: 'ses-1',
    );

    final payload = buildRecommendPayload(
      now: now,
      sessionId: 'ses-1',
      events: const [event],
      favoriteGenres: const ['pop', 'rock'],
      limit: 20,
      seed: 42,
    );

    expect(payload['now'], localIso8601(now));
    expect(payload['limit'], 20);
    expect(payload['session_id'], 'ses-1');
    expect(payload['favorite_genres'], ['pop', 'rock']);
    expect(payload['seed'], 42);
    expect(payload['mode'], 'context');
    final events = payload['events'] as List<dynamic>;
    expect(events, hasLength(1));
    expect(events.single, {
      'event_id': 'ev-1',
      'user_id': 'user-1',
      'track_id': 'track-1',
      'started_at': '2026-12-17T08:20:00+03:00',
      'listened_ms': 5000,
      'duration_ms': 100000,
      'completion_ratio': 0.05,
      'action': 'skip',
      'source': 'search',
      'session_id': 'ses-1',
    });

    final withoutSeed = buildRecommendPayload(
      now: now,
      sessionId: 'ses-2',
      events: const [],
      favoriteGenres: const [],
    );
    expect(withoutSeed.containsKey('seed'), isFalse);
    expect(withoutSeed['limit'], 20);
    expect(withoutSeed['mode'], 'context');

    final general = buildRecommendPayload(
      now: now,
      sessionId: 'ses-2',
      events: const [],
      favoriteGenres: const [],
      mode: 'general',
      seed: 7,
    );
    expect(general['mode'], 'general');
    expect(general['seed'], 7);

    final similar = buildSimilarExternalPayload(
      title: 'External Song',
      artist: 'External Artist',
      primaryGenre: 'Rock',
      previewUrl: 'https://audio-ssl.itunes.apple.com/preview/file.m4a',
      now: now,
      sessionId: 'ses-1',
      events: const [event],
      favoriteGenres: const ['pop'],
      limit: 20,
      seed: 9,
      mode: 'context',
    );
    expect(similar['title'], 'External Song');
    expect(similar['artist'], 'External Artist');
    expect(similar['primary_genre'], 'Rock');
    expect(
      similar['preview_url'],
      'https://audio-ssl.itunes.apple.com/preview/file.m4a',
    );
    expect(similar['session_id'], 'ses-1');
    expect(similar['favorite_genres'], ['pop']);
    expect(similar['events'], hasLength(1));
    expect(similar['mode'], 'context');
    expect(similar['seed'], 9);

    final similarWithoutGenre = buildSimilarExternalPayload(
      title: 'External Song',
      artist: 'External Artist',
      now: now,
      sessionId: 'ses-1',
      events: const [],
      favoriteGenres: const [],
    );
    expect(similarWithoutGenre['primary_genre'], isNull);
    expect(similarWithoutGenre['preview_url'], '');
  });

  test('computeRecommendSeed rotates with refresh, events and mode', () {
    const event = ListenEvent(
      eventId: 'ev-1',
      userId: 'user-1',
      trackId: 'track-1',
      startedAt: '2026-12-17T08:20:00+03:00',
      listenedMs: 5000,
      durationMs: 100000,
      completionRatio: 0.05,
      action: 'skip',
      source: 'search',
      sessionId: 'ses-1',
    );
    final base = computeRecommendSeed(
      refreshCount: 0,
      events: const [],
      mode: 'context',
    );
    final refreshed = computeRecommendSeed(
      refreshCount: 1,
      events: const [],
      mode: 'context',
    );
    final general = computeRecommendSeed(
      refreshCount: 0,
      events: const [],
      mode: 'general',
    );
    final withEvent = computeRecommendSeed(
      refreshCount: 0,
      events: const [event],
      mode: 'context',
    );
    final withOtherEvent = computeRecommendSeed(
      refreshCount: 0,
      events: const [
        ListenEvent(
          eventId: 'ev-2',
          userId: 'user-1',
          trackId: 'track-1',
          startedAt: '2026-12-17T08:20:00+03:00',
          listenedMs: 5000,
          durationMs: 100000,
          completionRatio: 0.05,
          action: 'skip',
          source: 'search',
          sessionId: 'ses-1',
        ),
      ],
      mode: 'context',
    );
    expect(base, isNot(refreshed));
    expect(base, isNot(general));
    expect(base, isNot(withEvent));
    expect(withEvent, isNot(withOtherEvent));
    for (final seed in [base, refreshed, general, withEvent]) {
      expect(seed, inInclusiveRange(1, maxRecommendSeed));
    }
  });

  test(
    'ApiClient maps malformed responses and HTTP errors to ApiException',
    () async {
      final now = DateTime(2026, 12, 17, 8, 30);
      final malformed = ApiClient(
        baseUrl: 'http://fake',
        dio: stubDio(
          ResponseBody.fromString(
            jsonEncode({
              'recommendations': [
                {'track_id': 'track-1'},
              ],
            }),
            200,
            headers: const {
              Headers.contentTypeHeader: [Headers.jsonContentType],
            },
          ),
        ),
      );
      await expectLater(
        malformed.recommend(
          now: now,
          sessionId: 'ses-1',
          events: const [],
          favoriteGenres: const [],
        ),
        throwsA(
          isA<ApiException>().having(
            (error) => error.message,
            'message',
            'Backend returned an invalid response',
          ),
        ),
      );

      final rejected = ApiClient(
        baseUrl: 'http://fake',
        dio: stubDio(
          ResponseBody.fromString(
            jsonEncode({'detail': 'bad input'}),
            422,
            headers: const {
              Headers.contentTypeHeader: [Headers.jsonContentType],
            },
          ),
        ),
      );
      await expectLater(
        rejected.recommend(
          now: now,
          sessionId: 'ses-1',
          events: const [],
          favoriteGenres: const [],
        ),
        throwsA(
          isA<ApiException>().having(
            (error) => error.message,
            'message',
            'Backend rejected the request (HTTP 422)',
          ),
        ),
      );
    },
  );

  testWidgets('home shows a snackbar when opening a recommendation fails', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final api = _FakeRecommenderApi(
      response: const RecommendResponse(
        modelVersion: 'v0.6',
        recommendations: [
          Recommendation(
            trackId: 'track-1',
            trackName: 'Morning Song',
            trackArtist: 'Artist One',
            playlistGenre: 'pop',
            score: 0.91,
            explore: false,
          ),
        ],
      ),
      getTrackError: const ApiException('Cannot reach backend'),
    );
    final container = await pumpApp(
      tester,
      db: db,
      api: api,
      clock: () => DateTime(2026, 12, 17, 8, 30),
    );

    await tester.tap(find.text('Morning Song'));
    await tester.pumpAndSettle();

    expect(find.text('Cannot reach backend'), findsOneWidget);
    expect(find.text('Now Playing'), findsNothing);
    expect(find.text('Morning Song'), findsOneWidget);

    await disposeApp(tester, db, container);
  });

  test(
    'currentSessionId continues under 30 minutes and rotates after',
    () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final start = DateTime.parse('2026-12-17T10:00:00+03:00');
      await db.insertListenEvent(
        ListenEventsCompanion.insert(
          eventId: 'ev-1',
          userId: 'user-1',
          trackId: 'track-1',
          startedAt: localIso8601(start),
          listenedMs: 10000,
          durationMs: 100000,
          completionRatio: 0.1,
          action: 'skip',
          source: 'search',
          sessionId: 'session-a',
        ),
      );

      expect(
        await db.currentSessionId(start.add(const Duration(minutes: 29))),
        'session-a',
      );
      expect(
        await db.currentSessionId(start.add(const Duration(minutes: 30))),
        isNot('session-a'),
      );
      await db.close();
    },
  );

  testWidgets('home fetches recommendations, shows explore badge and caches', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final now = DateTime(2026, 12, 17, 8, 30);
    final api = _FakeRecommenderApi(
      response: const RecommendResponse(
        modelVersion: 'v0.6',
        recommendations: [
          Recommendation(
            trackId: 'track-1',
            trackName: 'Morning Song',
            trackArtist: 'Artist One',
            playlistGenre: 'pop',
            score: 0.91,
            explore: false,
          ),
          Recommendation(
            trackId: 'track-2',
            trackName: 'New Genre Song',
            trackArtist: 'Artist Two',
            playlistGenre: 'edm',
            score: 0.42,
            explore: true,
          ),
        ],
      ),
    );
    final container = await pumpApp(tester, db: db, api: api, clock: () => now);

    expect(find.text('Recommended for you now'), findsOneWidget);
    expect(find.text('Morning'), findsOneWidget);
    expect(find.text('Morning Song'), findsOneWidget);
    expect(find.text('New Genre Song'), findsOneWidget);
    expect(find.text('Explore'), findsOneWidget);
    expect(find.text('0.91'), findsOneWidget);
    expect(find.text('0.42'), findsOneWidget);
    expect(find.textContaining('Offline'), findsNothing);
    expect(api.callsFor('context'), hasLength(1));
    expect(api.callsFor('general'), hasLength(1));
    expect(api.lastNow, now);
    expect(api.lastGenres, ['pop']);
    expect(api.lastSessionId, isNotEmpty);

    final cached = await db.getCachedRecommendations();
    expect(cached, hasLength(2));
    expect(cached[0].trackId, 'track-1');
    expect(cached[0].position, 0);
    expect(cached[0].explore, isFalse);
    expect(cached[0].modelVersion, 'v0.6');
    expect(cached[0].fetchedAt, localIso8601(now));
    expect(cached[1].trackId, 'track-2');
    expect(cached[1].position, 1);
    expect(cached[1].explore, isTrue);
    expect(cached[1].score, 0.42);

    await disposeApp(tester, db, container);
  });

  testWidgets('offline mode shows the cached list with a banner', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.replaceCachedRecommendations(
      const [
        CachedRecommendationEntry(
          trackId: 'cached-1',
          trackName: 'Cached Song',
          trackArtist: 'Cached Artist',
          playlistGenre: 'rock',
          score: 0.77,
          explore: true,
        ),
      ],
      fetchedAt: '2026-12-17T07:00:00+03:00',
      modelVersion: 'v0.6',
    );
    final api = _FakeRecommenderApi(
      error: const ApiException('Cannot reach backend'),
    );
    final container = await pumpApp(
      tester,
      db: db,
      api: api,
      clock: () => DateTime(2026, 12, 17, 8, 30),
    );

    expect(find.textContaining('Offline'), findsOneWidget);
    expect(
      find.textContaining('showing cached recommendations'),
      findsOneWidget,
    );
    expect(find.text('Cached Song'), findsOneWidget);
    expect(find.text('Explore'), findsOneWidget);
    expect(api.callsFor('context'), hasLength(1));
    expect(api.callsFor('general'), hasLength(1));
    expect(find.text('General picks'), findsNothing);

    final cached = await db.getCachedRecommendations();
    expect(cached, hasLength(1));
    expect(cached.single.trackId, 'cached-1');

    await disposeApp(tester, db, container);
  });

  testWidgets('pull to refresh requests recommendations again', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final api = _FakeRecommenderApi(
      response: const RecommendResponse(
        modelVersion: 'v0.6',
        recommendations: [
          Recommendation(
            trackId: 'track-1',
            trackName: 'First Track',
            trackArtist: 'Artist',
            playlistGenre: 'pop',
            score: 0.9,
            explore: false,
          ),
        ],
      ),
    );
    final container = await pumpApp(
      tester,
      db: db,
      api: api,
      clock: () => DateTime(2026, 12, 17, 14, 0),
    );
    expect(find.text('Afternoon'), findsOneWidget);
    expect(find.text('First Track'), findsOneWidget);

    api.response = const RecommendResponse(
      modelVersion: 'v0.6',
      recommendations: [
        Recommendation(
          trackId: 'track-2',
          trackName: 'Refreshed Track',
          trackArtist: 'Artist',
          playlistGenre: 'rock',
          score: 0.8,
          explore: false,
        ),
      ],
    );
    await tester.fling(
      find.text('Recommended for you now'),
      const Offset(0, 300),
      1000,
    );
    await tester.pumpAndSettle();

    expect(api.recommendCalls, greaterThanOrEqualTo(4));
    final contextCalls = api.callsFor('context');
    final generalCalls = api.callsFor('general');
    expect(contextCalls.length, greaterThanOrEqualTo(2));
    expect(generalCalls.length, greaterThanOrEqualTo(2));
    expect(contextCalls.last.seed, isNotNull);
    expect(contextCalls.last.seed, isNot(contextCalls.first.seed));
    expect(generalCalls.last.seed, isNot(generalCalls.first.seed));
    expect(find.text('Refreshed Track'), findsOneWidget);
    expect(find.text('First Track'), findsNothing);

    await disposeApp(tester, db, container);
  });

  testWidgets('home shows a deduplicated general picks section', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final api = _FakeRecommenderApi(
      response: const RecommendResponse(
        modelVersion: 'v0.6',
        recommendations: [
          Recommendation(
            trackId: 'track-1',
            trackName: 'Context Song',
            trackArtist: 'Artist One',
            playlistGenre: 'pop',
            score: 0.91,
            explore: false,
          ),
        ],
      ),
      generalResponse: const RecommendResponse(
        modelVersion: 'v0.6',
        recommendations: [
          Recommendation(
            trackId: 'track-1',
            trackName: 'Context Song',
            trackArtist: 'Artist One',
            playlistGenre: 'pop',
            score: 0.91,
            explore: false,
          ),
          Recommendation(
            trackId: 'track-3',
            trackName: 'General Song',
            trackArtist: 'Artist Three',
            playlistGenre: 'rock',
            score: 0.73,
            explore: false,
          ),
        ],
      ),
    );
    final container = await pumpApp(
      tester,
      db: db,
      api: api,
      clock: () => DateTime(2026, 12, 17, 8, 30),
    );

    expect(find.text('General picks'), findsOneWidget);
    expect(
      find.text('Taste picks not tied to the time of day.'),
      findsOneWidget,
    );
    await tester.scrollUntilVisible(
      find.text('General Song'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('General Song'), findsOneWidget);
    expect(find.text('Context Song'), findsOneWidget);

    final generalCalls = api.callsFor('general');
    expect(generalCalls, hasLength(1));
    expect(generalCalls.single.seed, isNotNull);
    expect(generalCalls.single.seed, inInclusiveRange(1, maxRecommendSeed));
    expect(
      generalCalls.single.seed,
      isNot(api.callsFor('context').single.seed),
    );

    await disposeApp(tester, db, container);
  });

  testWidgets('refresh rotates both context and general recommendations', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final api = _FakeRecommenderApi(
      response: const RecommendResponse(
        modelVersion: 'v0.6',
        recommendations: [
          Recommendation(
            trackId: 'context-1',
            trackName: 'Context First',
            trackArtist: 'Artist',
            playlistGenre: 'pop',
            score: 0.9,
            explore: false,
          ),
        ],
      ),
      generalResponse: const RecommendResponse(
        modelVersion: 'v0.6',
        recommendations: [
          Recommendation(
            trackId: 'general-1',
            trackName: 'General First',
            trackArtist: 'Artist',
            playlistGenre: 'rock',
            score: 0.7,
            explore: false,
          ),
        ],
      ),
    );
    final container = await pumpApp(
      tester,
      db: db,
      api: api,
      clock: () => DateTime(2026, 12, 17, 14, 0),
    );
    expect(find.text('Context First'), findsOneWidget);
    expect(find.text('General First'), findsNothing);

    api.response = const RecommendResponse(
      modelVersion: 'v0.6',
      recommendations: [
        Recommendation(
          trackId: 'context-2',
          trackName: 'Context Second',
          trackArtist: 'Artist',
          playlistGenre: 'pop',
          score: 0.85,
          explore: false,
        ),
      ],
    );
    api.generalResponse = const RecommendResponse(
      modelVersion: 'v0.6',
      recommendations: [
        Recommendation(
          trackId: 'general-2',
          trackName: 'General Second',
          trackArtist: 'Artist',
          playlistGenre: 'edm',
          score: 0.65,
          explore: false,
        ),
      ],
    );
    await tester.fling(
      find.text('Recommended for you now'),
      const Offset(0, 300),
      1000,
    );
    await tester.pumpAndSettle();

    expect(find.text('Context Second'), findsOneWidget);
    expect(find.text('Context First'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('General Second'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('General Second'), findsOneWidget);
    expect(find.text('General First'), findsNothing);
    final contextCalls = api.callsFor('context');
    final generalCalls = api.callsFor('general');
    expect(contextCalls.length, greaterThanOrEqualTo(2));
    expect(generalCalls.length, greaterThanOrEqualTo(2));
    expect(contextCalls.first.seed, isNot(contextCalls.last.seed));
    expect(generalCalls.first.seed, isNot(generalCalls.last.seed));

    await disposeApp(tester, db, container);
  });

  testWidgets('home previews three mix tracks and opens the full list', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final api = _FakeRecommenderApi(
      response: RecommendResponse(
        modelVersion: 'v0.6',
        recommendations: [
          for (var i = 1; i <= 5; i++)
            Recommendation(
              trackId: 'track-$i',
              trackName: 'Mix Track $i',
              trackArtist: 'Artist $i',
              playlistGenre: 'pop',
              score: 1.0 - i / 10,
              explore: false,
            ),
        ],
      ),
    );
    final container = await pumpApp(
      tester,
      db: db,
      api: api,
      clock: () => DateTime(2026, 12, 17, 8, 30),
    );

    expect(find.text('Your mix'), findsOneWidget);
    expect(find.text('Mix Track 1'), findsOneWidget);
    expect(find.text('Mix Track 2'), findsOneWidget);
    expect(find.text('Mix Track 3'), findsOneWidget);
    expect(find.text('Mix Track 4'), findsNothing);
    expect(find.text('Mix Track 5'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('See all 5 tracks'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('See all 5 tracks'));
    await tester.pumpAndSettle();
    expect(find.text('See all 5 tracks'), findsOneWidget);

    await tester.tap(find.text('See all 5 tracks'));
    await tester.pumpAndSettle();

    expect(find.text('All recommendations'), findsOneWidget);
    expect(find.text('Mix Track 1'), findsOneWidget);
    expect(find.text('Mix Track 2'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Mix Track 5'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Mix Track 4'), findsOneWidget);
    expect(find.text('Mix Track 5'), findsOneWidget);

    await tester.ensureVisible(find.text('Mix Track 4'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mix Track 4'));
    await tester.pumpAndSettle();
    expect(find.text('Now Playing'), findsOneWidget);

    await disposeApp(tester, db, container);
  });

  testWidgets('import demo user replaces local events and adopts tastes', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.insertListenEvent(
      ListenEventsCompanion.insert(
        eventId: 'old-event',
        userId: 'user-1',
        trackId: 'old-track',
        startedAt: '2026-12-17T10:00:00+03:00',
        listenedMs: 1000,
        durationMs: 100000,
        completionRatio: 0.01,
        action: 'skip',
        source: 'search',
        sessionId: 'old-session',
      ),
    );
    await db.replaceCachedRecommendations(
      const [
        CachedRecommendationEntry(
          trackId: 'old-rec',
          trackName: 'Old Recommendation',
          trackArtist: 'Artist',
          playlistGenre: 'pop',
          score: 0.5,
          explore: false,
        ),
      ],
      fetchedAt: '2026-12-17T09:00:00+03:00',
      modelVersion: 'v0.6',
    );
    final demoJson = jsonEncode({
      'users': [
        {
          'user_id': 'user_demo',
          'archetype': 'A',
          'favorite_genres': ['rock', 'pop'],
          'favorite_subgenres': ['album rock'],
          'events': [
            {
              'event_id': 'ev_demo_1',
              'user_id': 'user_demo',
              'track_id': 'track_demo',
              'started_at': '2026-09-01T07:04:00+03:00',
              'listened_ms': 5000,
              'duration_ms': 100000,
              'completion_ratio': 0.05,
              'action': 'skip',
              'source': 'library',
              'session_id': 'demo-session',
            },
          ],
        },
      ],
    });
    final api = _FakeRecommenderApi();
    final container = await pumpApp(
      tester,
      db: db,
      api: api,
      overrides: [
        demoUsersAssetProvider.overrideWith(
          (ref) async => parseDemoUsers(demoJson),
        ),
      ],
    );

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    final importButton = find.text('Import demo user');
    await tester.scrollUntilVisible(
      importButton,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(importButton);
    await tester.pumpAndSettle();
    expect(find.text('user_demo'), findsOneWidget);

    await tester.tap(find.text('user_demo'));
    await tester.pumpAndSettle();

    expect(find.text('Recommended for you now'), findsOneWidget);
    final settings = container.read(settingsProvider);
    expect(settings.userId, 'user_demo');
    expect(settings.favoriteGenres, ['rock', 'pop']);
    final persisted = await db.loadOrCreateSettings();
    expect(persisted.userId, 'user_demo');
    expect(persisted.favoriteGenres, ['rock', 'pop']);

    final events = await db.getListenEvents();
    expect(events, hasLength(1));
    expect(events.single.eventId, 'ev_demo_1');
    expect(events.single.userId, 'user_demo');
    expect(events.single.trackId, 'track_demo');
    expect(await db.getCachedRecommendations(), isEmpty);

    expect(api.lastEvents, isNotNull);
    expect(api.lastEvents!.single.eventId, 'ev_demo_1');
    expect(api.lastGenres, ['rock', 'pop']);

    await disposeApp(tester, db, container);
  });
}
