import 'package:flutter_test/flutter_test.dart';
import 'package:sc_better_hud/hud/state/stopping_tracker.dart';

void main() {
  test(
    'waits two seconds and fits the latest second of uneven speed readings',
    () {
      final tracker = StoppingTracker();
      const speeds = [
        1050.0,
        1037.5,
        1025.0,
        1012.5,
        1000.0,
        988.0,
        974.0,
        963.0,
        950.0,
      ];
      for (var i = 0; i < speeds.length; i++) {
        tracker.sample(Duration(milliseconds: i * 250), speeds[i]);
        if (i < speeds.length - 1) expect(tracker.estimate, isNull);
      }
      expect(tracker.estimate!.seconds, closeTo(19, 0.1));
      expect(tracker.estimate!.meters, closeTo(9025, 30));
    },
  );

  test(
    'speed increases, steady speed, sample gaps and resets clear the estimate',
    () {
      final tracker = StoppingTracker();
      void brake() {
        for (var i = 0; i <= 20; i++) {
          tracker.sample(Duration(milliseconds: i * 100), 200 - 2.0 * i);
        }
        expect(tracker.estimate?.seconds, closeTo(8, 0.001));
        expect(tracker.estimate?.meters, closeTo(640, 0.001));
      }

      brake();
      tracker.sample(const Duration(milliseconds: 2100), 162);
      expect(tracker.estimate, isNull);
      tracker.reset();

      brake();
      for (var i = 21; i <= 24; i++) {
        tracker.sample(Duration(milliseconds: i * 100), 160);
      }
      expect(tracker.estimate, isNull);
      tracker.reset();

      brake();
      tracker.sample(const Duration(milliseconds: 2600), 140);
      expect(tracker.estimate, isNull);
      tracker.reset();

      brake();
      tracker.sample(const Duration(milliseconds: 2100), 0);
      expect(tracker.estimate, isNull);
    },
  );
}
