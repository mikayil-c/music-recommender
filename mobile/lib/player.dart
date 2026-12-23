import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart' as ja;

import 'api.dart';
import 'db.dart';
import 'external_search.dart';
import 'preview.dart';

/// Playback lifecycle state for the audio player.
enum PlaybackStatus {
  idle,
  resolving,
  loading,
  playing,
  paused,
  completed,
  skipped,
  disliked,
  interrupted,
  error,
}

/// States emitted by an [AudioBackend].
enum AudioBackendState { playing, paused, completed }

/// Minimal audio playback abstraction used by the player controller.
abstract class AudioBackend {
  Future<void> load(String url);
  Future<void> play();
  Future<void> pause();
  Future<void> stop();
  Stream<Duration> get positionStream;
  Duration? get duration;
  Stream<AudioBackendState> get stateStream;
  Future<void> dispose();
}

/// Real audio backend backed by `just_audio` (streaming preview URLs).
class JustAudioBackend implements AudioBackend {
  JustAudioBackend() : _player = ja.AudioPlayer() {
    _stateSubscription = _player.playerStateStream.listen((playerState) {
      final mapped = switch (playerState.processingState) {
        ja.ProcessingState.completed => AudioBackendState.completed,
        _ =>
          playerState.playing
              ? AudioBackendState.playing
              : AudioBackendState.paused,
      };
      if (!_stateController.isClosed) {
        _stateController.add(mapped);
      }
    });
  }

  final ja.AudioPlayer _player;
  final StreamController<AudioBackendState> _stateController =
      StreamController<AudioBackendState>.broadcast();
  late final StreamSubscription<ja.PlayerState> _stateSubscription;

  @override
  Future<void> load(String url) async {
    await _player.setUrl(url);
  }

  @override
  Future<void> play() async {
    unawaited(_player.play());
  }

  @override
  Future<void> pause() async {
    await _player.pause();
  }

  @override
  Future<void> stop() async {
    await _player.stop();
  }

  @override
  Stream<Duration> get positionStream => _player.positionStream;

  @override
  Duration? get duration => _player.duration;

  @override
  Stream<AudioBackendState> get stateStream => _stateController.stream;

  @override
  Future<void> dispose() async {
    await _stateSubscription.cancel();
    await _stateController.close();
    await _player.dispose();
  }
}

/// Immutable snapshot of the audio player.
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
    required this.preview,
    required this.errorMessage,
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
      sessionId = null,
      preview = null,
      errorMessage = null;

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
  final PreviewInfo? preview;
  final String? errorMessage;

  bool get isPlaying => status == PlaybackStatus.playing;

  bool get isBusy =>
      status == PlaybackStatus.resolving || status == PlaybackStatus.loading;

  bool get canPause => status == PlaybackStatus.playing;

  bool get canResume => status == PlaybackStatus.paused;

  /// Whether controls that finalize the current listen may run.
  bool get canFinalize =>
      !eventRecorded &&
      track?.isExternal != true &&
      startedAt != null &&
      sessionId != null &&
      (status == PlaybackStatus.playing || status == PlaybackStatus.paused);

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
    Object? startedAt = _unset,
    int? positionMs,
    int? durationMs,
    PlaybackStatus? status,
    bool? eventRecorded,
    bool? liked,
    Object? pendingAction = _unset,
    Object? sessionId = _unset,
    Object? preview = _unset,
    Object? errorMessage = _unset,
  }) {
    return PlayerState(
      track: track ?? this.track,
      source: source ?? this.source,
      startedAt: identical(startedAt, _unset)
          ? this.startedAt
          : startedAt as DateTime?,
      positionMs: positionMs ?? this.positionMs,
      durationMs: durationMs ?? this.durationMs,
      status: status ?? this.status,
      eventRecorded: eventRecorded ?? this.eventRecorded,
      liked: liked ?? this.liked,
      pendingAction: identical(pendingAction, _unset)
          ? this.pendingAction
          : pendingAction as String?,
      sessionId: identical(sessionId, _unset)
          ? this.sessionId
          : sessionId as String?,
      preview: identical(preview, _unset)
          ? this.preview
          : preview as PreviewInfo?,
      errorMessage: identical(errorMessage, _unset)
          ? this.errorMessage
          : errorMessage as String?,
    );
  }
}

const Object _unset = Object();

/// Fallback preview duration when the player reports none.
const int fallbackPreviewDurationMs = 30000;

/// Current time provider, overridable in tests.
final clockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// Audio backend provider, overridden with a fake in tests.
final audioBackendProvider = Provider<AudioBackend>((ref) {
  final backend = JustAudioBackend();
  ref.onDispose(() {
    unawaited(backend.dispose());
  });
  return backend;
});

/// Provider for the audio player controller.
final playerProvider = NotifierProvider<PlayerController, PlayerState>(
  PlayerController.new,
);

/// Audio player controller that resolves previews, plays them and records
/// listening events following PLAN section 6.
class PlayerController extends Notifier<PlayerState> {
  AudioBackend get _backend => ref.read(audioBackendProvider);

  StreamSubscription<Duration>? _positionSubscription;
  StreamSubscription<AudioBackendState>? _stateSubscription;
  Completer<void>? _playStarted;
  int _requestId = 0;

  @override
  PlayerState build() {
    final backend = ref.read(audioBackendProvider);
    _positionSubscription = backend.positionStream.listen(_onPosition);
    _stateSubscription = backend.stateStream.listen(_onBackendState);
    ref.onDispose(() {
      _completePendingStart();
      unawaited(_positionSubscription?.cancel());
      unawaited(_stateSubscription?.cancel());
    });
    return const PlayerState.idle();
  }

  DateTime _now() => ref.read(clockProvider)();

  void _completePendingStart() {
    final pending = _playStarted;
    _playStarted = null;
    if (pending != null && !pending.isCompleted) {
      pending.complete();
    }
  }

  void _onPosition(Duration position) {
    if (state.track == null || state.eventRecorded) {
      return;
    }
    if (state.status != PlaybackStatus.playing &&
        state.status != PlaybackStatus.paused) {
      return;
    }
    final duration = state.durationMs > 0 ? state.durationMs : 0;
    final positionMs = position.inMilliseconds.clamp(0, duration);
    if (positionMs != state.positionMs) {
      state = state.copyWith(positionMs: positionMs);
    }
  }

  void _onBackendState(AudioBackendState backendState) {
    switch (backendState) {
      case AudioBackendState.playing:
        unawaited(_handlePlaying());
      case AudioBackendState.completed:
        unawaited(_handleCompleted());
      case AudioBackendState.paused:
        break;
    }
  }

  Future<void> _handlePlaying() async {
    if (state.track == null ||
        state.startedAt != null ||
        state.status != PlaybackStatus.loading) {
      return;
    }
    final started = _now();
    if (state.track!.isExternal) {
      state = state.copyWith(
        status: PlaybackStatus.playing,
        startedAt: started,
      );
      _completePendingStart();
      return;
    }
    final String sessionId;
    try {
      sessionId = await ref.read(databaseProvider).sessionIdForStart(started);
    } catch (_) {
      if (state.status == PlaybackStatus.loading) {
        state = state.copyWith(
          status: PlaybackStatus.error,
          errorMessage: 'Could not start playback',
        );
        unawaited(_stopAudio());
      }
      _completePendingStart();
      return;
    }
    if (state.status != PlaybackStatus.loading ||
        state.startedAt != null ||
        state.track == null) {
      _completePendingStart();
      return;
    }
    state = state.copyWith(
      status: PlaybackStatus.playing,
      startedAt: started,
      sessionId: sessionId,
    );
    _completePendingStart();
  }

  Future<void> _handleCompleted() async {
    if (state.track?.isExternal == true) {
      if (state.status != PlaybackStatus.playing &&
          state.status != PlaybackStatus.paused) {
        return;
      }
      final duration = state.durationMs > 0
          ? state.durationMs
          : fallbackPreviewDurationMs;
      state = state.copyWith(
        status: PlaybackStatus.completed,
        positionMs: duration,
        durationMs: duration,
      );
      return;
    }
    if (!state.canFinalize) {
      return;
    }
    await _finalizeCurrent(
      action: state.pendingAction ?? 'play',
      status: PlaybackStatus.completed,
      listenedMs: state.durationMs,
      pauseAudio: false,
    );
  }

  Future<void> _stopAudio() async {
    try {
      await _backend.stop();
    } catch (_) {
      // Stopping a failed or already-stopped backend is not an error.
    }
  }

  Future<void> _pauseAudio() async {
    try {
      await _backend.pause();
    } catch (_) {
      // Pausing a failed or already-paused backend is not an error.
    }
  }

  /// Start playing [track] from the beginning.
  Future<void> play(Track track, {String source = 'search'}) async {
    final requestId = ++_requestId;
    _completePendingStart();
    await _flushActivePlayback();
    if (requestId != _requestId) {
      return;
    }
    await _stopAudio();
    if (requestId != _requestId) {
      return;
    }
    final bool liked;
    if (track.isExternal) {
      liked = false;
    } else {
      try {
        liked = await ref.read(databaseProvider).isTrackLiked(track.trackId);
      } catch (_) {
        if (requestId != _requestId) {
          return;
        }
        state = PlayerState(
          track: track,
          source: source,
          startedAt: null,
          positionMs: 0,
          durationMs: 0,
          status: PlaybackStatus.error,
          eventRecorded: false,
          liked: false,
          pendingAction: null,
          sessionId: null,
          preview: null,
          errorMessage: 'Could not start playback',
        );
        return;
      }
    }
    if (requestId != _requestId) {
      return;
    }
    state = PlayerState(
      track: track,
      source: source,
      startedAt: null,
      positionMs: 0,
      durationMs: 0,
      status: PlaybackStatus.resolving,
      eventRecorded: false,
      liked: liked,
      pendingAction: null,
      sessionId: null,
      preview: null,
      errorMessage: null,
    );
    await _resolveAndStart(track, requestId);
  }

  Future<void> _flushActivePlayback() async {
    if (!state.canFinalize) {
      return;
    }
    await _finalizeCurrent(
      action: state.pendingAction ?? 'skip',
      status: PlaybackStatus.skipped,
      listenedMs: state.positionMs,
      pauseAudio: false,
    );
  }

  Future<PreviewInfo> _resolvePreview(Track track) async {
    if (!track.isExternal) {
      return ref.read(previewResolverProvider).resolve(track);
    }
    final previewUrl = track.previewUrl?.trim() ?? '';
    if (previewUrl.isEmpty) {
      throw const PreviewNotFound();
    }
    return PreviewInfo(
      trackName: track.trackName,
      artistName: track.trackArtist,
      previewUrl: previewUrl,
      artworkUrl100: track.artworkUrl100,
    );
  }

  Future<void> _resolveAndStart(Track track, int requestId) async {
    try {
      var preview = await _resolvePreview(track);
      if (requestId != _requestId) {
        return;
      }
      state = state.copyWith(
        status: PlaybackStatus.loading,
        preview: preview,
        errorMessage: null,
      );
      try {
        await _backend.load(preview.previewUrl);
      } catch (_) {
        if (requestId != _requestId) {
          return;
        }
        if (!track.isExternal || !track.trackId.startsWith('deezer:')) {
          rethrow;
        }
        preview = await ref
            .read(externalSearchProvider)
            .refreshDeezerPreview(track);
        if (requestId != _requestId) {
          return;
        }
        state = state.copyWith(preview: preview);
        await _backend.load(preview.previewUrl);
      }
      if (requestId != _requestId) {
        return;
      }
      final reported = _backend.duration;
      final durationMs = reported != null && reported.inMilliseconds > 0
          ? reported.inMilliseconds
          : fallbackPreviewDurationMs;
      state = state.copyWith(
        durationMs: durationMs,
        positionMs: 0,
        errorMessage: null,
      );
      final started = Completer<void>();
      _playStarted = started;
      await _backend.play();
      if (requestId != _requestId) {
        return;
      }
      await started.future;
    } on PreviewNotFound {
      if (requestId != _requestId) {
        return;
      }
      await _stopAudio();
      if (requestId != _requestId) {
        return;
      }
      state = state.copyWith(
        status: PlaybackStatus.error,
        errorMessage: 'Preview not available for this track',
      );
    } on PreviewServiceError catch (error) {
      if (requestId != _requestId) {
        return;
      }
      await _stopAudio();
      if (requestId != _requestId) {
        return;
      }
      state = state.copyWith(
        status: PlaybackStatus.error,
        errorMessage: error.message,
      );
    } catch (_) {
      if (requestId != _requestId) {
        return;
      }
      _completePendingStart();
      await _stopAudio();
      if (requestId != _requestId) {
        return;
      }
      state = state.copyWith(
        status: PlaybackStatus.error,
        errorMessage: 'Could not play preview',
      );
    }
  }

  /// Pause playback without writing a listening event.
  Future<void> pause() async {
    if (state.status != PlaybackStatus.playing) {
      return;
    }
    await _pauseAudio();
    if (state.status == PlaybackStatus.playing) {
      state = state.copyWith(status: PlaybackStatus.paused);
    }
  }

  /// Resume a paused preview without restarting the listen.
  Future<void> resume() async {
    if (state.status != PlaybackStatus.paused) {
      return;
    }
    try {
      await _backend.play();
      if (state.status == PlaybackStatus.paused) {
        state = state.copyWith(status: PlaybackStatus.playing);
      }
    } catch (_) {
      state = state.copyWith(
        status: PlaybackStatus.error,
        errorMessage: 'Could not play preview',
      );
    }
  }

  /// Skip the current track and record the listen.
  Future<void> skip() async {
    if (!state.canFinalize) {
      return;
    }
    await _finalizeCurrent(
      action: state.pendingAction ?? 'skip',
      status: PlaybackStatus.skipped,
      listenedMs: state.positionMs,
      pauseAudio: false,
    );
  }

  /// Dislike the current track, remove it from liked tracks and record it.
  Future<void> dislike() async {
    final track = state.track;
    if (track == null || track.isExternal) {
      return;
    }
    final db = ref.read(databaseProvider);
    if (state.liked) {
      await db.removeLikedTrack(track.trackId);
      state = state.copyWith(liked: false, pendingAction: null);
    }
    if (state.eventRecorded) {
      await _stopAudio();
      state = state.copyWith(status: PlaybackStatus.disliked);
      return;
    }
    if (!state.canFinalize) {
      return;
    }
    await _finalizeCurrent(
      action: 'dislike',
      status: PlaybackStatus.disliked,
      listenedMs: state.positionMs,
      pauseAudio: false,
    );
  }

  /// Toggle the liked state of the current track.
  Future<void> toggleLike() async {
    final track = state.track;
    if (track == null || track.isExternal) {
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
    if (state.status == PlaybackStatus.idle ||
        state.status == PlaybackStatus.resolving ||
        state.status == PlaybackStatus.loading ||
        state.status == PlaybackStatus.error) {
      return;
    }
    final requestId = ++_requestId;
    _completePendingStart();
    if (state.canFinalize) {
      await _finalizeCurrent(
        action: state.pendingAction ?? 'skip',
        status: PlaybackStatus.skipped,
        listenedMs: state.positionMs,
        pauseAudio: true,
      );
    } else {
      await _stopAudio();
    }
    if (requestId != _requestId) {
      return;
    }
    state = PlayerState(
      track: track,
      source: state.source,
      startedAt: null,
      positionMs: 0,
      durationMs: 0,
      status: PlaybackStatus.resolving,
      eventRecorded: false,
      liked: state.liked,
      pendingAction: 'replay',
      sessionId: null,
      preview: state.preview,
      errorMessage: null,
    );
    await _resolveAndStart(track, requestId);
  }

  /// Save a partial listen when the app is paused or closed.
  Future<void> savePartialOnPause() async {
    if (state.track?.isExternal == true) {
      if (state.status == PlaybackStatus.playing) {
        await _pauseAudio();
        if (state.status == PlaybackStatus.playing) {
          state = state.copyWith(status: PlaybackStatus.paused);
        }
      }
      return;
    }
    if (!state.canFinalize) {
      return;
    }
    await _finalizeCurrent(
      action: state.pendingAction ?? 'skip',
      status: PlaybackStatus.interrupted,
      listenedMs: state.positionMs,
      pauseAudio: true,
    );
  }

  /// Stop playback and clear the current track.
  void clear() {
    _requestId++;
    _completePendingStart();
    unawaited(_stopAudio());
    state = const PlayerState.idle();
  }

  Future<void> _finalizeCurrent({
    required String action,
    required PlaybackStatus status,
    required int listenedMs,
    required bool pauseAudio,
  }) async {
    final current = state;
    final track = current.track;
    final startedAt = current.startedAt;
    final sessionId = current.sessionId;
    if (track == null ||
        track.isExternal ||
        startedAt == null ||
        sessionId == null) {
      return;
    }
    final duration = current.durationMs > 0
        ? current.durationMs
        : fallbackPreviewDurationMs;
    final clampedMs = listenedMs.clamp(0, duration);
    final ratio = clampedMs / duration;
    state = current.copyWith(
      positionMs: clampedMs,
      durationMs: duration,
      status: status,
      eventRecorded: true,
    );
    final userId = ref.read(settingsProvider).userId;
    final recordFuture = ref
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
    if (pauseAudio) {
      await _pauseAudio();
    } else {
      await _stopAudio();
    }
    await recordFuture;
  }
}

/// Format milliseconds as m:ss.
String formatMilliseconds(int milliseconds) {
  final totalSeconds = milliseconds ~/ 1000;
  final minutes = totalSeconds ~/ 60;
  final seconds = totalSeconds % 60;
  return '$minutes:${seconds.toString().padLeft(2, '0')}';
}
