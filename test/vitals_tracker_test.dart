import 'package:flutter_test/flutter_test.dart';
import 'package:sc_better_hud/hud/state/vitals_tracker.dart';

Duration at(int seconds) => Duration(seconds: seconds);

void main() {
  test('normalizes gauges and computes a rounded-up estimate', () {
    final tracker = VitalsTracker();
    expect(tracker.reading.status, VitalsStatus.unavailable);
    final first = tracker.sample(8, 10, at(0));
    expect(first.percentage, 80);
    expect(first.decreasePerMinute, isNull);
    expect(first.timeToTenPercent, isNull);

    final next = tracker.sample(7.9, 10, at(1));
    expect(next.status, VitalsStatus.tracking);
    expect(next.decreasePerMinute, closeTo(60, 1e-9));
    expect(next.timeToTenPercent, const Duration(minutes: 2));
    expect(first.percentage, 80); // Earlier results remain immutable snapshots.
    expect(tracker.reading, same(next));
  });

  test(
    'uses actual elapsed time and retains samples exactly 60 seconds old',
    () {
      final tracker = VitalsTracker();
      tracker.sample(90, 100, at(0));
      tracker.sample(88, 100, at(30));
      final at59 = tracker.sample(87, 100, at(59));
      expect(at59.decreasePerMinute, closeTo(3 * 60 / 59, 1e-9));
      final at60 = tracker.sample(86, 100, at(60));
      expect(at60.decreasePerMinute, closeTo(4, 1e-9));
      final afterGap = tracker.sample(85, 100, at(121));
      expect(afterGap.decreasePerMinute, isNull);
      expect(afterGap.timeToTenPercent, isNull);
    },
  );

  test('growth clears history until two declines with plateaus in between', () {
    final tracker = VitalsTracker();
    tracker.sample(80, 100, at(0));
    tracker.sample(79, 100, at(1));
    var result = tracker.sample(90, 100, at(2));
    expect(result.status, VitalsStatus.replenishing);
    expect(result.decreasePerMinute, isNull);
    expect(result.timeToTenPercent, isNull);
    result = tracker.sample(89, 100, at(3));
    expect(result.status, VitalsStatus.replenishing);
    result = tracker.sample(89, 100, at(4));
    expect(result.status, VitalsStatus.replenishing);
    result = tracker.sample(88, 100, at(5));
    expect(result.status, VitalsStatus.tracking);
    expect(result.decreasePerMinute, closeTo(40, 1e-9));
    expect(result.timeToTenPercent, const Duration(minutes: 2));
  });

  test('another rise restarts the two-decline requirement', () {
    final tracker = VitalsTracker();
    tracker.sample(50, 100, at(0));
    tracker.sample(60, 100, at(1));
    tracker.sample(59, 100, at(2));
    tracker.sample(65, 100, at(3));
    expect(tracker.sample(64, 100, at(4)).status, VitalsStatus.replenishing);
    final result = tracker.sample(63, 100, at(5));
    expect(result.status, VitalsStatus.tracking);
    expect(result.decreasePerMinute, closeTo(60, 1e-9));
  });

  test('declines must remain within the window to resume after a rise', () {
    final tracker = VitalsTracker();
    tracker.sample(50, 100, at(0));
    tracker.sample(60, 100, at(1));
    tracker.sample(59, 100, at(2));
    expect(tracker.sample(59, 100, at(62)).status, VitalsStatus.replenishing);
    expect(tracker.sample(58, 100, at(63)).status, VitalsStatus.replenishing);
    expect(tracker.sample(57, 100, at(64)).status, VitalsStatus.tracking);
  });

  test('zero speed is not a prediction; threshold overrides all states', () {
    final tracker = VitalsTracker();
    tracker.sample(20, 100, at(0));
    final flat = tracker.sample(20, 100, at(1));
    expect(flat.decreasePerMinute, 0);
    expect(flat.timeToTenPercent, isNull);
    expect(tracker.sample(10, 100, at(2)).timeToTenPercent, Duration.zero);
    expect(tracker.sample(9, 100, at(3)).timeToTenPercent, Duration.zero);
    final replenishing = tracker.sample(10, 100, at(4));
    expect(replenishing.status, VitalsStatus.replenishing);
    expect(replenishing.timeToTenPercent, Duration.zero);
    expect(tracker.sample(0, 100, at(5)).timeToTenPercent, Duration.zero);
  });

  test('missing and invalid inputs reset history', () {
    final invalid = <(double?, double?)>[
      (null, 100),
      (50, null),
      (double.nan, 100),
      (double.infinity, 100),
      (double.negativeInfinity, 100),
      (50, double.nan),
      (50, double.infinity),
      (50, double.negativeInfinity),
      (50, 0),
      (50, -1),
      (-1, 100),
      (101, 100),
    ];
    for (final (current, max) in invalid) {
      final tracker = VitalsTracker();
      tracker.sample(80, 100, at(0));
      tracker.sample(79, 100, at(1));
      final result = tracker.sample(current, max, at(2));
      expect(result.status, VitalsStatus.unavailable, reason: '$current/$max');
      expect(result.percentage, isNull);
      expect(result.decreasePerMinute, isNull);
      expect(result.timeToTenPercent, isNull);
      expect(tracker.sample(78, 100, at(3)).decreasePerMinute, isNull);
    }
  });

  test('disconnect reset and two independent trackers', () {
    final hunger = VitalsTracker();
    final thirst = VitalsTracker();
    hunger.sample(80, 100, at(0));
    thirst.sample(60, 100, at(0));
    hunger.sample(79, 100, at(1));
    thirst.sample(59, 100, at(1));
    hunger.sample(90, 100, at(2));
    expect(hunger.reading.status, VitalsStatus.replenishing);
    expect(thirst.reading.status, VitalsStatus.tracking);
    hunger.reset();
    expect(hunger.reading.status, VitalsStatus.unavailable);
    expect(thirst.sample(58, 100, at(2)).decreasePerMinute, closeTo(60, 1e-9));
    expect(hunger.sample(90, 100, at(3)).decreasePerMinute, isNull);
  });

  test('backward and duplicate timestamps start a fresh clock epoch', () {
    final tracker = VitalsTracker();
    tracker.sample(50, 100, at(10));
    tracker.sample(60, 100, at(11));
    expect(tracker.reading.status, VitalsStatus.replenishing);
    final backwards = tracker.sample(70, 100, at(3));
    expect(backwards.status, VitalsStatus.tracking);
    expect(backwards.decreasePerMinute, isNull);
    final duplicate = tracker.sample(69, 100, at(3));
    expect(duplicate.decreasePerMinute, isNull);
    expect(tracker.sample(68, 100, at(4)).decreasePerMinute, closeTo(60, 1e-9));
  });

  test('finite extreme gauges avoid overflow and excessive estimates', () {
    final tracker = VitalsTracker();
    final max = double.maxFinite;
    expect(tracker.sample(max, max, at(0)).percentage, 100);
    final tinyDecrease = tracker.sample(max * (1 - 1e-15), max, at(1));
    expect(tinyDecrease.decreasePerMinute, greaterThan(0));
    expect(tinyDecrease.timeToTenPercent, isNull);
  });
}
