import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_recommender/api.dart';
import 'package:music_recommender/db.dart';
import 'package:music_recommender/player.dart';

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
            speedMultiplier: 1,
            userId: 'test-user',
          ),
        ),
        clockProvider.overrideWithValue(() => now),
      ],
    );
  }

  final AppDatabase db;
  late final ProviderContainer container;
  DateTime now = DateTime(2026, 12, 17, 10, 0, 0);

  PlayerController get player => container.read(playerProvider.notifier);
  PlayerState get state => container.read(playerProvider);

  Future<void> dispose() async {
    container.dispose();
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

    await harness.player.advance(const Duration(seconds: 100));

    final events = await harness.db.getListenEvents();
    expect(events, hasLength(1));
    final event = events.single;
    expect(event.eventId, isNotEmpty);
    expect(event.userId, 'test-user');
    expect(event.trackId, 'track-1');
    expect(event.listenedMs, 100000);
    expect(event.durationMs, 100000);
    expect(event.completionRatio, closeTo(1.0, 1e-9));
    expect(event.action, 'play');
    expect(event.source, 'search');
    expect(event.sessionId, isNotEmpty);
    expect(RegExp(r'[+-]\d{2}:\d{2}$').hasMatch(event.startedAt), isTrue);
    expect(DateTime.tryParse(event.startedAt), isNotNull);
    expect(harness.state.status, PlaybackStatus.completed);
    expect(harness.state.eventRecorded, isTrue);
  });

  test('skip records listened time and completion ratio', () async {
    await harness.player.play(testTrack);
    await harness.player.advance(const Duration(milliseconds: 2500));
    await harness.player.skip();

    final event = (await harness.db.getListenEvents()).single;
    expect(event.action, 'skip');
    expect(event.listenedMs, 2500);
    expect(event.durationMs, 100000);
    expect(event.completionRatio, closeTo(0.025, 1e-9));
    expect(harness.state.status, PlaybackStatus.skipped);
    expect(harness.state.progress, closeTo(0.025, 1e-9));
  });

  test(
    'late skip still reports ratio above the completion threshold',
    () async {
      await harness.player.play(testTrack);
      await harness.player.advance(const Duration(milliseconds: 90000));
      await harness.player.skip();

      final event = (await harness.db.getListenEvents()).single;
      expect(event.action, 'skip');
      expect(event.completionRatio, closeTo(0.9, 1e-9));
    },
  );

  test(
    'like adds to liked tracks and records a like event on completion',
    () async {
      await harness.player.play(testTrack);
      await harness.player.advance(const Duration(seconds: 10));
      await harness.player.toggleLike();

      expect(harness.state.liked, isTrue);
      expect(harness.state.pendingAction, 'like');
      expect(await harness.db.isTrackLiked('track-1'), isTrue);

      await harness.player.advance(const Duration(seconds: 90));
      final event = (await harness.db.getListenEvents()).single;
      expect(event.action, 'like');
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

    await harness.player.skip();
    final event = (await harness.db.getListenEvents()).single;
    expect(event.action, 'skip');
  });

  test('dislike removes liked track and records a dislike event', () async {
    await harness.player.play(testTrack);
    await harness.player.toggleLike();
    await harness.player.advance(const Duration(milliseconds: 3000));
    await harness.player.dislike();

    expect(await harness.db.isTrackLiked('track-1'), isFalse);
    final event = (await harness.db.getListenEvents()).single;
    expect(event.action, 'dislike');
    expect(event.listenedMs, 3000);
    expect(event.completionRatio, closeTo(0.03, 1e-9));
    expect(harness.state.status, PlaybackStatus.disliked);
  });

  test('replay records a second event and keeps the session', () async {
    await harness.player.play(testTrack);
    await harness.player.advance(const Duration(seconds: 100));
    harness.now = harness.now.add(const Duration(seconds: 1));
    await harness.player.replay();
    expect(harness.state.pendingAction, 'replay');
    await harness.player.advance(const Duration(seconds: 100));

    final events = await harness.db.getListenEvents();
    expect(events, hasLength(2));
    final replay = events.firstWhere((event) => event.action == 'replay');
    final play = events.firstWhere((event) => event.action == 'play');
    expect(replay.trackId, 'track-1');
    expect(replay.completionRatio, closeTo(1.0, 1e-9));
    expect(replay.sessionId, play.sessionId);
  });

  test('app pause saves one partial-listen event', () async {
    await harness.player.play(testTrack);
    await harness.player.advance(const Duration(seconds: 30));
    await harness.player.savePartialOnPause();

    expect(harness.state.status, PlaybackStatus.interrupted);
    expect(harness.state.eventRecorded, isTrue);
    final event = (await harness.db.getListenEvents()).single;
    expect(event.action, 'skip');
    expect(event.listenedMs, 30000);
    expect(event.completionRatio, closeTo(0.3, 1e-9));

    await harness.player.savePartialOnPause();
    await harness.player.advance(const Duration(seconds: 10));
    expect(await harness.db.getListenEvents(), hasLength(1));
  });

  test('app pause after like saves a like event', () async {
    await harness.player.play(testTrack);
    await harness.player.toggleLike();
    await harness.player.advance(const Duration(seconds: 5));
    await harness.player.savePartialOnPause();

    final event = (await harness.db.getListenEvents()).single;
    expect(event.action, 'like');
    expect(event.listenedMs, 5000);
    expect(event.completionRatio, closeTo(0.05, 1e-9));
  });

  test('speed multiplier scales simulated listening time', () async {
    await harness.container
        .read(settingsProvider.notifier)
        .setSpeedMultiplier(10);
    await harness.player.play(testTrack);
    await harness.player.advance(const Duration(seconds: 2));

    expect(harness.state.positionMs, 20000);
    expect(harness.state.progress, closeTo(0.2, 1e-9));
  });

  test('starting another track finalizes the unfinished playback', () async {
    await harness.player.play(testTrack);
    await harness.player.advance(const Duration(seconds: 4));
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
    expect(events.single.completionRatio, closeTo(0.04, 1e-9));
    expect(harness.state.track?.trackId, 'track-2');
    expect(harness.state.source, 'library');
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
