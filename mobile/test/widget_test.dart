import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:music_recommender/api.dart';
import 'package:music_recommender/db.dart';
import 'package:music_recommender/main.dart';
import 'package:music_recommender/player.dart';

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
  speedMultiplier: 1,
  userId: 'user-1',
);

Future<ProviderContainer> pumpMusicApp(
  WidgetTester tester, {
  required AppDatabase db,
  required AppSettings settings,
  List<Track> catalog = const [],
}) async {
  final container = ProviderContainer(
    overrides: [
      databaseProvider.overrideWithValue(db),
      initialSettingsProvider.overrideWithValue(settings),
      apiClientProvider.overrideWithValue(_FakeApiClient(catalog)),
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
      settings: AppSettings(
        favoriteGenres: const [],
        backendUrl: 'http://fake',
        speedMultiplier: 1,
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

  testWidgets('search calls the backend and starts simulated playback', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = await pumpMusicApp(
      tester,
      db: db,
      settings: onboardedSettings,
      catalog: [sampleTrack],
    );

    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'test');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Test Song'), findsOneWidget);

    await tester.tap(find.text('Test Song'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Now Playing'), findsOneWidget);
    expect(find.text('Test Song'), findsWidgets);

    await tester.pump(const Duration(seconds: 1));
    expect(container.read(playerProvider).positionMs, greaterThan(0));

    await tester.tap(find.text('Skip'));
    await tester.pump();
    await tester.pumpAndSettle();
    expect(container.read(playerProvider).status, PlaybackStatus.skipped);
    final events = await db.getListenEvents();
    expect(events, hasLength(1));
    expect(events.single.trackId, 'track-1');
    expect(events.single.action, 'skip');
    expect(events.single.source, 'search');

    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await db.close();
  });

  testWidgets('liked and skipped tracks persist in history after restart', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = await pumpMusicApp(
      tester,
      db: db,
      settings: onboardedSettings,
      catalog: [sampleTrack],
    );

    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'test');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Test Song'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Now Playing'), findsOneWidget);

    await tester.pump(const Duration(seconds: 4));
    await tester.tap(find.text('Like'));
    await tester.pump();
    expect(container.read(playerProvider).liked, isTrue);

    await tester.tap(find.text('Skip'));
    await tester.pump();
    await tester.pumpAndSettle();

    final events = await db.getListenEvents();
    expect(events, hasLength(1));
    expect(events.single.action, 'like');
    expect(events.single.completionRatio, closeTo(0.4, 0.02));
    final liked = await db.select(db.likedTracks).get();
    expect(liked, hasLength(1));
    expect(liked.single.trackName, 'Test Song');

    await tester.pumpWidget(const SizedBox());
    container.dispose();

    final restarted = await pumpMusicApp(
      tester,
      db: db,
      settings: onboardedSettings,
      catalog: [sampleTrack],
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
    await tester.pump(const Duration(milliseconds: 1));
    await db.close();
  });

  testWidgets('app pause saves a partial-listen event', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = await pumpMusicApp(
      tester,
      db: db,
      settings: onboardedSettings,
      catalog: [sampleTrack],
    );

    await container
        .read(playerProvider.notifier)
        .play(sampleTrack, source: 'library');
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    await tester.pumpAndSettle();

    final events = await db.getListenEvents();
    expect(events, hasLength(1));
    expect(events.single.action, 'skip');
    expect(events.single.source, 'library');
    expect(events.single.completionRatio, closeTo(0.3, 0.02));
    expect(container.read(playerProvider).status, PlaybackStatus.interrupted);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await db.close();
  });

  testWidgets('clear all data deletes local rows and returns to onboarding', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = await pumpMusicApp(
      tester,
      db: db,
      settings: onboardedSettings,
      catalog: [sampleTrack],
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
    await db.close();
  });
}
