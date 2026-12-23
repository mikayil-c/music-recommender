import 'dart:async';

import 'package:music_recommender/player.dart';

/// Deterministic in-memory [AudioBackend] used only by tests.
class FakeAudioBackend implements AudioBackend {
  final StreamController<Duration> _positionController =
      StreamController<Duration>.broadcast(sync: true);
  final StreamController<AudioBackendState> _stateController =
      StreamController<AudioBackendState>.broadcast(sync: true);

  Duration? reportedDuration = const Duration(seconds: 30);
  bool failOnLoad = false;
  bool failOnPlay = false;
  final Set<String> failingLoadUrls = <String>{};
  int loadCount = 0;
  int playCount = 0;
  int pauseCount = 0;
  int stopCount = 0;
  final List<String> loadedUrls = <String>[];

  @override
  Future<void> load(String url) async {
    loadCount++;
    loadedUrls.add(url);
    if (failOnLoad || failingLoadUrls.contains(url)) {
      throw StateError('load failed');
    }
  }

  @override
  Future<void> play() async {
    playCount++;
    if (failOnPlay) {
      throw StateError('play failed');
    }
    _stateController.add(AudioBackendState.playing);
  }

  @override
  Future<void> pause() async {
    pauseCount++;
    _stateController.add(AudioBackendState.paused);
  }

  @override
  Future<void> stop() async {
    stopCount++;
  }

  @override
  Stream<Duration> get positionStream => _positionController.stream;

  @override
  Duration? get duration => reportedDuration;

  @override
  Stream<AudioBackendState> get stateStream => _stateController.stream;

  void emitPosition(Duration position) {
    _positionController.add(position);
  }

  void emitCompleted() {
    _stateController.add(AudioBackendState.completed);
  }

  @override
  Future<void> dispose() async {
    await _positionController.close();
    await _stateController.close();
  }
}
