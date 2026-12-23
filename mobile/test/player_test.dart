import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_recommender/api.dart';
import 'package:music_recommender/db.dart';
import 'package:music_recommender/external_search.dart';
import 'package:music_recommender/player.dart';
import 'package:music_recommender/preview.dart';

import 'fake_audio_backend.dart';
import 'fake_external_search.dart';
import 'fake_preview_resolver.dart';

const Track testTrack = Track(
  trackId: 'track-1',
  trackName: 'Test Song',
  trackArtist: 'Test Artist',
  playlistGenre: 'pop',
  durationMs: 100000,
);

class _PlayerHarness {
  _PlayerHarness() : db = AppDatabase.forTesting(NativeDatabase.memory()) {
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        initialSettingsProvider.overrideWithValue(
          const AppSettings(
            favoriteGenres: ['pop'],
            backendUrl: 'http://127.0.0.1:8000',
            userId: 'test-user',
          ),
        ),
        clockProvider.overrideWithValue(() => now),
        audioBackendProvider.overrideWithValue(backend),
        previewResolverProvider.overrideWithValue(resolver),
        externalSearchProvider.overrideWithValue(externalSearch),
      ],
    );
  }

  final AppDatabase db;
  final FakeAudioBackend backend = FakeAudioBackend();
  final FakePreviewResolver resolver = FakePreviewResolver();
  final FakeExternalSearchService externalSearch = FakeExternalSearchService();
  late final ProviderContainer container;
  DateTime now = DateTime(2026, 12, 17, 10, 0, 0);

  PlayerController get player => container.read(playerProvider.notifier);
  PlayerState get state => container.read(playerProvider);

  Future<List<ListenEvent>> waitForEvents(int count) async {
    for (var attempt = 0; attempt < 400; attempt++) {
      final events = await db.getListenEvents();
      if (events.length >= count) {
        return events;
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    throw TestFailure('Timed out waiting for $count listening events');
  }

  Future<void> dispose() async {
    container.dispose();
    await backend.dispose();
    await db.close();
  }
}

void main() {
  late _PlayerHarness harness;

  setUp(() {
    harness = _PlayerHarness();
  });

  tearDown(() async {
    await harness.dispose();
  });

  test('natural completion records a play event with full ratio', () async {
    await harness.player.play(testTrack, source: 'search');
    expect(harness.state.status, PlaybackStatus.playing);
    expect(harness.state.durationMs, 30000);
    expect(harness.backend.loadedUrls, ['https://example.test/preview.m4a']);

    harness.backend.emitPosition(const Duration(milliseconds: 29000));
    expect(harness.state.positionMs, 29000);
    harness.backend.emitCompleted();

    final events = await harness.waitForEvents(1);
    final event = events.single;
    expect(event.eventId, isNotEmpty);
    expect(event.userId, 'test-user');
    expect(event.trackId, 'track-1');
    expect(event.listenedMs, 30000);
    expect(event.durationMs, 30000);
    expect(event.completionRatio, closeTo(1.0, 1e-9));
    expect(event.action, 'play');
    expect(event.source, 'search');
    expect(event.sessionId, isNotEmpty);
    expect(RegExp(r'[+-]\d{2}:\d{2}$').hasMatch(event.startedAt), isTrue);
    expect(DateTime.tryParse(event.startedAt), isNotNull);
    expect(harness.state.status, PlaybackStatus.completed);
    expect(harness.state.eventRecorded, isTrue);
    expect(harness.state.progress, closeTo(1.0, 1e-9));
  });

  test('duration_ms uses preview duration and falls back to 30000', () async {
    harness.backend.reportedDuration = null;
    await harness.player.play(testTrack);
    expect(harness.state.durationMs, 30000);

    harness.backend.emitPosition(const Duration(milliseconds: 3000));
    await harness.player.skip();

    var event = (await harness.db.getListenEvents()).single;
    expect(event.durationMs, 30000);
    expect(event.listenedMs, 3000);
    expect(event.completionRatio, closeTo(0.1, 1e-9));

    harness.backend.reportedDuration = const Duration(milliseconds: 29500);
    await harness.player.play(testTrack);
    expect(harness.state.durationMs, 29500);
    harness.backend.emitPosition(const Duration(milliseconds: 10000));
    await harness.player.skip();

    final events = await harness.db.getListenEvents();
    expect(events, hasLength(2));
    event = events.firstWhere((item) => item.listenedMs == 10000);
    expect(event.durationMs, 29500);
    expect(event.completionRatio, closeTo(10000 / 29500, 1e-9));
  });

  test('early skip records listened time and completion ratio', () async {
    await harness.player.play(testTrack);
    harness.backend.emitPosition(const Duration(milliseconds: 2500));
    await harness.player.skip();

    final event = (await harness.db.getListenEvents()).single;
    expect(event.action, 'skip');
    expect(event.listenedMs, 2500);
    expect(event.durationMs, 30000);
    expect(event.completionRatio, closeTo(2500 / 30000, 1e-9));
    expect(harness.state.status, PlaybackStatus.skipped);
    expect(harness.state.progress, closeTo(2500 / 30000, 1e-9));
  });

  test(
    'late skip still reports ratio above the completion threshold',
    () async {
      await harness.player.play(testTrack);
      harness.backend.emitPosition(const Duration(milliseconds: 27000));
      await harness.player.skip();

      final event = (await harness.db.getListenEvents()).single;
      expect(event.action, 'skip');
      expect(event.listenedMs, 27000);
      expect(event.durationMs, 30000);
      expect(event.completionRatio, closeTo(0.9, 1e-9));
    },
  );

  test(
    'like adds to liked tracks and records a like event on completion',
    () async {
      await harness.player.play(testTrack);
      harness.backend.emitPosition(const Duration(milliseconds: 10000));
      await harness.player.toggleLike();

      expect(harness.state.liked, isTrue);
      expect(harness.state.pendingAction, 'like');
      expect(await harness.db.isTrackLiked('track-1'), isTrue);

      harness.backend.emitCompleted();
      final events = await harness.waitForEvents(1);
      final event = events.single;
      expect(event.action, 'like');
      expect(event.listenedMs, 30000);
      expect(event.durationMs, 30000);
      expect(event.completionRatio, closeTo(1.0, 1e-9));

      final liked = await harness.db.select(harness.db.likedTracks).get();
      expect(liked.single.trackName, 'Test Song');
      expect(liked.single.trackArtist, 'Test Artist');
      expect(liked.single.playlistGenre, 'pop');
      expect(liked.single.durationMs, 100000);
    },
  );

  test('unliking removes the track and clears the pending like', () async {
    await harness.player.play(testTrack);
    await harness.player.toggleLike();
    expect(await harness.db.isTrackLiked('track-1'), isTrue);

    await harness.player.toggleLike();
    expect(await harness.db.isTrackLiked('track-1'), isFalse);
    expect(harness.state.pendingAction, isNull);

    harness.backend.emitPosition(const Duration(milliseconds: 2000));
    await harness.player.skip();
    final event = (await harness.db.getListenEvents()).single;
    expect(event.action, 'skip');
  });

  test('dislike removes liked track and records a dislike event', () async {
    await harness.player.play(testTrack);
    await harness.player.toggleLike();
    harness.backend.emitPosition(const Duration(milliseconds: 3000));
    await harness.player.dislike();

    expect(await harness.db.isTrackLiked('track-1'), isFalse);
    final event = (await harness.db.getListenEvents()).single;
    expect(event.action, 'dislike');
    expect(event.listenedMs, 3000);
    expect(event.durationMs, 30000);
    expect(event.completionRatio, closeTo(0.1, 1e-9));
    expect(harness.state.status, PlaybackStatus.disliked);
  });

  test('pause pauses audio without writing an event', () async {
    await harness.player.play(testTrack);
    final startedAt = harness.state.startedAt;
    harness.backend.emitPosition(const Duration(milliseconds: 5000));
    await harness.player.pause();

    expect(harness.state.status, PlaybackStatus.paused);
    expect(harness.backend.pauseCount, 1);
    expect(harness.state.startedAt, startedAt);
    expect(await harness.db.getListenEvents(), isEmpty);

    await harness.player.resume();
    expect(harness.state.status, PlaybackStatus.playing);
    expect(harness.state.startedAt, startedAt);
    harness.backend.emitPosition(const Duration(milliseconds: 6000));
    await harness.player.skip();

    final event = (await harness.db.getListenEvents()).single;
    expect(event.action, 'skip');
    expect(event.listenedMs, 6000);
    expect(event.completionRatio, closeTo(0.2, 1e-9));
  });

  test('replay records a second event and keeps the session', () async {
    await harness.player.play(testTrack);
    harness.backend.emitCompleted();
    await harness.waitForEvents(1);

    harness.now = harness.now.add(const Duration(seconds: 1));
    await harness.player.replay();
    expect(harness.state.status, PlaybackStatus.playing);
    expect(harness.state.pendingAction, 'replay');
    expect(harness.backend.loadCount, 2);
    harness.backend.emitPosition(const Duration(milliseconds: 28000));
    harness.backend.emitCompleted();

    final events = await harness.waitForEvents(2);
    expect(events, hasLength(2));
    final replay = events.firstWhere((event) => event.action == 'replay');
    final play = events.firstWhere((event) => event.action == 'play');
    expect(replay.trackId, 'track-1');
    expect(replay.listenedMs, 30000);
    expect(replay.completionRatio, closeTo(1.0, 1e-9));
    expect(replay.sessionId, play.sessionId);
  });

  test(
    'replay while playing finalizes the unfinished listen as skip',
    () async {
      await harness.player.play(testTrack);
      harness.backend.emitPosition(const Duration(milliseconds: 4000));
      harness.now = harness.now.add(const Duration(seconds: 1));
      await harness.player.replay();

      final events = await harness.db.getListenEvents();
      expect(events, hasLength(1));
      expect(events.single.action, 'skip');
      expect(events.single.listenedMs, 4000);
      expect(events.single.completionRatio, closeTo(4000 / 30000, 1e-9));
      expect(harness.state.pendingAction, 'replay');
      expect(harness.state.status, PlaybackStatus.playing);

      harness.backend.emitCompleted();
      final afterReplay = await harness.waitForEvents(2);
      expect(afterReplay.first.action, 'replay');
    },
  );

  test('app pause pauses audio and saves one partial-listen event', () async {
    await harness.player.play(testTrack);
    harness.backend.emitPosition(const Duration(milliseconds: 10000));
    await harness.player.savePartialOnPause();

    expect(harness.state.status, PlaybackStatus.interrupted);
    expect(harness.state.eventRecorded, isTrue);
    expect(harness.backend.pauseCount, 1);
    final event = (await harness.db.getListenEvents()).single;
    expect(event.action, 'skip');
    expect(event.listenedMs, 10000);
    expect(event.durationMs, 30000);
    expect(event.completionRatio, closeTo(1 / 3, 1e-9));

    await harness.player.savePartialOnPause();
    harness.backend.emitPosition(const Duration(milliseconds: 12000));
    harness.backend.emitCompleted();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(await harness.db.getListenEvents(), hasLength(1));
    expect(harness.state.positionMs, 10000);
  });

  test('app pause after like saves a like event', () async {
    await harness.player.play(testTrack);
    await harness.player.toggleLike();
    harness.backend.emitPosition(const Duration(milliseconds: 5000));
    await harness.player.savePartialOnPause();

    final event = (await harness.db.getListenEvents()).single;
    expect(event.action, 'like');
    expect(event.listenedMs, 5000);
    expect(event.completionRatio, closeTo(5000 / 30000, 1e-9));
  });

  test('app pause while manually paused still saves one event', () async {
    await harness.player.play(testTrack);
    harness.backend.emitPosition(const Duration(milliseconds: 5000));
    await harness.player.pause();
    expect(await harness.db.getListenEvents(), isEmpty);

    await harness.player.savePartialOnPause();
    final events = await harness.db.getListenEvents();
    expect(events, hasLength(1));
    expect(events.single.action, 'skip');
    expect(events.single.listenedMs, 5000);
    expect(harness.state.status, PlaybackStatus.interrupted);
  });

  test('starting another track finalizes the unfinished playback', () async {
    await harness.player.play(testTrack);
    harness.backend.emitPosition(const Duration(milliseconds: 4000));
    const secondTrack = Track(
      trackId: 'track-2',
      trackName: 'Second Song',
      trackArtist: 'Another Artist',
      playlistGenre: 'rock',
      durationMs: 60000,
    );
    await harness.player.play(secondTrack, source: 'library');

    final events = await harness.db.getListenEvents();
    expect(events, hasLength(1));
    expect(events.single.trackId, 'track-1');
    expect(events.single.action, 'skip');
    expect(events.single.completionRatio, closeTo(4000 / 30000, 1e-9));
    expect(harness.state.track?.trackId, 'track-2');
    expect(harness.state.source, 'library');
    expect(harness.state.status, PlaybackStatus.playing);
  });

  test('external track plays direct preview and records no events', () async {
    const externalTrack = Track(
      trackId: 'itunes:1',
      trackName: 'Aşkın Sen Koy',
      trackArtist: 'Müslüm Gürses',
      playlistGenre: 'iTunes',
      durationMs: 241000,
      isExternal: true,
      previewUrl: 'https://audio.example/external.m4a',
      artworkUrl100: 'https://art.example/external.jpg',
    );

    await harness.player.play(externalTrack, source: 'search');

    expect(harness.state.status, PlaybackStatus.playing);
    expect(harness.state.track?.isExternal, isTrue);
    expect(harness.state.canFinalize, isFalse);
    expect(
      harness.state.preview?.previewUrl,
      'https://audio.example/external.m4a',
    );
    expect(
      harness.state.preview?.artworkUrl100,
      'https://art.example/external.jpg',
    );
    expect(harness.backend.loadedUrls, ['https://audio.example/external.m4a']);
    expect(harness.resolver.requestedTrackIds, isEmpty);

    harness.backend.emitPosition(const Duration(milliseconds: 5000));
    expect(harness.state.positionMs, 5000);
    expect(harness.state.progress, closeTo(5000 / 30000, 1e-9));

    await harness.player.toggleLike();
    await harness.player.dislike();
    expect(harness.state.liked, isFalse);
    expect(await harness.db.getListenEvents(), isEmpty);
    expect(await harness.db.select(harness.db.likedTracks).get(), isEmpty);

    harness.backend.emitCompleted();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(harness.state.status, PlaybackStatus.completed);
    expect(harness.state.positionMs, 30000);
    expect(await harness.db.getListenEvents(), isEmpty);

    await harness.player.replay();
    expect(harness.state.status, PlaybackStatus.playing);
    expect(harness.state.pendingAction, 'replay');
    expect(harness.backend.loadCount, 2);
    harness.backend.emitCompleted();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(harness.state.status, PlaybackStatus.completed);
    expect(await harness.db.getListenEvents(), isEmpty);
  });

  test('external track without a preview URL shows an error', () async {
    const externalTrack = Track(
      trackId: 'itunes:2',
      trackName: 'No Preview',
      trackArtist: 'Artist',
      playlistGenre: 'iTunes',
      durationMs: 180000,
      isExternal: true,
    );

    await harness.player.play(externalTrack);

    expect(harness.state.status, PlaybackStatus.error);
    expect(harness.state.errorMessage, 'Preview not available for this track');
    expect(harness.backend.loadCount, 0);
    expect(harness.resolver.requestedTrackIds, isEmpty);
    expect(await harness.db.getListenEvents(), isEmpty);
  });

  test('app pause pauses external playback without an event', () async {
    const externalTrack = Track(
      trackId: 'itunes:3',
      trackName: 'Nilüfer',
      trackArtist: 'Müslüm Gürses',
      playlistGenre: 'iTunes',
      durationMs: 235000,
      isExternal: true,
      previewUrl: 'https://audio.example/nilufer.m4a',
    );
    await harness.player.play(externalTrack);
    harness.backend.emitPosition(const Duration(milliseconds: 5000));

    await harness.player.savePartialOnPause();

    expect(harness.state.status, PlaybackStatus.paused);
    expect(harness.state.eventRecorded, isFalse);
    expect(await harness.db.getListenEvents(), isEmpty);
  });

  test('Deezer external track refreshes an expired preview once', () async {
    const externalTrack = Track(
      trackId: 'deezer:42',
      trackName: 'Expired Song',
      trackArtist: 'Deezer Artist',
      playlistGenre: 'Deezer',
      durationMs: 180000,
      isExternal: true,
      previewUrl: 'https://audio.example/expired.mp3',
      artworkUrl100: 'https://art.example/cover.jpg',
    );
    harness.backend.failingLoadUrls.add('https://audio.example/expired.mp3');
    harness.externalSearch.refreshedPreviewUrl =
        'https://audio.example/fresh.mp3';

    await harness.player.play(externalTrack, source: 'search');

    expect(harness.state.status, PlaybackStatus.playing);
    expect(
      harness.state.preview?.previewUrl,
      'https://audio.example/fresh.mp3',
    );
    expect(
      harness.state.preview?.artworkUrl100,
      'https://art.example/cover.jpg',
    );
    expect(harness.backend.loadedUrls, [
      'https://audio.example/expired.mp3',
      'https://audio.example/fresh.mp3',
    ]);
    expect(harness.externalSearch.refreshTrackIds, ['deezer:42']);
    expect(harness.resolver.requestedTrackIds, isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(await harness.db.getListenEvents(), isEmpty);
  });

  test('Deezer refresh failure shows the existing playback error', () async {
    const externalTrack = Track(
      trackId: 'deezer:42',
      trackName: 'Expired Song',
      trackArtist: 'Deezer Artist',
      playlistGenre: 'Deezer',
      durationMs: 180000,
      isExternal: true,
      previewUrl: 'https://audio.example/expired.mp3',
    );
    harness.backend.failingLoadUrls.add('https://audio.example/expired.mp3');
    harness.externalSearch.refreshFailure = const ExternalSearchError(
      'Deezer unavailable',
    );

    await harness.player.play(externalTrack, source: 'search');

    expect(harness.state.status, PlaybackStatus.error);
    expect(harness.state.errorMessage, 'Could not play preview');
    expect(harness.state.canFinalize, isFalse);
    expect(harness.backend.loadedUrls, ['https://audio.example/expired.mp3']);
    expect(harness.externalSearch.refreshTrackIds, ['deezer:42']);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(await harness.db.getListenEvents(), isEmpty);
  });

  test(
    'Deezer refresh retries only once when the fresh preview also fails',
    () async {
      const externalTrack = Track(
        trackId: 'deezer:42',
        trackName: 'Expired Song',
        trackArtist: 'Deezer Artist',
        playlistGenre: 'Deezer',
        durationMs: 180000,
        isExternal: true,
        previewUrl: 'https://audio.example/expired.mp3',
      );
      harness.backend.failOnLoad = true;
      harness.externalSearch.refreshedPreviewUrl =
          'https://audio.example/fresh.mp3';

      await harness.player.play(externalTrack, source: 'search');

      expect(harness.state.status, PlaybackStatus.error);
      expect(harness.state.errorMessage, 'Could not play preview');
      expect(harness.backend.loadedUrls, [
        'https://audio.example/expired.mp3',
        'https://audio.example/fresh.mp3',
      ]);
      expect(harness.externalSearch.refreshTrackIds, ['deezer:42']);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(await harness.db.getListenEvents(), isEmpty);
    },
  );

  test('iTunes external load failure is not refreshed', () async {
    const externalTrack = Track(
      trackId: 'itunes:1',
      trackName: 'External Song',
      trackArtist: 'ITunes Artist',
      playlistGenre: 'iTunes',
      durationMs: 180000,
      isExternal: true,
      previewUrl: 'https://audio.example/itunes.m4a',
    );
    harness.backend.failOnLoad = true;

    await harness.player.play(externalTrack, source: 'search');

    expect(harness.state.status, PlaybackStatus.error);
    expect(harness.state.errorMessage, 'Could not play preview');
    expect(harness.backend.loadedUrls, ['https://audio.example/itunes.m4a']);
    expect(harness.externalSearch.refreshTrackIds, isEmpty);
  });

  test('load failure shows an error and writes no event', () async {
    harness.backend.failOnLoad = true;
    await harness.player.play(testTrack);

    expect(harness.state.status, PlaybackStatus.error);
    expect(harness.state.errorMessage, 'Could not play preview');
    expect(harness.state.startedAt, isNull);
    expect(harness.state.eventRecorded, isFalse);
    await harness.player.skip();
    await harness.player.savePartialOnPause();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(await harness.db.getListenEvents(), isEmpty);
  });

  test('unavailable track shows preview error and writes no event', () async {
    harness.resolver.failure = const PreviewNotFound();
    await harness.player.play(testTrack);

    expect(harness.state.status, PlaybackStatus.error);
    expect(harness.state.errorMessage, 'Preview not available for this track');
    expect(harness.backend.loadCount, 0);
    expect(harness.state.eventRecorded, isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(await harness.db.getListenEvents(), isEmpty);
  });

  test('network error shows a short error and writes no event', () async {
    harness.resolver.failure = const PreviewServiceError(
      'Cannot reach the preview service',
    );
    await harness.player.play(testTrack);

    expect(harness.state.status, PlaybackStatus.error);
    expect(harness.state.errorMessage, 'Cannot reach the preview service');
    expect(harness.backend.loadCount, 0);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(await harness.db.getListenEvents(), isEmpty);
  });

  test('events within 30 minutes share a session, later ones do not', () async {
    final start = DateTime(2026, 12, 17, 10, 0, 0);
    await harness.db.insertListenEvent(
      ListenEventsCompanion.insert(
        eventId: 'ev-1',
        userId: 'test-user',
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

    final same = await harness.db.sessionIdForStart(
      start.add(const Duration(minutes: 29, seconds: 59)),
    );
    final next = await harness.db.sessionIdForStart(
      start.add(const Duration(minutes: 30)),
    );
    expect(same, 'session-a');
    expect(next, isNot('session-a'));
  });

  test('started_at is the playing moment, not the tap time', () async {
    final tapTime = DateTime(2026, 12, 17, 10, 0, 0);
    harness.now = tapTime;
    final playFuture = harness.player.play(testTrack);
    harness.now = tapTime.add(const Duration(seconds: 2));
    await playFuture;
    harness.backend.emitPosition(const Duration(milliseconds: 1000));
    await harness.player.skip();

    final event = (await harness.db.getListenEvents()).single;
    final recorded = DateTime.parse(event.startedAt);
    expect(recorded.isAtSameMomentAs(tapTime), isFalse);
    expect(recorded.isAtSameMomentAs(harness.state.startedAt!), isTrue);
  });

  test('localIso8601 formats a parseable timestamp with offset', () {
    final original = DateTime(2026, 12, 17, 8, 30, 0);
    final formatted = localIso8601(original);
    expect(
      RegExp(r'^2026-12-17T08:30:00[+-]\d{2}:\d{2}$').hasMatch(formatted),
      isTrue,
    );
    expect(DateTime.parse(formatted).isAtSameMomentAs(original), isTrue);
  });
}
