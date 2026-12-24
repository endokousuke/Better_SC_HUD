import 'dart:collection';

typedef StoppingEstimate = ({double seconds, double meters});
typedef _SpeedSample = ({Duration time, double speed});

/// Estimates stopping time and distance assuming the current braking continues.
class StoppingTracker {
  static const _window = Duration(seconds: 1);
  static const _confirmation = Duration(seconds: 2);
  static const _minimumFitSpan = Duration(milliseconds: 500);
  static const _steadyTimeout = Duration(milliseconds: 350);
  static const maxSampleGap = Duration(milliseconds: 500);
  // Ignore small speed jitter when detecting direction changes and plateaus.
  static const _speedTolerance = 0.05; // m/s
  static const _minimumDeceleration = 0.1; // m/s²

  final _samples = Queue<_SpeedSample>();
  _SpeedSample? _low;
  Duration? _brakingSince;
  StoppingEstimate? estimate;

  void reset() {
    _samples.clear();
    _low = null;
    _brakingSince = null;
    estimate = null;
  }

  void sample(Duration now, double? speed) {
    if (speed == null || !speed.isFinite || speed <= 0) {
      reset();
      return;
    }
    final current = (time: now, speed: speed);
    if (_samples.isEmpty) {
      _restart(current);
      return;
    }
    final previous = _samples.last;
    final low = _low!;
    final gap = now - previous.time;
    if (gap <= Duration.zero ||
        gap >= maxSampleGap ||
        speed > low.speed + _speedTolerance ||
        now - low.time >= _steadyTimeout) {
      _restart(current);
      return;
    }
    if (speed < low.speed - _speedTolerance) {
      _brakingSince ??= low.time;
      _low = current;
    }

    _samples.add(current);
    while (now - _samples.first.time > _window) {
      _samples.removeFirst();
    }
    if (_samples.length < 3 || now - _samples.first.time < _minimumFitSpan) {
      estimate = null;
      return;
    }
    final deceleration = _fitDeceleration(now, speed);
    if (!deceleration.isFinite || deceleration < _minimumDeceleration) {
      _restart(current);
      return;
    }
    final since = _brakingSince;
    if (since == null || now - since < _confirmation) return;

    final seconds = speed / deceleration;
    final meters = speed * seconds / 2;
    estimate = seconds.isFinite && meters.isFinite
        ? (seconds: seconds, meters: meters)
        : null;
  }

  void _restart(_SpeedSample sample) {
    reset();
    _samples.add(sample);
    _low = sample;
  }

  double _fitDeceleration(Duration now, double speed) {
    // Use times and speeds relative to the newest sample for numerical stability.
    var sumTime = 0.0;
    var sumSpeed = 0.0;
    var sumTimeSquared = 0.0;
    var sumTimeSpeed = 0.0;
    for (final sample in _samples) {
      final time =
          (sample.time - now).inMicroseconds / Duration.microsecondsPerSecond;
      final relativeSpeed = sample.speed - speed;
      sumTime += time;
      sumSpeed += relativeSpeed;
      sumTimeSquared += time * time;
      sumTimeSpeed += time * relativeSpeed;
    }
    final count = _samples.length;
    return -(sumTimeSpeed - sumTime * sumSpeed / count) /
        (sumTimeSquared - sumTime * sumTime / count);
  }
}
