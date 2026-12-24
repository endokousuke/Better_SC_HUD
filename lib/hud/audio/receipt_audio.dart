import 'dart:async';
import 'dart:collection';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A sink owns its player. [play] completes only after the whole sentence
/// finishes or disposal stops it. [dispose] must stop and settle active plays.
abstract interface class ReceiptAudioSink {
  Future<void> play(BigInt amount);
  Future<void> setVolume(double volume);
  Future<void> dispose();
}

/// Serial game UEC receipt announcements. Automatic announcements start
/// disabled. Original clips say “支付宝到账…元”: this is only a
/// game simulation, not an actual payment or an official Alipay feature.
class ReceiptAudioController {
  ReceiptAudioController({ReceiptAudioSink? sink, this.onError})
    : _sink = sink ?? _ReceiptPlayerSink();

  final ReceiptAudioSink _sink;
  final void Function()? onError;
  final _pending = Queue<({BigInt amount, bool demo})>();
  bool _enabled = false;
  bool _disposed = false;
  bool _running = false;
  Future<void> _drained = Future<void>.value();
  Future<void> _volumes = Future<void>.value();
  Future<void>? _disposeFuture;

  void _reportError() {
    try {
      onError?.call();
    } catch (_) {
      // Client callbacks must not break the queue or cleanup.
    }
  }

  /// Disabling discards pending automatic announcements.
  void setEnabled(bool value) {
    if (_disposed || _enabled == value) return;
    _enabled = value;
    if (!value) _pending.removeWhere((receipt) => !receipt.demo);
  }

  /// Discard queued announcements when the balance becomes unavailable.
  /// The current announcement can finish.
  void clearPending() => _pending.clear();

  void clearPendingDemos() => _pending.removeWhere((receipt) => receipt.demo);

  /// Invalid values are ignored. Valid values apply to active playback too.
  void setVolume(double value) {
    if (_disposed || !value.isFinite || value < 0 || value > 1) return;
    _volumes = _volumes.then((_) async {
      try {
        await _sink.setVolume(value);
      } catch (_) {
        _reportError();
      }
    });
  }

  /// Queues a positive amount. Manual demos bypass the automatic sound switch.
  void announce(BigInt value, {bool demo = false}) {
    if (_disposed || (!_enabled && !demo) || value <= BigInt.zero) return;
    _pending.addLast((amount: value, demo: demo));
    if (!_running) {
      _running = true;
      _drained = Future<void>.microtask(_drain);
    }
  }

  Future<void> _drain() async {
    try {
      while (!_disposed && _pending.isNotEmpty) {
        final receipt = _pending.removeFirst();
        try {
          await _sink.play(receipt.amount);
        } catch (_) {
          if (!_disposed) _reportError();
        }
      }
    } finally {
      _running = false;
    }
  }

  /// Stops active playback and awaits the sink and all outstanding operations.
  Future<void> dispose() {
    if (_disposeFuture case final future?) return future;
    _disposed = true;
    _enabled = false;
    _pending.clear();
    return _disposeFuture = () async {
      await _volumes;
      try {
        await _sink.dispose();
      } catch (_) {
        _reportError();
      }
      await _drained;
    }();
  }
}

/// Converts 1–12 digits to conventional Chinese units. Larger integers are
/// spoken digit by digit, without converting to a fixed-width number.
@visibleForTesting
List<String> receiptAudioTokens(BigInt amount) {
  if (amount <= BigInt.zero) throw ArgumentError.value(amount, 'amount');
  final digits = amount.toString();
  final result = <String>['prefix_daozhang'];
  if (digits.length > 12) {
    result.addAll(digits.codeUnits.map((digit) => 'd${digit - 48}'));
  } else {
    var remaining = int.parse(digits);
    final groups = <int>[];
    while (remaining > 0) {
      groups.add(remaining % 10000);
      remaining ~/= 10000;
    }
    var missingGroup = false;
    const largeUnits = ['', 'u10000', 'u100000000'];
    const smallUnits = ['', 'u10', 'u100', 'u1000'];
    const powers = [1, 10, 100, 1000];
    for (var index = groups.length - 1; index >= 0; index--) {
      final group = groups[index];
      if (group == 0) {
        missingGroup = true;
        continue;
      }
      if (result.length > 1 && (missingGroup || group < 1000)) {
        result.add('d0');
      }
      var zeroPending = false;
      var sectionHasDigit = false;
      for (var position = 3; position >= 0; position--) {
        final digit = group ~/ powers[position] % 10;
        if (digit == 0) {
          if (sectionHasDigit) zeroPending = true;
          continue;
        }
        if (zeroPending) result.add('d0');
        zeroPending = false;
        // Only omit the initial 一 in 十... at the beginning of the number.
        if (!(position == 1 && digit == 1 && result.length == 1)) {
          result.add('d$digit');
        }
        if (position > 0) result.add(smallUnits[position]);
        sectionHasDigit = true;
      }
      if (index > 0) result.add(largeUnits[index]);
      missingGroup = false;
    }
  }
  return result..add('yuan');
}

/// Loads and assembles compatible mono 16-bit PCM WAV clips into a WAV.
@visibleForTesting
class ReceiptClipAssembler {
  ReceiptClipAssembler({AssetBundle? bundle}) : _bundle = bundle ?? rootBundle;
  final AssetBundle _bundle;
  final Map<String, _Clip> _cache = {};

  Future<Uint8List> build(BigInt amount) async {
    final tokens = receiptAudioTokens(amount);
    final clips = <_Clip>[];
    for (final token in tokens) {
      var clip = _cache[token];
      if (clip == null) {
        final data = await _bundle.load('asset/audio/receipt/$token.wav');
        clip = _Clip.parse(data);
        _cache[token] = clip;
      }
      if (clips.isNotEmpty && clip.rate != clips.first.rate) {
        throw const FormatException('Inconsistent WAV sample rates');
      }
      clips.add(clip);
    }
    final rate = clips.first.rate;
    int silence(double seconds) => (rate * seconds).round() * 2;
    final parts = <Uint8List>[Uint8List(silence(0.060))];
    for (var i = 0; i < clips.length; i++) {
      if (i > 0) {
        final seconds = i == 1 ? 0.040 : (tokens[i] == 'yuan' ? 0.022 : 0.016);
        parts.add(Uint8List(silence(seconds)));
      }
      parts.add(clips[i].pcm);
    }
    parts.add(Uint8List(silence(0.200)));
    final size = parts.fold<int>(0, (sum, part) => sum + part.length);
    if (size > 0xffffffff - 36) throw StateError('WAV is too large');
    final wav = Uint8List(44 + size);
    final header = ByteData.sublistView(wav);
    void tag(int offset, String value) => wav.setAll(offset, value.codeUnits);
    tag(0, 'RIFF');
    header.setUint32(4, 36 + size, Endian.little);
    tag(8, 'WAVE');
    tag(12, 'fmt ');
    header.setUint32(16, 16, Endian.little);
    header.setUint16(20, 1, Endian.little);
    header.setUint16(22, 1, Endian.little);
    header.setUint32(24, rate, Endian.little);
    header.setUint32(28, rate * 2, Endian.little);
    header.setUint16(32, 2, Endian.little);
    header.setUint16(34, 16, Endian.little);
    tag(36, 'data');
    header.setUint32(40, size, Endian.little);
    var offset = 44;
    for (final part in parts) {
      wav.setRange(offset, offset + part.length, part);
      offset += part.length;
    }
    return wav;
  }
}

class _Clip {
  _Clip(this.rate, this.pcm);
  final int rate;
  final Uint8List pcm;

  factory _Clip.parse(ByteData data) {
    final bytes = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
    String tag(int offset) => String.fromCharCodes(bytes, offset, offset + 4);
    if (bytes.length < 12 || tag(0) != 'RIFF' || tag(8) != 'WAVE') {
      throw const FormatException('Invalid WAV header');
    }
    int? format, channels, rate, bits;
    Uint8List? pcm;
    var offset = 12;
    while (offset + 8 <= bytes.length) {
      final id = tag(offset);
      final size = data.getUint32(offset + 4, Endian.little);
      final start = offset + 8;
      if (size > bytes.length - start) {
        throw const FormatException('Truncated WAV chunk');
      }
      if (id == 'fmt ') {
        if (size < 16) throw const FormatException('Invalid WAV format');
        format = data.getUint16(start, Endian.little);
        channels = data.getUint16(start + 2, Endian.little);
        rate = data.getUint32(start + 4, Endian.little);
        bits = data.getUint16(start + 14, Endian.little);
      } else if (id == 'data') {
        pcm = Uint8List.sublistView(bytes, start, start + size);
      }
      offset = start + size + (size.isOdd ? 1 : 0);
    }
    if (format != 1 ||
        channels != 1 ||
        bits != 16 ||
        rate == null ||
        rate == 0 ||
        pcm == null ||
        pcm.length.isOdd) {
      throw const FormatException('Expected mono 16-bit PCM WAV');
    }
    return _Clip(rate, pcm);
  }
}

class _ReceiptPlayerSink implements ReceiptAudioSink {
  final ReceiptClipAssembler _assembler = ReceiptClipAssembler();
  AudioPlayer? _player;
  bool _closed = false;
  double _volume = 1;
  Completer<void>? _completion;
  Completer<void>? _setup;
  Completer<void>? _finished;
  Future<void>? _disposeFuture;
  Future<void> _volumeOperations = Future<void>.value();
  bool _unusable = false;

  @override
  Future<void> setVolume(double volume) {
    _volume = volume;
    final player = _player;
    if (player == null || _closed) return Future<void>.value();
    final operation = _volumeOperations.then((_) => player.setVolume(volume));
    _volumeOperations = operation.catchError((Object _) {});
    return operation;
  }

  @override
  Future<void> play(BigInt amount) async {
    if (_closed) return;
    if (_unusable) throw StateError('Receipt player could not be stopped');
    final finished = _finished = Completer<void>();
    final setup = _setup = Completer<void>();
    StreamSubscription<AudioEvent>? subscription;
    try {
      final bytes = await _assembler.build(amount);
      if (_closed) return;
      final player = _player ??= AudioPlayer();
      await setVolume(_volume);
      if (_closed) return;
      await player.setReleaseMode(ReleaseMode.release);
      if (_closed) return;
      await player.setSource(BytesSource(bytes, mimeType: 'audio/wav'));
      if (_closed) return;
      final completion = _completion = Completer<void>();
      // Attach an error handler immediately; events can arrive during resume.
      unawaited(
        completion.future.then<void>(
          (_) {},
          onError: (Object _, StackTrace _) {},
        ),
      );
      subscription = player.eventStream.listen(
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
      await player.resume();
      if (!setup.isCompleted) setup.complete();
      await completion.future;
    } catch (_) {
      // An event/start failure can leave playback running; never start the next
      // sentence unless stopping the previous one succeeded.
      if (!_closed && _player != null) {
        try {
          await _player!.stop();
        } catch (_) {
          _unusable = true;
        }
      }
      rethrow;
    } finally {
      if (!setup.isCompleted) setup.complete();
      _completion = null;
      try {
        await subscription?.cancel();
      } finally {
        if (!finished.isCompleted) finished.complete();
      }
    }
  }

  @override
  Future<void> dispose() {
    if (_disposeFuture case final future?) return future;
    _closed = true;
    final completion = _completion;
    if (completion != null && !completion.isCompleted) completion.complete();
    return _disposeFuture = () async {
      await _setup?.future;
      await _volumeOperations;
      final player = _player;
      try {
        await player?.stop();
      } finally {
        await _finished?.future;
        await player?.dispose();
      }
    }();
  }
}
