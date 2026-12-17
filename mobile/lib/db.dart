import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

part 'db.g.dart';

/// Genres available in the catalog for onboarding.
const List<String> kGenreOptions = [
  'pop',
  'latin',
  'r&b',
  'rap',
  'rock',
  'edm',
];

/// Local listening event table with the PLAN section 6 schema.
@DataClassName('ListenEvent')
class ListenEvents extends Table {
  @override
  String get tableName => 'listen_events';

  TextColumn get eventId => text()();
  TextColumn get userId => text()();
  TextColumn get trackId => text()();
  TextColumn get startedAt => text()();
  IntColumn get listenedMs => integer()();
  IntColumn get durationMs => integer()();
  RealColumn get completionRatio => real()();
  TextColumn get action => text()();
  TextColumn get source => text()();
  TextColumn get sessionId => text()();

  @override
  Set<Column> get primaryKey => {eventId};
}

/// Tracks the user liked on this device.
@DataClassName('LikedTrack')
class LikedTracks extends Table {
  @override
  String get tableName => 'liked_tracks';

  TextColumn get trackId => text()();
  TextColumn get trackName => text()();
  TextColumn get trackArtist => text()();
  TextColumn get playlistGenre => text()();
  IntColumn get durationMs => integer()();
  TextColumn get likedAt => text()();

  @override
  Set<Column> get primaryKey => {trackId};
}

/// Single-row local settings table.
@DataClassName('SettingRow')
class Settings extends Table {
  @override
  String get tableName => 'settings';

  IntColumn get id => integer().withDefault(const Constant(1))();
  TextColumn get favoriteGenres => text()();
  TextColumn get backendUrl => text()();
  IntColumn get speedMultiplier => integer().withDefault(const Constant(1))();
  TextColumn get userId => text()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Cached recommendations used by the offline fallback in v0.8.
@DataClassName('CachedRecommendationRow')
class CachedRecommendations extends Table {
  @override
  String get tableName => 'cached_recommendations';

  IntColumn get id => integer().autoIncrement()();
  TextColumn get trackId => text()();
  TextColumn get trackName => text()();
  TextColumn get trackArtist => text()();
  TextColumn get playlistGenre => text()();
  RealColumn get score => real()();
  BoolColumn get explore => boolean().withDefault(const Constant(false))();
  IntColumn get position => integer()();
  TextColumn get fetchedAt => text()();
  TextColumn get modelVersion => text()();
}

/// Default backend URL for the current platform.
String defaultBackendUrl() {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    // Android emulators reach the host loopback interface through 10.0.2.2.
    return 'http://10.0.2.2:8000';
  }
  return 'http://127.0.0.1:8000';
}

/// Generate a short unique identifier with a readable prefix.
String generateId(String prefix) {
  final stamp = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
  final suffix = Random().nextInt(0x7fffffff).toRadixString(36);
  return '${prefix}_$stamp$suffix';
}

/// Format a local timestamp as ISO 8601 with an explicit UTC offset.
String localIso8601(DateTime value) {
  final local = value.isUtc ? value.toLocal() : value;
  String two(int part) => part.toString().padLeft(2, '0');
  final offsetMinutes = local.timeZoneOffset.inMinutes;
  final sign = offsetMinutes < 0 ? '-' : '+';
  final absoluteMinutes = offsetMinutes.abs();
  final offset =
      '$sign${two(absoluteMinutes ~/ 60)}:${two(absoluteMinutes % 60)}';
  final millis = local.millisecond > 0
      ? '.${local.millisecond.toString().padLeft(3, '0')}'
      : '';
  return '${local.year.toString().padLeft(4, '0')}-${two(local.month)}-'
      '${two(local.day)}T${two(local.hour)}:${two(local.minute)}:'
      '${two(local.second)}$millis$offset';
}

/// Settings persisted in the local database.
class AppSettings {
  const AppSettings({
    required this.favoriteGenres,
    required this.backendUrl,
    required this.speedMultiplier,
    required this.userId,
  });

  final List<String> favoriteGenres;
  final String backendUrl;
  final int speedMultiplier;
  final String userId;

  bool get onboarded => favoriteGenres.isNotEmpty;

  /// Default settings for a fresh install.
  factory AppSettings.defaults() {
    return AppSettings(
      favoriteGenres: const [],
      backendUrl: defaultBackendUrl(),
      speedMultiplier: 1,
      userId: generateId('user'),
    );
  }

  AppSettings copyWith({
    List<String>? favoriteGenres,
    String? backendUrl,
    int? speedMultiplier,
    String? userId,
  }) {
    return AppSettings(
      favoriteGenres: favoriteGenres ?? this.favoriteGenres,
      backendUrl: backendUrl ?? this.backendUrl,
      speedMultiplier: speedMultiplier ?? this.speedMultiplier,
      userId: userId ?? this.userId,
    );
  }
}

/// One listening event exported with a demo user.
class DemoUserEvent {
  const DemoUserEvent({
    required this.eventId,
    required this.trackId,
    required this.startedAt,
    required this.listenedMs,
    required this.durationMs,
    required this.completionRatio,
    required this.action,
    required this.source,
    required this.sessionId,
  });

  final String eventId;
  final String trackId;
  final String startedAt;
  final int listenedMs;
  final int durationMs;
  final double completionRatio;
  final String action;
  final String source;
  final String sessionId;
}

/// A simulated demo user from `data/demo_users.json`.
class DemoUser {
  const DemoUser({
    required this.userId,
    required this.archetype,
    required this.favoriteGenres,
    required this.events,
  });

  final String userId;
  final String archetype;
  final List<String> favoriteGenres;
  final List<DemoUserEvent> events;
}

/// Parse the demo users export produced by `ml/simulator.py`.
List<DemoUser> parseDemoUsers(String jsonText) {
  final decoded = jsonDecode(jsonText) as Map<String, dynamic>;
  final rawUsers = decoded['users'] as List<dynamic>? ?? const [];
  return rawUsers.map((rawUser) {
    final user = rawUser as Map<String, dynamic>;
    final rawEvents = user['events'] as List<dynamic>? ?? const [];
    final events = rawEvents.map((rawEvent) {
      final event = rawEvent as Map<String, dynamic>;
      return DemoUserEvent(
        eventId: event['event_id'].toString(),
        trackId: event['track_id'].toString(),
        startedAt: event['started_at'].toString(),
        listenedMs: (event['listened_ms'] as num).toInt(),
        durationMs: (event['duration_ms'] as num).toInt(),
        completionRatio: (event['completion_ratio'] as num).toDouble(),
        action: event['action'].toString(),
        source: event['source'].toString(),
        sessionId: event['session_id'].toString(),
      );
    }).toList();
    final rawGenres = user['favorite_genres'] as List<dynamic>? ?? const [];
    return DemoUser(
      userId: user['user_id'].toString(),
      archetype: (user['archetype'] ?? '').toString(),
      favoriteGenres: rawGenres.map((genre) => genre.toString()).toList(),
      events: events,
    );
  }).toList();
}

/// A recommendation entry persisted in the offline cache.
class CachedRecommendationEntry {
  const CachedRecommendationEntry({
    required this.trackId,
    required this.trackName,
    required this.trackArtist,
    required this.playlistGenre,
    required this.score,
    required this.explore,
  });

  final String trackId;
  final String trackName;
  final String trackArtist;
  final String playlistGenre;
  final double score;
  final bool explore;
}

/// Open the on-device SQLite database file.
LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final directory = await getApplicationDocumentsDirectory();
    final file = File(p.join(directory.path, 'music_recommender.sqlite'));
    return NativeDatabase.createInBackground(file);
  });
}

/// Local SQLite database for all user data.
@DriftDatabase(
  tables: [ListenEvents, LikedTracks, Settings, CachedRecommendations],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_openConnection());

  /// In-memory database for tests.
  AppDatabase.forTesting(super.executor);

  @override
  int get schemaVersion => 1;

  /// Load settings, inserting defaults on first launch.
  Future<AppSettings> loadOrCreateSettings() async {
    final row = await (select(
      settings,
    )..where((t) => t.id.equals(1))).getSingleOrNull();
    if (row == null) {
      final defaults = AppSettings.defaults();
      await saveSettings(defaults);
      return defaults;
    }
    final decoded = jsonDecode(row.favoriteGenres) as List<dynamic>;
    return AppSettings(
      favoriteGenres: decoded.map((item) => item.toString()).toList(),
      backendUrl: row.backendUrl,
      speedMultiplier: row.speedMultiplier,
      userId: row.userId,
    );
  }

  /// Insert or update the single settings row.
  Future<void> saveSettings(AppSettings value) async {
    await into(settings).insertOnConflictUpdate(
      SettingsCompanion.insert(
        id: const Value(1),
        favoriteGenres: jsonEncode(value.favoriteGenres),
        backendUrl: value.backendUrl,
        speedMultiplier: Value(value.speedMultiplier),
        userId: value.userId,
      ),
    );
  }

  /// Add or update a liked track.
  Future<void> upsertLikedTrack(LikedTracksCompanion entry) async {
    await into(likedTracks).insertOnConflictUpdate(entry);
  }

  /// Remove a track from liked tracks.
  Future<void> removeLikedTrack(String trackId) async {
    await (delete(likedTracks)..where((t) => t.trackId.equals(trackId))).go();
  }

  /// Whether the track is currently liked.
  Future<bool> isTrackLiked(String trackId) async {
    final row = await (select(
      likedTracks,
    )..where((t) => t.trackId.equals(trackId))).getSingleOrNull();
    return row != null;
  }

  /// Watch liked tracks, newest first.
  Stream<List<LikedTrack>> watchLikedTracks() {
    return (select(
      likedTracks,
    )..orderBy([(t) => OrderingTerm.desc(t.likedAt)])).watch();
  }

  /// Insert one listening event.
  Future<void> insertListenEvent(ListenEventsCompanion entry) async {
    await into(listenEvents).insert(entry);
  }

  /// Watch listening history, newest first.
  Stream<List<ListenEvent>> watchListenEvents({int limit = 200}) {
    return (select(listenEvents)
          ..orderBy([(t) => OrderingTerm.desc(t.startedAt)])
          ..limit(limit))
        .watch();
  }

  /// Read all events, newest first (used by tests and diagnostics).
  Future<List<ListenEvent>> getListenEvents() {
    return (select(
      listenEvents,
    )..orderBy([(t) => OrderingTerm.desc(t.startedAt)])).get();
  }

  /// Read the most recent [limit] events in chronological order for `/recommend`.
  Future<List<ListenEvent>> getRecentListenEvents({int limit = 500}) async {
    final rows =
        await (select(listenEvents)
              ..orderBy([(t) => OrderingTerm.desc(t.startedAt)])
              ..limit(limit))
            .get();
    return rows.reversed.toList();
  }

  /// Return the session id active at [now].
  ///
  /// The latest event's session continues while events stay within 30 minutes;
  /// otherwise a fresh session id is generated.
  Future<String> currentSessionId(DateTime now) async {
    final latest =
        await (select(listenEvents)
              ..orderBy([(t) => OrderingTerm.desc(t.startedAt)])
              ..limit(1))
            .getSingleOrNull();
    if (latest == null) {
      return generateId('ses');
    }
    final lastStart = DateTime.tryParse(latest.startedAt);
    if (lastStart != null) {
      final gap = now.difference(lastStart);
      if (!gap.isNegative && gap < const Duration(minutes: 30)) {
        return latest.sessionId;
      }
    }
    return generateId('ses');
  }

  /// Replace the offline recommendation cache with [entries].
  Future<void> replaceCachedRecommendations(
    List<CachedRecommendationEntry> entries, {
    required String fetchedAt,
    required String modelVersion,
  }) async {
    await transaction(() async {
      await delete(cachedRecommendations).go();
      if (entries.isEmpty) {
        return;
      }
      await batch((batch) {
        for (var index = 0; index < entries.length; index++) {
          final entry = entries[index];
          batch.insert(
            cachedRecommendations,
            CachedRecommendationsCompanion.insert(
              trackId: entry.trackId,
              trackName: entry.trackName,
              trackArtist: entry.trackArtist,
              playlistGenre: entry.playlistGenre,
              score: entry.score,
              explore: Value(entry.explore),
              position: index,
              fetchedAt: fetchedAt,
              modelVersion: modelVersion,
            ),
          );
        }
      });
    });
  }

  /// Cached recommendations ordered by their response position.
  Future<List<CachedRecommendationRow>> getCachedRecommendations() {
    return (select(
      cachedRecommendations,
    )..orderBy([(t) => OrderingTerm.asc(t.position)])).get();
  }

  /// Replace local user data with one simulated demo user's events and tastes.
  Future<void> importDemoUser(DemoUser user) async {
    await transaction(() async {
      await delete(listenEvents).go();
      await delete(likedTracks).go();
      await delete(cachedRecommendations).go();
      if (user.events.isEmpty) {
        return;
      }
      await batch((batch) {
        batch.insertAll(
          listenEvents,
          user.events.map(
            (event) => ListenEventsCompanion.insert(
              eventId: event.eventId,
              userId: user.userId,
              trackId: event.trackId,
              startedAt: event.startedAt,
              listenedMs: event.listenedMs,
              durationMs: event.durationMs,
              completionRatio: event.completionRatio,
              action: event.action,
              source: event.source,
              sessionId: event.sessionId,
            ),
          ),
        );
      });
    });
  }

  /// Return the session id for a playback starting at [startedAt].
  ///
  /// Consecutive events with a start gap below 30 minutes share a session.
  /// Comparing start timestamps keeps sessions correct under the demo speed
  /// multiplier, where listened_ms exceeds real elapsed time.
  Future<String> sessionIdForStart(DateTime startedAt) async {
    final latest =
        await (select(listenEvents)
              ..orderBy([(t) => OrderingTerm.desc(t.startedAt)])
              ..limit(1))
            .getSingleOrNull();
    if (latest == null) {
      return generateId('ses');
    }
    final previousStart = DateTime.parse(latest.startedAt);
    final gap = startedAt.difference(previousStart);
    if (!gap.isNegative && gap < const Duration(minutes: 30)) {
      return latest.sessionId;
    }
    return generateId('ses');
  }

  /// Delete all local user data.
  Future<void> clearAllData() async {
    await transaction(() async {
      await delete(listenEvents).go();
      await delete(likedTracks).go();
      await delete(cachedRecommendations).go();
      await delete(settings).go();
    });
  }
}

/// Database provider, overridden in `main` and tests.
final databaseProvider = Provider<AppDatabase>((ref) {
  throw UnimplementedError('databaseProvider must be overridden');
});

/// Initial settings loaded before the widget tree starts.
final initialSettingsProvider = Provider<AppSettings>((ref) {
  return AppSettings.defaults();
});

/// Read-only view of the current app settings.
final settingsProvider = NotifierProvider<SettingsController, AppSettings>(
  SettingsController.new,
);

/// Owns and persists the app settings.
class SettingsController extends Notifier<AppSettings> {
  @override
  AppSettings build() => ref.watch(initialSettingsProvider);

  /// Store the genres picked during onboarding.
  Future<void> completeOnboarding(List<String> genres) async {
    state = state.copyWith(favoriteGenres: List<String>.unmodifiable(genres));
    await ref.read(databaseProvider).saveSettings(state);
  }

  /// Update the backend URL used by the API client.
  Future<void> setBackendUrl(String url) async {
    state = state.copyWith(backendUrl: url);
    await ref.read(databaseProvider).saveSettings(state);
  }

  /// Update the simulated playback speed multiplier.
  Future<void> setSpeedMultiplier(int multiplier) async {
    state = state.copyWith(speedMultiplier: multiplier);
    await ref.read(databaseProvider).saveSettings(state);
  }

  /// Replace local listening data with one demo user and adopt their tastes.
  Future<void> importDemoUser(DemoUser user) async {
    final db = ref.read(databaseProvider);
    await db.importDemoUser(user);
    state = state.copyWith(
      favoriteGenres: List<String>.unmodifiable(user.favoriteGenres),
      userId: user.userId,
    );
    await db.saveSettings(state);
  }

  /// Delete every local row and reset in-memory settings.
  Future<void> clearAllData() async {
    await ref.read(databaseProvider).clearAllData();
    state = AppSettings.defaults();
  }
}

/// Reactive liked tracks list.
final likedTracksProvider = StreamProvider<List<LikedTrack>>((ref) {
  return ref.watch(databaseProvider).watchLikedTracks();
});

/// Reactive listening history.
final listenHistoryProvider = StreamProvider<List<ListenEvent>>((ref) {
  return ref.watch(databaseProvider).watchListenEvents();
});
