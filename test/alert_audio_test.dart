import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sc_better_hud/hud/audio/alert_audio.dart';
import 'package:sc_better_hud/hud/state/hud_data.dart';
import 'package:sc_better_hud/telemetry/telemetry_frame.dart';

const danger = HudData(
  role: 1,
  radarAltitude: 99,
  verticalSpeed: -41,
  speedMetersPerSecond: 101,
  gForce: 100,
);
const safe = HudData(role: 1, radarAltitude: 1000, verticalSpeed: -100);
const gOnly = HudData(role: 1, gForce: 100);
const pullOnly = HudData(
  role: 1,
  radarAltitude: 99,
  verticalSpeed: -41,
  speedMetersPerSecond: 101,
);
const altitudeOnly = HudData(role: 1, radarAltitude: 1000, verticalSpeed: -101);

Future<void> settle() => Future<void>.delayed(Duration.zero);
Future<void> repeatDelay() =>
    Future<void>.delayed(const Duration(milliseconds: 70));

class FakeLane {
  int plays = 0;
  int stops = 0;
  bool playing = false;
  bool overlap = false;
  bool failPlay = false;
  bool failStop = false;
  Completer<void>? startGate;
  Completer<void>? current;
  final events = <String>[];

  Future<void> play() async {
    plays++;
    events.add('play');
    if (failPlay) throw StateError('play');
    final done = current = Completer<void>();
    await startGate?.future;
    if (!done.isCompleted) {
      overlap |= playing;
      playing = true;
    }
    await done.future;
    playing = false;
    if (identical(current, done)) current = null;
  }

  void finish() {
    final done = current!;
    playing = false;
    done.complete();
  }

  void fail() {
    playing = false;
    current!.completeError(StateError('event'));
  }

  Future<void> stop() async {
    stops++;
    events.add('stop');
    playing = false;
    final done = current;
    if (done != null && !done.isCompleted) done.complete();
    if (failStop) throw StateError('stop');
  }
}

class FakeSink implements AlertAudioSink {
  final g = FakeLane();
  final pull = FakeLane();
  final altitude = FakeLane();
  final rwr = FakeLane();
  final death = FakeLane();
  int disposals = 0;
  bool failDispose = false;
  bool failVolume = false;
  final volumes = <double>[];
  @override
  Future<void> setVolume(double volume) async {
    volumes.add(volume);
    if (failVolume) throw StateError('volume');
  }

  @override
  Future<void> playOverG() => g.play();
  @override
  Future<void> playPullUp() => pull.play();
  @override
  Future<void> playAltitude() => altitude.play();
  @override
  Future<void> playRwr() => rwr.play();
  @override
  Future<void> playDeath() => death.play();
  @override
  Future<void> stopOverG() => g.stop();
  @override
  Future<void> stopPullUp() => pull.stop();
  @override
  Future<void> stopAltitude() => altitude.stop();
  @override
  Future<void> stopRwr() => rwr.stop();
  @override
  Future<void> stopDeath() => death.stop();
  @override
  Future<void> dispose() async {
    disposals++;
    if (failDispose) throw StateError('dispose');
  }
}

void main() {
  test('death audio plays once per trigger without looping', () async {
    final sink = FakeSink();
    final controller = AlertAudioController(sink: sink);
    addTearDown(controller.dispose);
    controller.playDeath();
    expect(sink.death.plays, 1);
    sink.death.finish();
    await repeatDelay();
    expect(sink.death.plays, 1);
    controller.playDeath();
    expect(sink.death.plays, 2);
  });

  test(
    'each alert switch preserves its current play and stops repetition',
    () async {
      final cases = <(HudData, FakeLane Function(FakeSink), String)>[
        (gOnly, (s) => s.g, 'g'),
        (pullOnly, (s) => s.pull, 'pull'),
        (altitudeOnly, (s) => s.altitude, 'altitude'),
        (const HudData(role: 1, missileWarningState: 3), (s) => s.rwr, 'rwr'),
      ];
      for (final (data, laneOf, name) in cases) {
        final sink = FakeSink();
        final controller = AlertAudioController(sink: sink);
        void update(bool selected, {bool master = true}) => controller.update(
          data,
          enabled: master,
          overGEnabled: name != 'g' || selected,
          pullUpEnabled: name != 'pull' || selected,
          altitudeEnabled: name != 'altitude' || selected,
          rwrEnabled: name != 'rwr' || selected,
        );
        final lane = laneOf(sink);
        update(false);
        await settle();
        expect(lane.plays, 0, reason: name);
        update(true);
        await settle();
        expect(lane.plays, 1, reason: name);
        update(false);
        expect(lane.playing, isTrue, reason: name);
        expect(lane.stops, 0, reason: name);
        lane.finish();
        await repeatDelay();
        expect(lane.plays, 1, reason: name);
        update(true, master: false);
        await settle();
        expect(lane.plays, 1, reason: name);
        update(true);
        await settle();
        expect(lane.plays, 2, reason: name);
        await controller.dispose();
      }
    },
  );

  test(
    'disabled pull-up permits altitude after any existing pull-up finishes',
    () async {
      const both = HudData(
        role: 1,
        radarAltitude: 100,
        verticalSpeed: -101,
        speedMetersPerSecond: 150,
      );
      final sink = FakeSink();
      final controller = AlertAudioController(sink: sink);
      controller.update(both, enabled: true);
      await settle();
      expect((sink.pull.plays, sink.altitude.plays), (1, 0));
      controller.update(both, enabled: true, pullUpEnabled: false);
      expect(sink.pull.playing, isTrue);
      expect(sink.altitude.plays, 0);
      sink.pull.finish();
      await settle();
      expect((sink.pull.plays, sink.altitude.plays), (1, 1));
      await controller.dispose();
    },
  );

  test('volume rejects invalid input and reports sink failures', () async {
    final sink = FakeSink();
    var errors = 0;
    final controller = AlertAudioController(
      sink: sink,
      onError: () => errors++,
    );
    for (final value in [
      0.0,
      0.3,
      1.0,
      double.nan,
      -0.1,
      1.1,
      double.infinity,
    ]) {
      controller.setVolume(value);
    }
    expect(sink.volumes, [0.0, 0.3, 1.0]);
    sink.failVolume = true;
    controller.setVolume(0.5);
    await settle();
    expect(errors, 1);
    await controller.dispose();
    controller.setVolume(0.5);
    expect(sink.volumes, [0.0, 0.3, 1.0, 0.5]);
  });
  test(
    'missile states, role and switch control a complete looping alert',
    () async {
      final sink = FakeSink();
      final controller = AlertAudioController(sink: sink);
      for (final state in [null, 0, 1, 2, 7, 99]) {
        controller.update(
          HudData(role: 1, missileWarningState: state),
          enabled: true,
        );
        await settle();
        expect(sink.rwr.plays, 0, reason: '$state');
      }
      for (final state in [3, 4, 5, 6]) {
        controller.update(
          HudData(role: 1, missileWarningState: state),
          enabled: true,
        );
        await settle();
        expect(sink.rwr.plays, state - 2);
        controller.update(const HudData(role: 1), enabled: true);
        expect(sink.rwr.playing, isTrue);
        expect(sink.rwr.stops, 0);
        sink.rwr.finish();
        await settle();
      }
      controller.update(
        const HudData(role: 2, missileWarningState: 5),
        enabled: true,
      );
      await settle();
      expect(sink.rwr.plays, 4);
      controller.update(
        const HudData(role: 3, missileWarningState: 5, quantumTraveling: true),
        enabled: true,
      );
      await settle();
      expect(sink.rwr.plays, 5);
      sink.rwr.finish();
      await repeatDelay();
      expect(sink.rwr.plays, 6);
      controller.update(
        const HudData(role: 3, missileWarningState: 5),
        enabled: false,
      );
      sink.rwr.finish();
      await repeatDelay();
      expect(sink.rwr.plays, 6);
      await controller.dispose();
    },
  );
  test(
    'altitude alert respects height and vertical speed boundaries',
    () async {
      for (final (height, speed, expected) in <(double?, double?, bool)>[
        (999.999, -101, true),
        (1000, -100.001, true),
        (1999.999, -101, true),
        (2000, -101, true),
        (4999.999, -101, true),
        (5000, -101, false),
        (1500, -100, false),
        (1500, -99.999, false),
        (1500, null, false),
        (1500, double.nan, false),
        (1500, double.infinity, false),
        (1500, double.negativeInfinity, false),
        (null, -101, false),
        (-1, -101, false),
        (double.nan, -101, false),
        (double.infinity, -101, false),
        (double.negativeInfinity, -101, false),
        (radarAltitudeSentinel, -101, false),
      ]) {
        final sink = FakeSink();
        final controller = AlertAudioController(sink: sink);
        controller.update(
          HudData(role: 1, radarAltitude: height, verticalSpeed: speed),
          enabled: true,
        );
        await settle();
        expect(
          sink.altitude.plays,
          expected ? 1 : 0,
          reason: '$height, $speed',
        );
        await controller.dispose();
      }
    },
  );

  test('altitude alert uses the same role, quantum and switch gates', () async {
    for (final role in [-1, 0, 1, 2, 3, 4, 99]) {
      final sink = FakeSink();
      final controller = AlertAudioController(sink: sink);
      controller.update(
        HudData(role: role, radarAltitude: 1500, verticalSpeed: -101),
        enabled: true,
      );
      await settle();
      expect(sink.altitude.plays, role == 1 || role == 3 ? 1 : 0);
      await controller.dispose();
    }
    final exclusions = <(HudData?, bool)>[
      (altitudeOnly, false),
      (null, true),
      (const HudData(role: 2, radarAltitude: 1500, verticalSpeed: -101), true),
      (
        const HudData(
          role: 1,
          radarAltitude: 1500,
          verticalSpeed: -101,
          quantumTraveling: true,
        ),
        true,
      ),
    ];
    for (final (data, enabled) in exclusions) {
      final sink = FakeSink();
      final controller = AlertAudioController(sink: sink);
      controller.update(data, enabled: enabled);
      await settle();
      expect(sink.altitude.plays, 0);
      controller.update(altitudeOnly, enabled: true);
      await settle();
      controller.update(data, enabled: enabled);
      expect(sink.altitude.playing, isTrue);
      expect(sink.altitude.stops, 0);
      sink.altitude.finish();
      await repeatDelay();
      expect(sink.altitude.plays, 1);
      await controller.dispose();
    }
  });

  test('altitude and pull-up transitions finish independently', () async {
    final sink = FakeSink();
    final controller = AlertAudioController(sink: sink);
    controller.update(
      const HudData(
        role: 1,
        radarAltitude: 1500,
        verticalSpeed: -101,
        gForce: 100,
      ),
      enabled: true,
    );
    await settle();
    expect((sink.g.plays, sink.altitude.plays, sink.pull.plays), (1, 1, 0));
    controller.update(danger, enabled: true);
    await settle();
    expect((sink.g.plays, sink.altitude.plays, sink.pull.plays), (1, 1, 1));
    expect(
      sink.altitude.playing && sink.pull.playing && sink.g.playing,
      isTrue,
    );
    expect((sink.altitude.stops, sink.pull.stops), (0, 0));
    controller.update(altitudeOnly, enabled: true);
    await settle();
    expect((sink.altitude.plays, sink.pull.plays), (1, 1));
    sink.g.finish();
    sink.altitude.finish();
    await repeatDelay();
    expect(sink.altitude.plays, 1);
    sink.pull.finish();
    await repeatDelay();
    expect((sink.g.plays, sink.altitude.plays, sink.pull.plays), (1, 2, 1));
    expect(
      sink.altitude.overlap || sink.pull.overlap || sink.g.overlap,
      isFalse,
    );
    controller.update(safe, enabled: true);
    sink.altitude.finish();
    await repeatDelay();
    expect(sink.altitude.plays, 2);
    await controller.dispose();
    expect((sink.g.stops, sink.pull.stops, sink.altitude.stops), (1, 1, 1));
  });

  test('dispose cancels pending altitude startup and waits for it', () async {
    final gate = Completer<void>();
    final sink = FakeSink()..altitude.startGate = gate;
    final controller = AlertAudioController(sink: sink);
    controller.update(altitudeOnly, enabled: true);
    await settle();
    final done = controller.dispose();
    expect(sink.altitude.stops, 1);
    expect(sink.disposals, 0);
    gate.complete();
    await done;
    expect(sink.altitude.playing, isFalse);
    expect(sink.disposals, 1);
  });

  test('pull-up suppresses altitude when both conditions are true', () async {
    final sink = FakeSink();
    final controller = AlertAudioController(sink: sink);
    controller.update(
      const HudData(
        role: 1,
        radarAltitude: 100,
        verticalSpeed: -101,
        speedMetersPerSecond: 150,
      ),
      enabled: true,
    );
    await settle();
    expect(sink.pull.plays, 1);
    expect(sink.altitude.plays, 0);
    controller.update(
      const HudData(
        role: 1,
        radarAltitude: 1500,
        verticalSpeed: -101,
        speedMetersPerSecond: 150,
      ),
      enabled: true,
    );
    await settle();
    expect(sink.altitude.plays, 0);
    sink.pull.finish();
    await settle();
    expect(sink.altitude.plays, 1);
    await controller.dispose();
  });

  test('pull-up uses strict boundaries and valid height and descent', () async {
    final sink = FakeSink();
    final controller = AlertAudioController(sink: sink);
    for (final (height, speed, total) in <(double?, double?, double?)>[
      (410, -41, 101), // ETA exactly ten seconds.
      (411, -41, 101),
      (100, -30, 101),
      (99, -29.999, 101),
      (3000, -601, 500),
      (-1, -41, 101),
      (null, -41, 101),
      (double.nan, -41, 101),
      (double.infinity, -41, 101),
      (radarAltitudeSentinel, -41, 101),
      (99, null, 101),
      (99, double.nan, 101),
      (99, double.infinity, 101),
      (99, double.negativeInfinity, 101),
      (99, 1, 101),
    ]) {
      controller.update(
        HudData(
          role: 1,
          radarAltitude: height,
          verticalSpeed: speed,
          speedMetersPerSecond: total,
        ),
        enabled: true,
      );
      await settle();
      expect(sink.pull.plays, 0, reason: '$height, $speed, $total');
    }
    for (final role in [1, 3]) {
      controller.update(
        HudData(
          role: role,
          radarAltitude: 409.999,
          verticalSpeed: -41,
          speedMetersPerSecond: 101,
        ),
        enabled: true,
      );
      await settle();
      expect(sink.pull.plays, role == 1 ? 1 : 2);
      controller.update(safe, enabled: true);
      sink.pull.finish();
      await settle();
    }
    controller.update(
      const HudData(
        role: 1,
        radarAltitude: 0,
        verticalSpeed: -30.001,
        speedMetersPerSecond: 101,
      ),
      enabled: true,
    );
    await settle();
    expect(sink.pull.plays, 3);
    controller.update(safe, enabled: true);
    sink.pull.finish();
    await settle();
    controller.update(
      const HudData(
        role: 1,
        radarAltitude: 2999.999,
        verticalSpeed: -601,
        speedMetersPerSecond: 101,
      ),
      enabled: true,
    );
    await settle();
    expect(sink.pull.plays, 4);
    await controller.dispose();
  });

  test('pull-up requires finite total speed strictly above 100', () async {
    for (final total in <double?>[
      null,
      0,
      99,
      100,
      101,
      -1,
      double.nan,
      double.infinity,
      double.negativeInfinity,
    ]) {
      final sink = FakeSink();
      final controller = AlertAudioController(sink: sink);
      controller.update(
        HudData(
          role: 1,
          radarAltitude: 99,
          verticalSpeed: -41,
          speedMetersPerSecond: total,
        ),
        enabled: true,
      );
      await settle();
      expect(
        sink.pull.plays,
        total != null && total.isFinite && total > 100 ? 1 : 0,
        reason: 'total speed: $total',
      );
      await controller.dispose();
    }
  });

  test(
    'over-G follows the current HudData.highG including invalid values',
    () async {
      for (final g in <double?>[
        null,
        0,
        4.99,
        5,
        5.01,
        9.99,
        10,
        10.01,
        100,
        double.nan,
        double.infinity,
        double.negativeInfinity,
      ]) {
        final sink = FakeSink();
        final controller = AlertAudioController(sink: sink);
        final data = HudData(role: 1, gForce: g);
        controller.update(data, enabled: true);
        await settle();
        expect(sink.g.plays, data.highG ? 1 : 0, reason: '$g');
        await controller.dispose();
      }
    },
  );

  test('both channels repeat only after each sound finishes', () async {
    final sink = FakeSink();
    final controller = AlertAudioController(sink: sink);
    controller.update(danger, enabled: true);
    for (var i = 0; i < 200; i++) {
      controller.update(danger, enabled: true);
    }
    await settle();
    expect((sink.g.plays, sink.pull.plays), (1, 1));
    sink.g.finish();
    await repeatDelay();
    expect((sink.g.plays, sink.pull.plays), (2, 1));
    sink.pull.finish();
    await repeatDelay();
    expect((sink.g.plays, sink.pull.plays), (2, 2));
    expect(sink.g.overlap || sink.pull.overlap, isFalse);
    await controller.dispose();
  });

  test(
    'clearing either alert preserves current playback, then stops looping',
    () async {
      final sink = FakeSink();
      final controller = AlertAudioController(sink: sink);
      controller.update(danger, enabled: true);
      await settle();
      controller.update(pullOnly, enabled: true);
      expect(sink.g.playing, isTrue);
      expect(sink.g.stops, 0);
      sink.g.finish();
      sink.pull.finish();
      await repeatDelay();
      expect((sink.g.plays, sink.pull.plays), (1, 2));
      controller.update(safe, enabled: true);
      expect(sink.pull.playing, isTrue);
      sink.pull.finish();
      await repeatDelay();
      expect(sink.pull.plays, 2);
      expect(sink.pull.stops, 0);
      await controller.dispose();
    },
  );

  test(
    'clear and reactivate before completion does not overlap or queue edges',
    () async {
      final sink = FakeSink();
      final controller = AlertAudioController(sink: sink);
      controller.update(danger, enabled: true);
      await settle();
      for (var i = 0; i < 10; i++) {
        controller.update(safe, enabled: true);
        controller.update(danger, enabled: true);
      }
      await settle();
      expect((sink.g.plays, sink.pull.plays), (1, 1));
      expect((sink.g.stops, sink.pull.stops), (0, 0));
      sink.g.finish();
      sink.pull.finish();
      await repeatDelay();
      expect((sink.g.plays, sink.pull.plays), (2, 2));
      expect(sink.g.overlap || sink.pull.overlap, isFalse);
      await controller.dispose();
    },
  );

  test(
    'disable, stale, invalid role and quantum all let sounds finish',
    () async {
      final exclusions = <(HudData?, bool)>[
        (danger, false),
        (null, true),
        for (final role in [-1, 0, 2, 4, 99])
          (
            HudData(
              role: role,
              radarAltitude: 1,
              verticalSpeed: -101,
              gForce: 100,
            ),
            true,
          ),
        (
          const HudData(
            role: 1,
            radarAltitude: 1,
            verticalSpeed: -101,
            gForce: 100,
            quantumTraveling: true,
          ),
          true,
        ),
      ];
      for (final (frame, enabled) in exclusions) {
        final sink = FakeSink();
        final controller = AlertAudioController(sink: sink);
        controller.update(frame, enabled: enabled);
        await settle();
        expect((sink.g.plays, sink.pull.plays), (0, 0));
        controller.update(danger, enabled: true);
        await settle();
        controller.update(frame, enabled: enabled);
        expect(sink.g.playing && sink.pull.playing, isTrue);
        expect((sink.g.stops, sink.pull.stops), (0, 0));
        sink.g.finish();
        sink.pull.finish();
        await repeatDelay();
        expect((sink.g.plays, sink.pull.plays), (1, 1));
        controller.update(danger, enabled: true);
        await settle();
        expect((sink.g.plays, sink.pull.plays), (2, 2));
        await controller.dispose();
      }
    },
  );

  test(
    'delayed startup survives clearing and reactivation without overlap',
    () async {
      final gate = Completer<void>();
      final sink = FakeSink()..g.startGate = gate;
      final controller = AlertAudioController(sink: sink);
      controller.update(gOnly, enabled: true);
      await settle();
      controller.update(safe, enabled: true);
      controller.update(gOnly, enabled: true);
      await settle();
      expect(sink.g.plays, 1);
      gate.complete();
      await settle();
      expect(sink.g.playing, isTrue);
      sink.g.finish();
      await repeatDelay();
      expect(sink.g.plays, 2);
      expect(sink.g.overlap, isFalse);
      await controller.dispose();
    },
  );

  test(
    'clearing during delayed startup still plays once to completion',
    () async {
      final gate = Completer<void>();
      final sink = FakeSink()..g.startGate = gate;
      final controller = AlertAudioController(sink: sink);
      controller.update(gOnly, enabled: true);
      await settle();
      controller.update(safe, enabled: true);
      gate.complete();
      await settle();
      expect(sink.g.playing, isTrue);
      expect(sink.g.stops, 0);
      sink.g.finish();
      await repeatDelay();
      expect(sink.g.plays, 1);
      await controller.dispose();
    },
  );

  test('failure is reported once, and a new activation retries', () async {
    var errors = 0;
    final sink = FakeSink()..g.failPlay = true;
    final controller = AlertAudioController(
      sink: sink,
      onError: () {
        errors++;
        throw StateError('callback');
      },
    );
    controller.update(gOnly, enabled: true);
    await repeatDelay();
    expect((errors, sink.g.plays), (1, 1));
    controller.update(gOnly, enabled: true);
    await repeatDelay();
    expect((errors, sink.g.plays), (1, 1));
    sink.g.failPlay = false;
    controller.update(safe, enabled: true);
    controller.update(gOnly, enabled: true);
    await settle();
    expect(sink.g.plays, 2);
    sink.g.fail();
    await settle();
    expect(errors, 2);
    await controller.dispose();
  });

  test('failed stop after an event error blocks unsafe restart', () async {
    var errors = 0;
    final sink = FakeSink();
    final controller = AlertAudioController(
      sink: sink,
      onError: () => errors++,
    );
    controller.update(gOnly, enabled: true);
    await settle();
    sink.g.failStop = true;
    sink.g.fail();
    await settle();
    expect(errors, 2);
    controller.update(safe, enabled: true);
    controller.update(gOnly, enabled: true);
    await repeatDelay();
    expect(sink.g.plays, 1);
    sink.g.failStop = false;
    await controller.dispose();
  });

  test(
    'reactivation while a failed start is pending retries after cleanup',
    () async {
      final gate = Completer<void>();
      final sink = FakeSink()..g.startGate = gate;
      var errors = 0;
      final controller = AlertAudioController(
        sink: sink,
        onError: () => errors++,
      );
      controller.update(gOnly, enabled: true);
      await settle();
      controller.update(safe, enabled: true);
      controller.update(gOnly, enabled: true);
      gate.complete();
      await settle();
      sink.g.fail();
      await settle();
      expect((errors, sink.g.plays, sink.g.stops), (1, 2, 1));
      expect(sink.g.overlap, isFalse);
      await controller.dispose();
    },
  );

  test(
    'dispose stops both channels, waits for startup and is idempotent',
    () async {
      final gate = Completer<void>();
      final sink = FakeSink()..pull.startGate = gate;
      final controller = AlertAudioController(sink: sink);
      controller.update(danger, enabled: true);
      await settle();
      final done = controller.dispose();
      expect(identical(done, controller.dispose()), isTrue);
      expect((sink.g.stops, sink.pull.stops), (1, 1));
      expect(sink.g.playing, isFalse);
      expect(sink.disposals, 0);
      controller.update(danger, enabled: true);
      gate.complete();
      await done;
      expect(sink.pull.playing, isFalse);
      expect(sink.disposals, 1);
      expect((sink.g.plays, sink.pull.plays), (1, 1));
    },
  );

  test('stop and dispose errors and throwing callback are contained', () async {
    var errors = 0;
    final sink = FakeSink()
      ..g.failStop = true
      ..pull.failStop = true
      ..failDispose = true;
    final controller = AlertAudioController(
      sink: sink,
      onError: () {
        errors++;
        throw StateError('callback');
      },
    );
    controller.update(danger, enabled: true);
    await settle();
    await controller.dispose();
    expect(errors, 3);
    expect(sink.disposals, 1);
  });

  test('default sink remains lazy without an active alert', () async {
    final controller = AlertAudioController();
    controller.update(danger, enabled: false);
    controller.update(safe, enabled: true);
    controller.update(null, enabled: true);
    await controller.dispose();
  });

  test('default sink waits for audioplayers completion events', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const audio = MethodChannel('xyz.luan/audioplayers');
    const global = MethodChannel('xyz.luan/audioplayers.global');
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    const codec = StandardMethodCodec();
    final ids = <String>[];
    final resumes = <String, int>{};
    final sources = <String, int>{};
    final volumes = <String, double>{};
    final volumeGate = Completer<void>();
    var blockedVolume = false;
    final temp = await Directory.systemTemp.createTemp('hud_audio_test_');
    Future<void> emit(String id, Map<String, Object> event) async {
      await messenger.handlePlatformMessage(
        'xyz.luan/audioplayers/events/$id',
        codec.encodeSuccessEnvelope(event),
        (_) {},
      );
    }

    messenger.setMockMethodCallHandler(global, (_) async => null);
    messenger.setMockMethodCallHandler(
      const MethodChannel('xyz.luan/audioplayers.global/events'),
      (_) async => null,
    );
    messenger.setMockMethodCallHandler(paths, (_) async => temp.path);
    messenger.setMockMethodCallHandler(audio, (call) async {
      final args = call.arguments as Map;
      final id = args['playerId'] as String;
      switch (call.method) {
        case 'create':
          ids.add(id);
          messenger.setMockMethodCallHandler(
            MethodChannel('xyz.luan/audioplayers/events/$id'),
            (_) async => null,
          );
        case 'setSourceUrl':
          sources[id] = (sources[id] ?? 0) + 1;
          await emit(id, {'event': 'audio.onPrepared', 'value': true});
        case 'resume':
          resumes[id] = (resumes[id] ?? 0) + 1;
        case 'setVolume':
          final volume = (args['volume'] as num).toDouble();
          if (volume == 0.2) {
            blockedVolume = true;
            await volumeGate.future;
          }
          volumes[id] = volume;
      }
      return null;
    });
    var errors = 0;
    final controller = AlertAudioController(onError: () => errors++);
    addTearDown(() async {
      await controller.dispose();
      messenger.setMockMethodCallHandler(audio, null);
      messenger.setMockMethodCallHandler(global, null);
      messenger.setMockMethodCallHandler(paths, null);
      messenger.setMockMethodCallHandler(
        const MethodChannel('xyz.luan/audioplayers.global/events'),
        null,
      );
      for (final id in ids) {
        messenger.setMockMethodCallHandler(
          MethodChannel('xyz.luan/audioplayers/events/$id'),
          null,
        );
      }
      await temp.delete(recursive: true);
    });

    Future<void> waitFor(bool Function() condition) async {
      for (var i = 0; i < 100 && !condition(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(condition(), isTrue);
    }

    controller.setVolume(0.35);
    controller.update(gOnly, enabled: true);
    await waitFor(() => ids.isNotEmpty && resumes[ids.first] == 1);
    final id = ids.single;
    expect(volumes[id], 0.35);
    controller.setVolume(0.2);
    controller.setVolume(0.7);
    await waitFor(() => blockedVolume);
    expect(volumes[id], 0.35);
    volumeGate.complete();
    await waitFor(() => volumes[id] == 0.7);
    await repeatDelay();
    expect(resumes[id], 1);
    await emit(id, {'event': 'audio.onComplete'});
    await waitFor(() => resumes[id] == 2);
    await messenger.handlePlatformMessage(
      'xyz.luan/audioplayers/events/$id',
      codec.encodeErrorEnvelope(code: 'playback', message: 'test error'),
      (_) {},
    );
    await waitFor(() => errors == 1);
    controller.update(safe, enabled: true);
    controller.update(gOnly, enabled: true);
    await waitFor(() => resumes[id] == 3);
    controller.update(safe, enabled: true);
    await emit(id, {'event': 'audio.onComplete'});
    await repeatDelay();
    expect(resumes[id], 3);

    controller.update(altitudeOnly, enabled: true);
    await waitFor(() => ids.length == 2 && resumes[ids[1]] == 1);
    final altitudeId = ids[1];
    expect(volumes[altitudeId], 0.7);
    controller.update(pullOnly, enabled: true);
    await waitFor(() => ids.length == 3 && resumes[ids[2]] == 1);
    final pullId = ids[2];
    await emit(altitudeId, {'event': 'audio.onComplete'});
    await emit(pullId, {'event': 'audio.onComplete'});
    await waitFor(() => resumes[pullId] == 2);
    expect(resumes[altitudeId], 1);
    controller.update(
      const HudData(role: 1, missileWarningState: 3),
      enabled: true,
    );
    await waitFor(() => ids.length == 4 && resumes[ids[3]] == 1);
    await controller.prepareDeath();
    final deathId = ids.last;
    expect(ids.length, 5);
    expect(resumes[deathId], isNull);
    expect(sources[deathId], 1);
    controller.playDeath();
    await waitFor(() => resumes[deathId] == 1);
    expect(volumes[deathId], 0.7);
    await emit(deathId, {'event': 'audio.onComplete'});
    controller.playDeath();
    await waitFor(() => resumes[deathId] == 2);
    expect(sources[deathId], 1);
    controller.setVolume(0.15);
    await waitFor(() => ids.every((id) => volumes[id] == 0.15));
  });

  test('all audio assets are bundled', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    for (final name in [
      'over-g.wav',
      'pull-up.wav',
      'altitude.wav',
      'rwr.wav',
      'die_voice.mp3',
    ]) {
      final asset = await rootBundle.load('asset/audio/$name');
      expect(asset.lengthInBytes, greaterThan(0));
    }
  });
}
