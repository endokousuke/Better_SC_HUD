import 'dart:collection';

/// Whether a reading is unavailable, being tracked, or being replenished.
enum VitalsStatus { unavailable, tracking, replenishing }

/// Immutable result of a single sampling operation.
class VitalsReading {
  const VitalsReading({
    required this.status,
    required this.percentage,
    required this.decreasePerMinute,
    required this.timeToTenPercent,
  });

  final VitalsStatus status;

  /// Current value in percent, or null when the input is unavailable.
  final double? percentage;

  /// Average decrease in percentage points per minute, or null if unknown
  /// or replenishing. Zero means the window shows no decrease.
  final double? decreasePerMinute;

  /// Estimated time to 10%, rounded up to whole minutes; null if unknown.
  /// At or below 10%, this is zero even while replenishing.
  final Duration? timeToTenPercent;
}

class _Sample {
  const _Sample(this.elapsed, this.percentage);

  final Duration elapsed;
  final double percentage;
}

/// Tracks one independent vital using elapsed timestamps from the same clock.
///
/// Call [sample] approximately once a second with the cumulative elapsed time,
/// not the interval since the last call. Samples older than 60 seconds expire.
/// The rate is the first-to-last percentage change divided by the actual time
/// between those samples. A rise starts replenishment and clears old samples;
/// two subsequent downward steps within the window resume tracking, with flat
/// steps allowed in between. Any further rise restarts this process.
///
/// Invalid or missing input resets the tracker. Call [reset] on disconnect.
/// A repeated or backwards timestamp also resets history before accepting the
/// new reading, so the tracker never divides by zero or mixes clock epochs.
class VitalsTracker {
  static const _window = Duration(seconds: 60);
  static const _unavailable = VitalsReading(
    status: VitalsStatus.unavailable,
    percentage: null,
    decreasePerMinute: null,
    timeToTenPercent: null,
  );

  final Queue<_Sample> _samples = Queue<_Sample>();
  bool _replenishing = false;
  VitalsReading _reading = _unavailable;

  /// The latest immutable reading; initially unavailable.
  VitalsReading get reading => _reading;

  /// Clears all samples and returns the tracker to the unavailable state.
  void reset() {
    _samples.clear();
    _replenishing = false;
    _reading = _unavailable;
  }

  /// Records a valid gauge reading, or resets for missing/invalid input.
  VitalsReading sample(double? current, double? max, Duration elapsed) {
    if (current == null ||
        max == null ||
        !current.isFinite ||
        !max.isFinite ||
        max <= 0 ||
        current < 0 ||
        current > max) {
      reset();
      return _reading;
    }

    if (_samples.isNotEmpty && elapsed <= _samples.last.elapsed) {
      reset();
    }
    while (_samples.isNotEmpty && elapsed - _samples.first.elapsed > _window) {
      _samples.removeFirst();
    }

    // Divide first to avoid overflowing for large but valid gauge values.
    final percentage = current / max * 100;
    if (_samples.isNotEmpty && percentage > _samples.last.percentage) {
      _samples.clear();
      _replenishing = true;
    }
    _samples.add(_Sample(elapsed, percentage));

    if (_replenishing) {
      var decreases = 0;
      _Sample? previous;
      for (final sample in _samples) {
        if (previous != null && sample.percentage < previous.percentage) {
          decreases++;
        }
        previous = sample;
      }
      if (decreases >= 2) _replenishing = false;
    }

    double? rate;
    if (!_replenishing && _samples.length >= 2) {
      final first = _samples.first;
      final last = _samples.last;
      rate =
          (first.percentage - last.percentage) *
          Duration.microsecondsPerMinute /
          (last.elapsed - first.elapsed).inMicroseconds;
    }

    Duration? timeToTen;
    if (percentage <= 10) {
      timeToTen = Duration.zero;
    } else if (rate != null && rate > 0) {
      final minutes = (percentage - 10) / rate;
      // Duration stores signed 64-bit microseconds on Dart native platforms.
      const maxWholeMinutes = 9223372036854775807 ~/ 60000000;
      if (minutes.isFinite && minutes <= maxWholeMinutes) {
        timeToTen = Duration(minutes: minutes.ceil());
      }
    }

    return _reading = VitalsReading(
      status: _replenishing ? VitalsStatus.replenishing : VitalsStatus.tracking,
      percentage: percentage,
      decreasePerMinute: rate,
      timeToTenPercent: timeToTen,
    );
  }
}
