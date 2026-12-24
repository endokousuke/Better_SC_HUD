import 'dart:async';

import 'hud_data.dart';

/// Tracks real balances, transient change indicators and the manual demo.
class HudBalanceState {
  HudBalanceState({
    required this._announce,
    required this._onChanged,
    required this._onOverlayChanged,
    required this._invalidateOverlay,
  });

  final void Function(BigInt, {bool demo}) _announce;
  final void Function() _onChanged;
  final void Function() _onOverlayChanged;
  final void Function() _invalidateOverlay;
  Timer? _balanceTimer;
  BigInt? _balance;
  EarningsSession? _earnings;
  BigInt? _balanceChange;
  static final BigInt _scriptAmount = BigInt.from(90000000);
  bool _scriptOffset = false;
  bool _scriptRunning = false;
  BigInt? _scriptChange;
  Timer? _scriptChangeTimer;
  Timer? _scriptResetTimer;

  BigInt? get displayBalance => _balance == null
      ? null
      : _balance! + (_scriptOffset ? _scriptAmount : BigInt.zero);
  BigInt? get change => _scriptChange ?? _balanceChange;

  BigInt? get net => _balance == null ? null : _earnings?.net;
  BigInt? get lastHour => _balance == null ? null : _earnings?.lastHour;

  void update(BigInt? next, Duration now) {
    if (next != null) {
      final session = _earnings ??= EarningsSession(next);
      session.update(next, now);
    }
    if (next == null) {
      _cancelChanges();
    } else if (_balance != null && _balance != next) {
      final change = next - _balance!;
      if (change > BigInt.zero) _announce(change);
      if (!_scriptRunning) {
        _balanceChange = change;
        _balanceTimer?.cancel();
        _invalidateOverlay();
        _balanceTimer = Timer(const Duration(seconds: 5), () {
          _balanceChange = null;
          _onChanged();
          _onOverlayChanged();
        });
      }
    }
    _balance = next;
  }

  void triggerDemo() {
    if (_balance == null) return;
    _scriptResetTimer?.cancel();
    _scriptChangeTimer?.cancel();
    _balanceTimer?.cancel();
    _balanceChange = null;
    _scriptOffset = true;
    _scriptRunning = true;
    _scriptChange = _scriptAmount;
    _onChanged();
    _announce(_scriptAmount, demo: true);
    _onOverlayChanged();
    _scriptChangeTimer = Timer(const Duration(seconds: 5), () {
      _scriptChange = null;
      _onChanged();
      _onOverlayChanged();
    });
    _scriptResetTimer = Timer(const Duration(seconds: 7), () {
      _scriptOffset = false;
      _scriptChange = -_scriptAmount;
      _onChanged();
      _onOverlayChanged();
      _scriptChangeTimer = Timer(const Duration(seconds: 5), () {
        _scriptChange = null;
        _scriptRunning = false;
        _onChanged();
        _onOverlayChanged();
      });
    });
  }

  void resetSession() => _earnings = null;

  void _cancelChanges() {
    cancelDemo();
    _balanceTimer?.cancel();
    _balanceChange = null;
  }

  void cancelDemo() {
    _scriptResetTimer?.cancel();
    _scriptChangeTimer?.cancel();
    _scriptOffset = false;
    _scriptRunning = false;
    _scriptChange = null;
  }

  void dispose() => _cancelChanges();
}
