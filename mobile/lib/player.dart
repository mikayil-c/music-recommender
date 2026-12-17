import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api.dart';
import 'db.dart';

/// Playback lifecycle state for the simulated player.
enum PlaybackStatus { idle, playing, completed, skipped, disliked, interrupted }

/// Immutable snapshot of the simulated player.
class PlayerState {
  const PlayerState({
    required this.track,
    required this.source,
    required this.startedAt,
    required this.positionMs,
    required this.durationMs,
    required this.status,
    required this.eventRecorded,
    required this.liked,
    required this.pendingAction,
    required this.sessionId,
  });

  const PlayerState.idle()
    : track = null,
      source = 'search',
      startedAt = null,
      positionMs = 0,
      durationMs = 0,
      status = PlaybackStatus.idle,
      eventRecorded = false,
      liked = false,
      pendingAction = null,
      sessionId = null;

  final Track? track;
  final String source;
  final DateTime? startedAt;
  final int positionMs;
  final int durationMs;
  final PlaybackStatus status;
  final bool eventRecorded;
  final bool liked;
  final String? pendingAction;
  final String? sessionId;

  bool get isPlaying => status == PlaybackStatus.playing;

  double get progress {
    if (durationMs <= 0) {
      return 0;
    }
    return (positionMs / durationMs).clamp(0.0, 1.0);
  }

  double get completionRatio => progress;

  PlayerState copyWith({
    Track? track,
    String? source,
    DateTime? startedAt,
    int? positionMs,
    int? durationMs,
    PlaybackStatus? status,
    bool? eventRecorded,
    bool? liked,
    Object? pendingAction = _unset,
    String? sessionId,
  }) {
    return PlayerState(
      track: track ?? this.track,
      source: source ?? this.source,
      startedAt: startedAt ?? this.startedAt,
      positionMs: positionMs ?? this.positionMs,
      durationMs: durationMs ?? this.durationMs,
      status: status ?? this.status,
      eventRecorded: eventRecorded ?? this.eventRecorded,
      liked: liked ?? this.liked,
      pendingAction: identical(pendingAction, _unset)
          ? this.pendingAction
          : pendingAction as String?,
      sessionId: sessionId ?? this.sessionId,
    );
  }
}

const Object _unset = Object();

/// Current time provider, overridable in tests.
final clockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// Provider for the simulated player controller.
final playerProvider = NotifierProvider<PlayerController, PlayerState>(
  PlayerController.new,
);

/// Simulated player that advances a timer at the configured speed and records
/// listening events following PLAN section 6.
class PlayerController extends Notifier<PlayerState> {
  static const Duration _tickInterval = Duration(milliseconds: 100);
  Timer? _timer;

  @override
  PlayerState build() {
    ref.onDispose(_cancelTimer);
    return const PlayerState.idle();
  }

  DateTime _now() => ref.read(clockProvider)();

  void _cancelTimer() {
    _timer?.cancel();
    _timer = null;
  }

  void _startTimer() {
    _cancelTimer();
    _timer = Timer.periodic(_tickInterval, (_) {
      unawaited(advance(_tickInterval));
    });
  }

  /// Start playing [track] from the beginning.
  Future<void> play(Track track, {String source = 'search'}) async {
    await _flushActivePlayback();
    _cancelTimer();
    final started = _now();
    final db = ref.read(databaseProvider);
    final sessionId = await db.sessionIdForStart(started);
    final liked = await db.isTrackLiked(track.trackId);
    state = PlayerState(
      track: track,
      source: source,
      startedAt: started,
      positionMs: 0,
      durationMs: track.durationMs,
      status: PlaybackStatus.playing,
      eventRecorded: false,
      liked: liked,
      pendingAction: null,
      sessionId: sessionId,
    );
    _startTimer();
  }

  Future<void> _flushActivePlayback() async {
    if (state.track == null ||
        state.eventRecorded ||
        state.status != PlaybackStatus.playing) {
      return;
    }
    await _recordCurrent(
      action: state.pendingAction ?? 'skip',
      status: PlaybackStatus.skipped,
      listenedMs: state.positionMs,
    );
  }

  /// Advance playback by [realElapsed] real time, scaled by the speed setting.
  Future<void> advance(Duration realElapsed) async {
    if (state.status != PlaybackStatus.playing || state.track == null) {
      return;
    }
    final multiplier = ref.read(settingsProvider).speedMultiplier;
    final speed = multiplier > 0 ? multiplier : 1;
    final deltaMs = realElapsed.inMilliseconds * speed;
    final nextPosition = state.positionMs + deltaMs;
    if (nextPosition >= state.durationMs) {
      await _recordCurrent(
        action: state.pendingAction ?? 'play',
        status: PlaybackStatus.completed,
        listenedMs: state.durationMs,
      );
      return;
    }
    state = state.copyWith(positionMs: nextPosition);
  }

  /// Skip the current track and record the listen.
  Future<void> skip() async {
    if (state.track == null || state.eventRecorded) {
      return;
    }
    _cancelTimer();
    await _recordCurrent(
      action: state.pendingAction ?? 'skip',
      status: PlaybackStatus.skipped,
      listenedMs: state.positionMs,
    );
  }

  /// Dislike the current track, remove it from liked tracks and record it.
  Future<void> dislike() async {
    final track = state.track;
    if (track == null) {
      return;
    }
    final db = ref.read(databaseProvider);
    if (state.liked) {
      await db.removeLikedTrack(track.trackId);
      state = state.copyWith(liked: false, pendingAction: null);
    }
    if (state.eventRecorded) {
      _cancelTimer();
      state = state.copyWith(status: PlaybackStatus.disliked);
      return;
    }
    _cancelTimer();
    await _recordCurrent(
      action: 'dislike',
      status: PlaybackStatus.disliked,
      listenedMs: state.positionMs,
    );
  }

  /// Toggle the liked state of the current track.
  Future<void> toggleLike() async {
    final track = state.track;
    if (track == null) {
      return;
    }
    final db = ref.read(databaseProvider);
    if (state.liked) {
      await db.removeLikedTrack(track.trackId);
      state = state.copyWith(
        liked: false,
        pendingAction: state.pendingAction == 'like'
            ? null
            : state.pendingAction,
      );
      return;
    }
    await db.upsertLikedTrack(
      LikedTracksCompanion.insert(
        trackId: track.trackId,
        trackName: track.trackName,
        trackArtist: track.trackArtist,
        playlistGenre: track.playlistGenre,
        durationMs: track.durationMs,
        likedAt: localIso8601(_now()),
      ),
    );
    state = state.copyWith(
      liked: true,
      pendingAction: state.eventRecorded ? state.pendingAction : 'like',
    );
  }

  /// Restart the current track from zero and mark it as a replay.
  Future<void> replay() async {
    final track = state.track;
    if (track == null) {
      return;
    }
    if (!state.eventRecorded && state.status == PlaybackStatus.playing) {
      await _recordCurrent(
        action: state.pendingAction ?? 'skip',
        status: PlaybackStatus.skipped,
        listenedMs: state.positionMs,
      );
    } else {
      _cancelTimer();
    }
    final started = _now();
    final db = ref.read(databaseProvider);
    final sessionId = await db.sessionIdForStart(started);
    final liked = await db.isTrackLiked(track.trackId);
    state = PlayerState(
      track: track,
      source: state.source,
      startedAt: started,
      positionMs: 0,
      durationMs: track.durationMs,
      status: PlaybackStatus.playing,
      eventRecorded: false,
      liked: liked,
      pendingAction: 'replay',
      sessionId: sessionId,
    );
    _startTimer();
  }

  /// Save a partial listen when the app is paused or closed.
  Future<void> savePartialOnPause() async {
    if (state.track == null ||
        state.eventRecorded ||
        state.status != PlaybackStatus.playing) {
      return;
    }
    _cancelTimer();
    await _recordCurrent(
      action: state.pendingAction ?? 'skip',
      status: PlaybackStatus.interrupted,
      listenedMs: state.positionMs,
    );
  }

  /// Stop playback and clear the current track.
  void clear() {
    _cancelTimer();
    state = const PlayerState.idle();
  }

  Future<void> _recordCurrent({
    required String action,
    required PlaybackStatus status,
    required int listenedMs,
  }) async {
    _cancelTimer();
    final current = state;
    final track = current.track;
    final startedAt = current.startedAt;
    final sessionId = current.sessionId;
    if (track == null || startedAt == null || sessionId == null) {
      return;
    }
    final duration = current.durationMs;
    final clampedMs = listenedMs.clamp(0, duration);
    final ratio = duration > 0 ? clampedMs / duration : 0.0;
    state = current.copyWith(
      positionMs: clampedMs,
      status: status,
      eventRecorded: true,
    );
    final userId = ref.read(settingsProvider).userId;
    await ref
        .read(databaseProvider)
        .insertListenEvent(
          ListenEventsCompanion.insert(
            eventId: generateId('ev'),
            userId: userId,
            trackId: track.trackId,
            startedAt: localIso8601(startedAt),
            listenedMs: clampedMs,
            durationMs: duration,
            completionRatio: ratio,
            action: action,
            source: current.source,
            sessionId: sessionId,
          ),
        );
  }
}

/// Format milliseconds as m:ss.
String formatMilliseconds(int milliseconds) {
  final totalSeconds = milliseconds ~/ 1000;
  final minutes = totalSeconds ~/ 60;
  final seconds = totalSeconds % 60;
  return '$minutes:${seconds.toString().padLeft(2, '0')}';
}
