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
import 'package:music_recommender/main.dart';
import 'package:music_recommender/player.dart';
import 'package:music_recommender/preview.dart';
import 'package:music_recommender/screens/home_screen.dart';
import 'package:music_recommender/screens/settings_screen.dart';

import 'fake_audio_backend.dart';
import 'fake_preview_resolver.dart';

const AppSettings testSettings = AppSettings(
  favoriteGenres: ['pop'],
  backendUrl: 'http://fake',
  userId: 'user-1',
);

class _FakeRecommenderApi extends ApiClient {
  _FakeRecommenderApi({this.response, this.error, this.getTrackError})
    : super(baseUrl: 'http://fake');

  RecommendResponse? response;
  ApiException? error;
  ApiException? getTrackError;
  int recommendCalls = 0;
  DateTime? lastNow;
  String? lastSessionId;
  List<ListenEvent>? lastEvents;
  List<String>? lastGenres;

  @override
  Future<RecommendResponse> recommend({
    required DateTime now,
    required String sessionId,
    required List<ListenEvent> events,
    required List<String> favoriteGenres,
    int limit = 20,
    int? seed,
  }) async {
    recommendCalls++;
    lastNow = now;
    lastSessionId = sessionId;
    lastEvents = events;
    lastGenres = favoriteGenres;
    final failure = error;
    if (failure != null) {
      throw failure;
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
    expect(api.recommendCalls, 1);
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
    expect(api.recommendCalls, 1);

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

    expect(api.recommendCalls, greaterThanOrEqualTo(2));
    expect(find.text('Refreshed Track'), findsOneWidget);
    expect(find.text('First Track'), findsNothing);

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
