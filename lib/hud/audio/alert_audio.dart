import 'dart:async';

import 'package:audioplayers/audioplayers.dart';

import '../state/hud_data.dart';

/// Owns its players. Each play future completes when the entire sound has
/// finished, was stopped during disposal, or failed (with an error).
/// Each stop must cancel pending startup and playback and settle its play future.
/// Different sounds may play together.
abstract interface class AlertAudioSink {
  /// Applies to current playback and all later plays; does not start players.
  Future<void> setVolume(double volume);
  Future<void> playOverG();
  Future<void> playPullUp();
  Future<void> playAltitude();
  Future<void> playRwr();
  Future<void> playDeath();
  Future<void> stopOverG();
  Future<void> stopPullUp();
  Future<void> stopAltitude();
  Future<void> stopRwr();
  Future<void> stopDeath();
  Future<void> dispose();
}

/// Consumes current snapshots; pass null when stale. Active channels repeat
/// whole sounds. Clearing a condition, disabling audio or losing data lets the
/// current sound finish without repeating. The caller must call [dispose].
class AlertAudioController {
  AlertAudioController({AlertAudioSink? sink, this.onError}) {
    _sink = sink ?? _PlayerSink();
    _overG = _AlertChannel(_sink.playOverG, _sink.stopOverG, _reportError);
    _pullUp = _AlertChannel(
      _sink.playPullUp,
      _sink.stopPullUp,
      _reportError,
      onFinished: _updateAltitude,
    );
    _altitude = _AlertChannel(
      _sink.playAltitude,
      _sink.stopAltitude,
      _reportError,
    );
    _rwr = _AlertChannel(_sink.playRwr, _sink.stopRwr, _reportError);
    _death = _AlertChannel(
      _sink.playDeath,
      _sink.stopDeath,
      _reportError,
      repeat: false,
    );
  }

  late final AlertAudioSink _sink;
  final void Function()? onError;
  late final _AlertChannel _overG;
  late final _AlertChannel _pullUp;
  late final _AlertChannel _altitude;
  late final _AlertChannel _rwr;
  late final _AlertChannel _death;
  bool _disposed = false;
  bool _altitudeWanted = false;
  Future<void>? _disposeFuture;

  void _reportError() {
    try {
      onError?.call();
    } catch (_) {
      // Application callbacks must not interrupt cleanup.
    }
  }

  void setVolume(double volume) {
    if (_disposed || !volume.isFinite || volume < 0 || volume > 1) return;
    unawaited(_sink.setVolume(volume).catchError((Object _) => _reportError()));
  }

  void update(
    HudData? data, {
    required bool enabled,
    bool overGEnabled = true,
    bool pullUpEnabled = true,
    bool altitudeEnabled = true,
    bool rwrEnabled = true,
  }) {
    if (_disposed) return;
    final flight =
        enabled && data != null && data.allowed && !data.quantumTraveling;
    final altitude = data?.altitude;
    final verticalSpeed = data?.speed;
    final totalSpeed = data?.speedMetersPerSecond;
    _rwr.update(
      enabled &&
          rwrEnabled &&
          data != null &&
          data.allowed &&
          data.incomingMissile,
    );
    _overG.update(flight && overGEnabled && data.highG);
    final pullUp =
        flight &&
        pullUpEnabled &&
        altitude != null &&
        altitude < 3000 &&
        verticalSpeed != null &&
        verticalSpeed < -30 &&
        totalSpeed != null &&
        totalSpeed.isFinite &&
        totalSpeed > 100 &&
        data.landingSoon;
    _pullUp.update(pullUp);
    _altitudeWanted =
        flight &&
        altitudeEnabled &&
        !pullUp &&
        altitude != null &&
        altitude < 5000 &&
        verticalSpeed != null &&
        verticalSpeed < -100;
    _updateAltitude();
  }

  void _updateAltitude() {
    if (!_disposed) _altitude.update(_altitudeWanted && !_pullUp.running);
  }

  /// Play once for a discrete death event, independently of the flight alerts.
  void playDeath() {
    if (_disposed) return;
    _death.update(false);
    _death.update(true);
  }

  void clearDeath() => _death.update(false);

  /// Prepare the one-shot MP3 while the Flutter host is still visible.
  Future<void> prepareDeath() async {
    if (_disposed || _sink is! _PlayerSink) return;
    try {
      await _sink.prepareDeath();
    } catch (_) {
      // A later playback can retry with a fresh source.
      _reportError();
    }
  }

  Future<void> dispose() {
    if (_disposeFuture case final future?) return future;
    _disposed = true;
    final overGDone = _overG.close();
    final pullUpDone = _pullUp.close();
    final altitudeDone = _altitude.close();
    final rwrDone = _rwr.close();
    final deathDone = _death.close();
    return _disposeFuture = () async {
      await Future.wait([
        overGDone,
        pullUpDone,
        altitudeDone,
        rwrDone,
        deathDone,
      ]);
      try {
        await _sink.dispose();
      } catch (_) {
        _reportError();
      }
    }();
  }
}

/// One outstanding complete play per channel, including while its condition
/// is temporarily false. All alerts use this same state machine.
class _AlertChannel {
  _AlertChannel(
    this._play,
    this._stop,
    this._onError, {
    this.onFinished,
    this.repeat = true,
  });

  final Future<void> Function() _play;
  final Future<void> Function() _stop;
  final void Function() _onError;
  final void Function()? onFinished;
  final bool repeat;
  bool _active = false;
  bool _closed = false;
  bool _running = false;
  bool get running => _running;
  bool _failedStop = false;
  int _activation = 0;
  Future<void> _done = Future.value();
  Completer<void>? _pause;

  void update(bool active) {
    if (_closed || _failedStop || active == _active) return;
    _active = active;
    if (!active) {
      _wake();
      return;
    }
    _activation++;
    if (!_running) {
      _running = true;
      _done = _run();
    }
  }

  void _wake() {
    final pause = _pause;
    if (pause != null && !pause.isCompleted) pause.complete();
  }

  Future<void> _run() async {
    try {
      while (_active && !_closed) {
        final activation = _activation;
        try {
          await _play();
        } catch (_) {
          _onError();
          // A stream/startup failure does not guarantee playback stopped.
          try {
            await _stop();
          } catch (_) {
            _failedStop = true;
            _onError();
            return;
          }
          // Avoid a hot error loop. A new activation may try again.
          if (activation == _activation) return;
          continue;
        }
        if (!_active || _closed || (!repeat && activation == _activation)) {
          break;
        }
        // Bound repetitions even if a faulty sink completes immediately.
        final pause = _pause = Completer<void>();
        final timer = Timer(const Duration(milliseconds: 50), _wake);
        try {
          await pause.future;
        } finally {
          timer.cancel();
          if (identical(_pause, pause)) _pause = null;
        }
      }
    } finally {
      _running = false;
      onFinished?.call();
    }
  }

  Future<void> close() async {
    _closed = true;
    _active = false;
    _wake();
    try {
      await _stop();
    } catch (_) {
      _onError();
    }
    await _done;
  }
}

/// Players are created only when an alert actually starts.
class _PlayerSink implements AlertAudioSink {
  final AudioCache _cache = AudioCache(prefix: 'asset/audio/');
  late final _PlayerLane _overG = _PlayerLane(_cache, 'over-g.wav');
  late final _PlayerLane _pullUp = _PlayerLane(_cache, 'pull-up.wav');
  late final _PlayerLane _altitude = _PlayerLane(_cache, 'altitude.wav');
  late final _PlayerLane _rwr = _PlayerLane(_cache, 'rwr.wav');
  late final _PlayerLane _death = _PlayerLane(
    _cache,
    'die_voice.mp3',
    keepSource: true,
  );

  Future<void> prepareDeath() => _death.prepare();

  @override
  Future<void> setVolume(double volume) => Future.wait([
    _overG.setVolume(volume),
    _pullUp.setVolume(volume),
    _altitude.setVolume(volume),
    _rwr.setVolume(volume),
    _death.setVolume(volume),
  ]);

  @override
  Future<void> playOverG() => _overG.play();
  @override
  Future<void> playPullUp() => _pullUp.play();
  @override
  Future<void> playAltitude() => _altitude.play();
  @override
  Future<void> playRwr() => _rwr.play();
  @override
  Future<void> playDeath() => _death.play();
  @override
  Future<void> stopOverG() => _overG.stop();
  @override
  Future<void> stopPullUp() => _pullUp.stop();
  @override
  Future<void> stopAltitude() => _altitude.stop();
  @override
  Future<void> stopRwr() => _rwr.stop();
  @override
  Future<void> stopDeath() => _death.stop();

  @override
  Future<void> dispose() async {
    try {
      await Future.wait([
        _overG.dispose(),
        _pullUp.dispose(),
        _altitude.dispose(),
        _rwr.dispose(),
        _death.dispose(),
      ]);
    } finally {
      await _cache.clearAll();
    }
  }
}

class _PlayerLane {
  _PlayerLane(this._cache, this._asset, {this.keepSource = false});

  final AudioCache _cache;
  final String _asset;
  final bool keepSource;
  AudioPlayer? _player;
  Future<void>? _preparation;
  Completer<void>? _completion;
  int _generation = 0;
  double _volume = 1;
  Future<void> _volumeQueue = Future.value();

  Future<void> setVolume(double volume) {
    _volume = volume;
    final player = _player;
    if (player == null) return Future.value();
    final operation = _volumeQueue.then((_) => player.setVolume(volume));
    _volumeQueue = operation.catchError((Object _) {});
    return operation;
  }

  Future<void> prepare() => _preparation ??= _prepare(_generation);

  Future<void> _prepare(int generation) async {
    try {
      await _cache.loadPath(_asset);
      if (generation != _generation) return;
      final player = _player ??= AudioPlayer()..audioCache = _cache;
      await setVolume(_volume);
      if (generation != _generation) return;
      await player.setReleaseMode(ReleaseMode.stop);
      if (generation != _generation) return;
      await player.setSource(AssetSource(_asset));
    } catch (_) {
      _preparation = null;
      rethrow;
    }
  }

  Future<void> play() async {
    final generation = _generation;
    if (keepSource) {
      await prepare();
    } else {
      await _preparePlayback(generation);
    }
    if (generation != _generation) return;
    final player = _player!;

    await _playPrepared(player, generation);
  }

  Future<void> _preparePlayback(int generation) async {
    // Load before player creation to avoid an unobserved initialization error
    // if the asset is missing.
    await _cache.loadPath(_asset);
    if (generation != _generation) return;
    final player = _player ??= AudioPlayer()..audioCache = _cache;
    await setVolume(_volume);
    if (generation != _generation) return;
    await player.setReleaseMode(ReleaseMode.release);
  }

  Future<void> _playPrepared(AudioPlayer player, int generation) async {
    final completion = _completion = Completer<void>();
    // Observe event errors immediately, even before player.play() returns.
    final result = completion.future.then<(Object, StackTrace)?>(
      (_) => null,
      onError: (Object error, StackTrace stack) => (error, stack),
    );
    final events = player.eventStream.listen(
      (event) {
        if (event.eventType == AudioEventType.complete &&
            !completion.isCompleted) {
          completion.complete();
        }
      },
      onError: (Object error, StackTrace stack) {
        if (!completion.isCompleted) completion.completeError(error, stack);
      },
      onDone: () {
        if (!completion.isCompleted) {
          completion.completeError(StateError('Audio event stream closed'));
        }
      },
    );
    try {
      if (keepSource) {
        await player.resume();
      } else {
        await player.play(AssetSource(_asset));
      }
      if (generation != _generation) {
        // A native resume may have raced the first stop.
        await player.stop();
      }
      final failure = await result;
      if (failure != null) Error.throwWithStackTrace(failure.$1, failure.$2);
    } finally {
      if (identical(_completion, completion)) _completion = null;
      await events.cancel();
    }
  }

  Future<void> stop() async {
    _generation++;
    final completion = _completion;
    if (completion != null && !completion.isCompleted) completion.complete();
    if (keepSource) {
      final preparation = _preparation;
      _preparation = null;
      await preparation?.catchError((Object _) {});
      await _player?.release();
    } else {
      await _player?.stop();
    }
  }

  Future<void> dispose() async {
    await _volumeQueue;
    await _player?.dispose();
  }
}
