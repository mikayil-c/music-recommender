import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:music_recommender/api.dart';
import 'package:music_recommender/db.dart';
import 'package:music_recommender/external_search.dart';
import 'package:music_recommender/main.dart';
import 'package:music_recommender/player.dart';
import 'package:music_recommender/preview.dart';

import 'fake_audio_backend.dart';
import 'fake_external_search.dart';
import 'fake_preview_resolver.dart';

const Track sampleTrack = Track(
  trackId: 'track-1',
  trackName: 'Test Song',
  trackArtist: 'Test Artist',
  playlistGenre: 'pop',
  durationMs: 10000,
);

class _FakeApiClient extends ApiClient {
  _FakeApiClient(this.catalog) : super(baseUrl: 'http://fake');

  final List<Track> catalog;
  SimilarExternalResponse? similarResponse;
  ApiException? similarError;
  Completer<SimilarExternalResponse>? similarCompleter;
  int similarCalls = 0;
  Map<String, dynamic>? lastSimilarPayload;
  Completer<Track>? getTrackCompleter;
  int getTrackCalls = 0;
  final List<String> getTrackRequestedIds = [];

  @override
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
    similarCalls++;
    lastSimilarPayload = {
      'title': title,
      'artist': artist,
      'primary_genre': primaryGenre,
      'preview_url': previewUrl,
      'session_id': sessionId,
      'favorite_genres': favoriteGenres,
      'mode': mode,
    };
    final completer = similarCompleter;
    if (completer != null) {
      return completer.future;
    }
    final failure = similarError;
    if (failure != null) {
      throw failure;
    }
    return similarResponse ??
        const SimilarExternalResponse(
          modelVersion: 'v1.0',
          mode: 'audio',
          recommendations: <Recommendation>[],
        );
  }

  @override
  Future<List<Track>> searchTracks(String query, {int limit = 20}) async {
    final needle = query.toLowerCase();
    return catalog
        .where(
          (track) =>
              track.trackName.toLowerCase().contains(needle) ||
              track.trackArtist.toLowerCase().contains(needle),
        )
        .take(limit)
        .toList();
  }

  @override
  Future<Track> getTrack(String trackId) async {
    getTrackCalls++;
    getTrackRequestedIds.add(trackId);
    final completer = getTrackCompleter;
    if (completer != null) {
      return completer.future;
    }
    return catalog.firstWhere(
      (track) => track.trackId == trackId,
      orElse: () => throw const ApiException('Track not found'),
    );
  }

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
    return const RecommendResponse(
      modelVersion: 'v0.6',
      recommendations: <Recommendation>[],
    );
  }
}

const AppSettings onboardedSettings = AppSettings(
  favoriteGenres: ['pop'],
  backendUrl: 'http://fake',
  userId: 'user-1',
);

Future<void> _insertHistoryEvent(
  AppDatabase db, {
  required String trackId,
  String eventId = 'history-event-1',
}) {
  return db.insertListenEvent(
    ListenEventsCompanion.insert(
      eventId: eventId,
      userId: 'user-1',
      trackId: trackId,
      startedAt: '2026-12-23T10:00:00Z',
      listenedMs: 3000,
      durationMs: 30000,
      completionRatio: 0.1,
      action: 'skip',
      source: 'library',
      sessionId: 'ses-1',
    ),
  );
}

Future<ProviderContainer> pumpMusicApp(
  WidgetTester tester, {
  required AppDatabase db,
  required AppSettings settings,
  List<Track> catalog = const [],
  FakeAudioBackend? backend,
  FakePreviewResolver? resolver,
  FakeExternalSearchService? externalSearch,
  SimilarExternalResponse? similarResponse,
  ApiException? similarError,
  Completer<SimilarExternalResponse>? similarCompleter,
  Completer<Track>? getTrackCompleter,
}) async {
  final api = _FakeApiClient(catalog)
    ..similarResponse = similarResponse
    ..similarError = similarError
    ..similarCompleter = similarCompleter
    ..getTrackCompleter = getTrackCompleter;
  final container = ProviderContainer(
    overrides: [
      databaseProvider.overrideWithValue(db),
      initialSettingsProvider.overrideWithValue(settings),
      apiClientProvider.overrideWithValue(api),
      audioBackendProvider.overrideWithValue(backend ?? FakeAudioBackend()),
      previewResolverProvider.overrideWithValue(
        resolver ?? FakePreviewResolver(),
      ),
      externalSearchProvider.overrideWithValue(
        externalSearch ?? FakeExternalSearchService(),
      ),
    ],
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(container: container, child: const MusicApp()),
  );
  await tester.pumpAndSettle();
  return container;
}

void main() {
  testWidgets('onboarding saves favorite genres', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = await pumpMusicApp(
      tester,
      db: db,
      settings: const AppSettings(
        favoriteGenres: [],
        backendUrl: 'http://fake',
        userId: 'user-1',
      ),
    );

    expect(find.text('Favorite genres'), findsOneWidget);
    final disabled = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Continue'),
    );
    expect(disabled.onPressed, isNull);

    await tester.tap(find.text('Pop'));
    await tester.pump();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(find.text('Recommended for you now'), findsOneWidget);
    final saved = await db.loadOrCreateSettings();
    expect(saved.favoriteGenres, ['pop']);
    expect(saved.userId, 'user-1');

    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await db.close();
  });

  testWidgets('search calls the backend and starts real preview playback', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final backend = FakeAudioBackend();
    final resolver = FakePreviewResolver();
    final container = await pumpMusicApp(
      tester,
      db: db,
      settings: onboardedSettings,
      catalog: [sampleTrack],
      backend: backend,
      resolver: resolver,
    );

    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'test');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Test Song'), findsOneWidget);

    await tester.tap(find.text('Test Song'));
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('Now Playing'), findsOneWidget);
    expect(find.text('Test Song'), findsWidgets);
    expect(find.text('30-second preview'), findsOneWidget);
    expect(find.text('More like this'), findsNothing);
    expect(container.read(playerProvider).status, PlaybackStatus.playing);
    expect(container.read(playerProvider).durationMs, 30000);
    expect(resolver.requestedTrackIds, ['track-1']);
    expect(backend.loadedUrls, ['https://example.test/preview.m4a']);

    backend.emitPosition(const Duration(milliseconds: 3000));
    await tester.pump();
    expect(container.read(playerProvider).positionMs, 3000);
    expect(find.text('0:03'), findsOneWidget);

    final progress = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(progress.value, closeTo(0.1, 1e-9));

    await tester.tap(find.text('Skip'));
    await tester.pump();
    await tester.pumpAndSettle();
    expect(container.read(playerProvider).status, PlaybackStatus.skipped);
    final events = await db.getListenEvents();
    expect(events, hasLength(1));
    expect(events.single.trackId, 'track-1');
    expect(events.single.action, 'skip');
    expect(events.single.listenedMs, 3000);
    expect(events.single.durationMs, 30000);
    expect(events.single.source, 'search');

    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await backend.dispose();
    await db.close();
  });

  testWidgets(
    'searches and plays an external preview without recommendations',
    (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final backend = FakeAudioBackend();
      final resolver = FakePreviewResolver();
      final externalSearch = FakeExternalSearchService(
        results: const [
          Track(
            trackId: 'itunes:1',
            trackName: 'Aşkın Sen Koy',
            trackArtist: 'Müslüm Gürses',
            playlistGenre: 'iTunes',
            durationMs: 240000,
            isExternal: true,
            previewUrl: 'https://audio.example/askin.m4a',
            artworkUrl100: 'https://art.example/askin.jpg',
            primaryGenre: 'Rock',
          ),
        ],
      );
      final container = await pumpMusicApp(
        tester,
        db: db,
        settings: onboardedSettings,
        catalog: const [],
        backend: backend,
        resolver: resolver,
        externalSearch: externalSearch,
      );

      await tester.tap(find.text('Search'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Müslüm Gürses');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(externalSearch.queries, ['Müslüm Gürses']);
      expect(find.text('Outside catalog'), findsOneWidget);
      expect(find.text('Aşkın Sen Koy'), findsOneWidget);
      expect(find.text('Preview'), findsOneWidget);

      await tester.tap(find.text('Aşkın Sen Koy'));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('Now Playing'), findsOneWidget);
      expect(
        find.textContaining('not used for recommendations'),
        findsOneWidget,
      );
      expect(find.text('More like this'), findsOneWidget);
      expect(find.text('Like'), findsNothing);
      expect(find.text('Skip'), findsNothing);
      expect(find.text('Dislike'), findsNothing);
      expect(container.read(playerProvider).status, PlaybackStatus.playing);
      expect(container.read(playerProvider).track?.isExternal, isTrue);
      expect(backend.loadedUrls, ['https://audio.example/askin.m4a']);
      expect(resolver.requestedTrackIds, isEmpty);

      backend.emitPosition(const Duration(milliseconds: 5000));
      await tester.pump();
      expect(container.read(playerProvider).positionMs, 5000);

      await tester.ensureVisible(find.text('Replay'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Replay'));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(backend.loadCount, 2);
      expect(container.read(playerProvider).status, PlaybackStatus.playing);

      backend.emitCompleted();
      await tester.pump();
      expect(container.read(playerProvider).status, PlaybackStatus.completed);
      expect(await db.getListenEvents(), isEmpty);
      expect(await db.select(db.likedTracks).get(), isEmpty);

      await tester.pumpWidget(const SizedBox());
      container.dispose();
      await backend.dispose();
      await db.close();
    },
  );

  testWidgets('external results matching the catalog are still shown', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final backend = FakeAudioBackend();
    final externalSearch = FakeExternalSearchService(
      results: const [
        Track(
          trackId: 'itunes:99',
          trackName: 'Test Song',
          trackArtist: 'Test Artist',
          playlistGenre: 'iTunes',
          durationMs: 180000,
          isExternal: true,
          previewUrl: 'https://audio.example/duplicate.m4a',
        ),
      ],
    );
    final container = await pumpMusicApp(
      tester,
      db: db,
      settings: onboardedSettings,
      catalog: [sampleTrack],
      backend: backend,
      externalSearch: externalSearch,
    );

    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'test');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.text('In catalog'), findsOneWidget);
    expect(find.text('Outside catalog'), findsOneWidget);
    expect(find.text('Test Song'), findsNWidgets(2));
    expect(find.text('Preview'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await backend.dispose();
    await db.close();
  });

  testWidgets('now playing pause button pauses audio without an event', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final backend = FakeAudioBackend();
    final container = await pumpMusicApp(
      tester,
      db: db,
      settings: onboardedSettings,
      catalog: [sampleTrack],
      backend: backend,
    );

    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'test');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Test Song'));
    await tester.pump();
    await tester.pumpAndSettle();

    backend.emitPosition(const Duration(milliseconds: 5000));
    await tester.pump();
    await tester.tap(find.text('Pause'));
    await tester.pump();
    await tester.pumpAndSettle();

    expect(container.read(playerProvider).status, PlaybackStatus.paused);
    expect(backend.pauseCount, 1);
    expect(await db.getListenEvents(), isEmpty);
    expect(find.text('Play'), findsOneWidget);

    await tester.tap(find.text('Play'));
    await tester.pump();
    await tester.pumpAndSettle();
    expect(container.read(playerProvider).status, PlaybackStatus.playing);

    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await backend.dispose();
    await db.close();
  });

  testWidgets('unmatched preview shows error and writes no event', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final backend = FakeAudioBackend();
    final resolver = FakePreviewResolver()..failure = const PreviewNotFound();
    final container = await pumpMusicApp(
      tester,
      db: db,
      settings: onboardedSettings,
      catalog: [sampleTrack],
      backend: backend,
      resolver: resolver,
    );

    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'test');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Test Song'));
    await tester.pump();
    await tester.pumpAndSettle();

    expect(find.text('Now Playing'), findsOneWidget);
    expect(find.text('Preview not available for this track'), findsOneWidget);
    expect(container.read(playerProvider).status, PlaybackStatus.error);
    expect(await db.getListenEvents(), isEmpty);
    expect(backend.loadCount, 0);

    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await backend.dispose();
    await db.close();
  });

  testWidgets('history rows show track name for known ids', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final backend = FakeAudioBackend();
    await _insertHistoryEvent(db, trackId: sampleTrack.trackId);
    final container = await pumpMusicApp(
      tester,
      db: db,
      settings: onboardedSettings,
      catalog: [sampleTrack],
      backend: backend,
    );

    await tester.tap(find.text('Library'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();

    final api = container.read(apiClientProvider) as _FakeApiClient;
    expect(api.getTrackCalls, 1);
    expect(api.getTrackRequestedIds, ['track-1']);
    expect(find.text('Test Song'), findsOneWidget);
    expect(find.textContaining('Test Artist'), findsOneWidget);
    expect(find.text('Unknown track'), findsNothing);
    expect(find.text('track-1'), findsNothing);

    await tester.tap(find.text('Liked'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    expect(api.getTrackCalls, 1);

    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await backend.dispose();
    await tester.pump(const Duration(milliseconds: 1));
    await db.close();
  });

  testWidgets('history rows show a loading placeholder while lookup runs', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final backend = FakeAudioBackend();
    await _insertHistoryEvent(db, trackId: sampleTrack.trackId);
    final completer = Completer<Track>();
    final container = await pumpMusicApp(
      tester,
      db: db,
      settings: onboardedSettings,
      catalog: [sampleTrack],
      backend: backend,
      getTrackCompleter: completer,
    );

    await tester.tap(find.text('Library'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();

    final api = container.read(apiClientProvider) as _FakeApiClient;
    expect(api.getTrackCalls, 1);
    expect(find.text('Loading track...'), findsOneWidget);
    expect(find.text('track-1'), findsNothing);
    expect(find.text('Unknown track'), findsNothing);
    expect(find.text('Test Song'), findsNothing);

    completer.complete(sampleTrack);
    await tester.pumpAndSettle();
    expect(find.text('Test Song'), findsOneWidget);
    expect(find.text('Loading track...'), findsNothing);
    expect(api.getTrackCalls, 1);

    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await backend.dispose();
    await tester.pump(const Duration(milliseconds: 1));
    await db.close();
  });

  testWidgets('history rows fall back to Unknown track for unknown ids', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final backend = FakeAudioBackend();
    await _insertHistoryEvent(db, trackId: 'legacy-track-id');
    final container = await pumpMusicApp(
      tester,
      db: db,
      settings: onboardedSettings,
      catalog: [sampleTrack],
      backend: backend,
    );

    await tester.tap(find.text('Library'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();

    final api = container.read(apiClientProvider) as _FakeApiClient;
    expect(api.getTrackRequestedIds, ['legacy-track-id']);
    expect(find.text('Unknown track'), findsOneWidget);
    expect(find.text('legacy-track-id'), findsOneWidget);
    expect(find.textContaining('Skip'), findsOneWidget);
    expect(find.text('Loading track...'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await backend.dispose();
    await tester.pump(const Duration(milliseconds: 1));
    await db.close();
  });

  testWidgets('liked and skipped tracks persist in history after restart', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final backend = FakeAudioBackend();
    final container = await pumpMusicApp(
      tester,
      db: db,
      settings: onboardedSettings,
      catalog: [sampleTrack],
      backend: backend,
    );

    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'test');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Test Song'));
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('Now Playing'), findsOneWidget);

    backend.emitPosition(const Duration(milliseconds: 12000));
    await tester.pump();
    await tester.tap(find.text('Like'));
    await tester.pump();
    expect(container.read(playerProvider).liked, isTrue);

    await tester.tap(find.text('Skip'));
    await tester.pump();
    await tester.pumpAndSettle();

    final events = await db.getListenEvents();
    expect(events, hasLength(1));
    expect(events.single.action, 'like');
    expect(events.single.listenedMs, 12000);
    expect(events.single.durationMs, 30000);
    expect(events.single.completionRatio, closeTo(0.4, 0.02));
    final liked = await db.select(db.likedTracks).get();
    expect(liked, hasLength(1));
    expect(liked.single.trackName, 'Test Song');

    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await backend.dispose();

    final restartedBackend = FakeAudioBackend();
    final restarted = await pumpMusicApp(
      tester,
      db: db,
      settings: onboardedSettings,
      catalog: [sampleTrack],
      backend: restartedBackend,
    );

    await tester.tap(find.text('Library'));
    await tester.pumpAndSettle();
    expect(find.text('Test Song'), findsOneWidget);

    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    expect(find.text('Test Song'), findsOneWidget);
    final percent = (events.single.completionRatio * 100).round();
    expect(find.textContaining('Like • $percent% listened'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    restarted.dispose();
    await restartedBackend.dispose();
    await tester.pump(const Duration(milliseconds: 1));
    await db.close();
  });

  testWidgets('app pause saves a partial-listen event', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final backend = FakeAudioBackend();
    final container = await pumpMusicApp(
      tester,
      db: db,
      settings: onboardedSettings,
      catalog: [sampleTrack],
      backend: backend,
    );

    await container
        .read(playerProvider.notifier)
        .play(sampleTrack, source: 'library');
    await tester.pump();
    expect(container.read(playerProvider).status, PlaybackStatus.playing);
    backend.emitPosition(const Duration(seconds: 3));
    await tester.pump();

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    await tester.pumpAndSettle();

    final events = await db.getListenEvents();
    expect(events, hasLength(1));
    expect(events.single.action, 'skip');
    expect(events.single.source, 'library');
    expect(events.single.listenedMs, 3000);
    expect(events.single.durationMs, 30000);
    expect(events.single.completionRatio, closeTo(0.1, 0.01));
    expect(container.read(playerProvider).status, PlaybackStatus.interrupted);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(await db.getListenEvents(), hasLength(1));
    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await backend.dispose();
    await db.close();
  });

  testWidgets('clear all data deletes local rows and returns to onboarding', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final backend = FakeAudioBackend();
    final container = await pumpMusicApp(
      tester,
      db: db,
      settings: onboardedSettings,
      catalog: [sampleTrack],
      backend: backend,
    );

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Clear all data'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear all data'));
    await tester.pumpAndSettle();
    expect(find.text('Clear all data?'), findsOneWidget);

    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();

    expect(find.text('Favorite genres'), findsOneWidget);
    expect(await db.select(db.listenEvents).get(), isEmpty);
    expect(await db.select(db.likedTracks).get(), isEmpty);
    expect(await db.select(db.settings).get(), isEmpty);
    expect(container.read(settingsProvider).onboarded, isFalse);

    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await backend.dispose();
    await db.close();
  });

  testWidgets(
    'more like this shows loading, deduplicates results and plays a catalog track',
    (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final backend = FakeAudioBackend();
      final resolver = FakePreviewResolver();
      const similarTrack = Track(
        trackId: 'track-2',
        trackName: 'Similar Song',
        trackArtist: 'Artist Two',
        playlistGenre: 'rock',
        durationMs: 120000,
      );
      final externalSearch = FakeExternalSearchService(
        results: const [
          Track(
            trackId: 'itunes:5',
            trackName: 'External Song',
            trackArtist: 'External Artist',
            playlistGenre: 'iTunes',
            durationMs: 200000,
            isExternal: true,
            previewUrl: 'https://audio.example/external.m4a',
            primaryGenre: 'Rock',
          ),
        ],
      );
      final completer = Completer<SimilarExternalResponse>();
      final container = await pumpMusicApp(
        tester,
        db: db,
        settings: onboardedSettings,
        catalog: [sampleTrack, similarTrack],
        backend: backend,
        resolver: resolver,
        externalSearch: externalSearch,
        similarCompleter: completer,
      );
      final api = container.read(apiClientProvider) as _FakeApiClient;

      await tester.tap(find.text('Search'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'External');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      await tester.tap(find.text('External Song'));
      await tester.pump();
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('More like this'));
      await tester.tap(find.text('More like this'));
      await tester.pump();

      expect(api.similarCalls, 1);
      expect(api.lastSimilarPayload?['title'], 'External Song');
      expect(api.lastSimilarPayload?['artist'], 'External Artist');
      expect(api.lastSimilarPayload?['primary_genre'], 'Rock');
      expect(
        api.lastSimilarPayload?['preview_url'],
        'https://audio.example/external.m4a',
      );
      final loadingButton = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'More like this'),
      );
      expect(loadingButton.onPressed, isNull);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.tap(find.text('More like this'), warnIfMissed: false);
      await tester.pump();
      expect(api.similarCalls, 1);

      completer.complete(
        const SimilarExternalResponse(
          modelVersion: 'v1.0',
          mode: 'audio',
          recommendations: [
            Recommendation(
              trackId: 'track-2',
              trackName: 'Similar Song',
              trackArtist: 'Artist Two',
              playlistGenre: 'rock',
              score: 0.9,
              explore: false,
            ),
            Recommendation(
              trackId: 'track-2',
              trackName: 'Similar Song',
              trackArtist: 'Artist Two',
              playlistGenre: 'rock',
              score: 0.8,
              explore: false,
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Similar Song'), findsOneWidget);
      expect(find.text('Approximate result (genre only)'), findsNothing);
      expect(await db.getListenEvents(), isEmpty);

      await tester.ensureVisible(find.text('Similar Song'));
      await tester.tap(find.text('Similar Song'));
      await tester.pumpAndSettle();

      final state = container.read(playerProvider);
      expect(state.track?.trackId, 'track-2');
      expect(state.track?.isExternal, isFalse);
      expect(state.status, PlaybackStatus.playing);
      expect(resolver.requestedTrackIds, ['track-2']);
      backend.emitPosition(const Duration(milliseconds: 3000));
      await tester.pump();
      await tester.ensureVisible(find.text('Skip'));
      await tester.tap(find.text('Skip'));
      await tester.pumpAndSettle();

      final events = await db.getListenEvents();
      expect(events, hasLength(1));
      expect(events.single.trackId, 'track-2');
      expect(events.single.action, 'skip');
      expect(events.single.source, 'recommendation');
      expect(events.single.listenedMs, 3000);

      await tester.pumpWidget(const SizedBox());
      container.dispose();
      await backend.dispose();
      await db.close();
    },
  );

  testWidgets(
    'more like this shows an error, retries and shows genre-only hint',
    (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final backend = FakeAudioBackend();
      final externalSearch = FakeExternalSearchService(
        results: const [
          Track(
            trackId: 'itunes:9',
            trackName: 'Fallback Song',
            trackArtist: 'Fallback Artist',
            playlistGenre: 'iTunes',
            durationMs: 200000,
            isExternal: true,
            previewUrl: 'https://audio.example/fallback.m4a',
            primaryGenre: 'Rock',
          ),
        ],
      );
      final container = await pumpMusicApp(
        tester,
        db: db,
        settings: onboardedSettings,
        catalog: [sampleTrack],
        backend: backend,
        externalSearch: externalSearch,
        similarError: const ApiException(
          'Backend rejected the request (HTTP 422)',
        ),
      );
      final api = container.read(apiClientProvider) as _FakeApiClient;

      await tester.tap(find.text('Search'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Fallback');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fallback Song'));
      await tester.pump();
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('More like this'));
      await tester.tap(find.text('More like this'));
      await tester.pumpAndSettle();
      expect(
        find.text('Backend rejected the request (HTTP 422)'),
        findsOneWidget,
      );
      expect(find.text('Retry'), findsOneWidget);
      expect(api.similarCalls, 1);

      api.similarError = null;
      api.similarResponse = const SimilarExternalResponse(
        modelVersion: 'v1.0',
        mode: 'genre_only',
        recommendations: [
          Recommendation(
            trackId: 'track-1',
            trackName: 'Test Song',
            trackArtist: 'Test Artist',
            playlistGenre: 'pop',
            score: 0.7,
            explore: false,
          ),
        ],
      );
      await tester.ensureVisible(find.text('Retry'));
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();

      expect(api.similarCalls, 2);
      expect(find.text('Approximate result (genre only)'), findsOneWidget);
      expect(find.text('Test Song'), findsOneWidget);
      expect(await db.getListenEvents(), isEmpty);

      await tester.pumpWidget(const SizedBox());
      container.dispose();
      await backend.dispose();
      await db.close();
    },
  );
}
