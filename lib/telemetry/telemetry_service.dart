import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:grpc/grpc.dart';

import 'protocol.dart';
import 'telemetry_frame.dart';
import 'telemetry_source.dart';

export 'telemetry_frame.dart';

enum TelemetryStatus {
  disconnected,
  connecting,
  connected,
  unauthenticated,
  stale,
  error,
}

/// Owns the connection and retains the passphrase only while retrying.
class TelemetryService extends ChangeNotifier {
  TelemetryService({
    TelemetrySessionFactory? sessionFactory,
    this.staleAfter = const Duration(seconds: 3),
    this.retryInitial = const Duration(seconds: 1),
    this.retryMaximum = const Duration(seconds: 30),
  }) : assert(staleAfter > Duration.zero),
       assert(retryInitial > Duration.zero),
       assert(retryMaximum >= retryInitial),
       _factory = sessionFactory ?? GrpcTelemetrySession.new;

  final TelemetrySessionFactory _factory;
  final Duration staleAfter;
  final Duration retryInitial;
  final Duration retryMaximum;
  TelemetryFrame? frame;
  TelemetryStatus status = TelemetryStatus.disconnected;
  String? errorMessage;

  String? _passphrase;
  TelemetrySession? _session;
  StreamSubscription<DecodedTelemetry>? _subscription;
  Timer? _timer;
  Timer? _retry;
  BigInt? _sequence;
  int _generation = 0;
  int _failures = 0;
  bool _hasConnected = false;
  bool _disposed = false;

  Future<void> connect(String passphrase) async {
    if (_disposed) throw StateError('TelemetryService is disposed');
    final generation = ++_generation;
    _passphrase = null;
    final cleanup = _release();
    frame = null;
    errorMessage = null;
    status = TelemetryStatus.connecting;
    notifyListeners();
    await cleanup;
    if (!_active(generation)) return;
    if (passphrase.isEmpty ||
        passphrase.length > 128 ||
        !RegExp(r'^[\x20-\x7e]+$').hasMatch(passphrase)) {
      status = TelemetryStatus.unauthenticated;
      errorMessage = '通行短语无效，请从游戏中重新复制。';
      notifyListeners();
      return;
    }
    _passphrase = passphrase;
    _failures = 0;
    _hasConnected = false;
    _start(generation);
  }

  bool _active(int generation) => !_disposed && generation == _generation;

  void _start(int generation) {
    if (!_active(generation) || _passphrase == null) return;
    status = TelemetryStatus.connecting;
    errorMessage = null;
    notifyListeners();
    if (!_active(generation)) return;
    try {
      final session = _factory(_passphrase!);
      _session = session;
      _sequence = null;
      _subscription = session.frames.listen(
        (value) => _onFrame(generation, value),
        onError: (Object error, StackTrace stack) =>
            _onFailure(generation, error),
        onDone: () => _onFailure(generation, null),
        cancelOnError: true,
      );
      _armStale(generation);
    } catch (_) {
      _onFailure(generation, null);
    }
  }

  void _onFrame(int generation, DecodedTelemetry value) {
    if (!_active(generation)) return;
    if (_sequence != null && value.sequence <= _sequence!) return;
    _sequence = value.sequence;
    _failures = 0;
    _hasConnected = true;
    frame = value.frame;
    status = TelemetryStatus.connected;
    errorMessage = null;
    _armStale(generation);
    notifyListeners();
  }

  void _armStale(int generation) {
    _timer?.cancel();
    _timer = Timer(staleAfter, () {
      if (!_active(generation)) return;
      frame = null;
      if (!_hasConnected) {
        _passphrase = null;
        status = TelemetryStatus.error;
        errorMessage = '未收到遥测数据，请检查游戏是否开启及通行短语。';
        unawaited(_release());
        notifyListeners();
        return;
      }
      status = TelemetryStatus.stale;
      errorMessage = '遥测超时或序列号停止更新，正在重连。';
      notifyListeners();
      if (_active(generation)) _scheduleRetry(generation);
    });
  }

  void _onFailure(int generation, Object? error) {
    if (!_active(generation)) return;
    frame = null;
    if (error is GrpcError && error.code == StatusCode.unauthenticated) {
      _passphrase = null;
      status = TelemetryStatus.unauthenticated;
      errorMessage = '认证被拒绝，请从游戏中重新复制通行短语。';
      unawaited(_release());
      notifyListeners();
      return;
    }
    if (!_hasConnected) {
      _passphrase = null;
      status = TelemetryStatus.error;
      errorMessage = '连接失败，请检查游戏是否开启及通行短语。';
      unawaited(_release());
      notifyListeners();
      return;
    }
    status = TelemetryStatus.error;
    errorMessage = '遥测连接中断，正在重试。';
    notifyListeners();
    if (_active(generation)) _scheduleRetry(generation);
  }

  void _scheduleRetry(int generation) {
    final cleanup = _release();
    final factor = 1 << (_failures.clamp(0, 20));
    _failures++;
    final micros = (retryInitial.inMicroseconds * factor).clamp(
      0,
      retryMaximum.inMicroseconds,
    );
    _retry = Timer(Duration(microseconds: micros), () async {
      await cleanup;
      if (_active(generation)) _start(generation);
    });
  }

  Future<void> _release() async {
    _timer?.cancel();
    _timer = null;
    _retry?.cancel();
    _retry = null;
    final subscription = _subscription;
    final session = _session;
    _subscription = null;
    _session = null;
    _sequence = null;
    try {
      // Start both before awaiting: cancel may wait on the channel.
      final close = session?.close();
      await subscription?.cancel();
      await close;
    } catch (_) {
      // Errors from transport cleanup can contain metadata; never expose them.
    }
  }

  Future<void> disconnect() async {
    if (_disposed) return;
    ++_generation;
    _passphrase = null;
    final cleanup = _release();
    frame = null;
    status = TelemetryStatus.disconnected;
    errorMessage = null;
    notifyListeners();
    await cleanup;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    ++_generation;
    _passphrase = null;
    frame = null;
    unawaited(_release());
    super.dispose();
  }
}
