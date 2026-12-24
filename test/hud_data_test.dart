import 'package:flutter_test/flutter_test.dart';
import 'package:sc_better_hud/hud/state/hud_data.dart';
import 'package:sc_better_hud/telemetry/telemetry_frame.dart';

void main() {
  test('hourly earnings include only actual changes in the last hour', () {
    final start = BigInt.parse('9007199254740993123');
    final session = EarningsSession(start);
    expect(session.lastHour, BigInt.zero);
    final paid = start + BigInt.from(50);
    final spent = paid - BigInt.from(20);
    session.update(paid, const Duration(minutes: 5));
    expect(session.lastHour, BigInt.from(50));
    session.update(paid, const Duration(minutes: 30));
    expect(session.lastHour, BigInt.from(50));
    session.update(spent, const Duration(minutes: 35));
    expect(session.lastHour, BigInt.from(30));
    session.update(spent, const Duration(minutes: 65));
    expect(session.lastHour, BigInt.from(-20));
    session.update(spent, const Duration(minutes: 95));
    expect(session.lastHour, BigInt.zero);
    expect(session.net, BigInt.from(30));
  });

  test('only pilot and crew are allowed', () {
    for (final role in [-1, 0, 2, 4, 99]) {
      expect(HudData(role: role).allowed, isFalse);
    }
    expect(const HudData(role: 1).allowed, isTrue);
    expect(const HudData(role: 3).allowed, isTrue);
  });

  test(
    'crime stat preserves valid uint32 and rejects invalid model values',
    () {
      for (final value in [0, 1, 5, 6, 0xffffffff]) {
        final frame = TelemetryFrame(role: 1, crimeStat: value);
        expect(frame.crimeStat, value);
        expect(HudData.fromFrame(frame).crimeStat, value);
        expect(HudData(role: 1, crimeStat: value).crimeStat, value);
      }
      for (final value in [-1, 0x100000000]) {
        expect(TelemetryFrame(role: 1, crimeStat: value).crimeStat, isNull);
        expect(
          HudData.fromFrame(
            TelemetryFrame(role: 1, crimeStat: value),
          ).crimeStat,
          isNull,
        );
        expect(HudData(role: 1, crimeStat: value).crimeStat, isNull);
      }
      expect(const TelemetryFrame(role: 0).crimeStat, isNull);
      expect(const HudData(role: 0).crimeStat, isNull);
      const absent = TelemetryFrame(
        role: 0,
        actorStatePresent: false,
        crimeStat: 5,
      );
      expect(absent.crimeStat, isNull);
      expect(HudData.fromFrame(absent).crimeStat, isNull);
      expect(
        const HudData(
          role: 0,
          actorStatePresent: false,
          crimeStat: 5,
        ).crimeStat,
        isNull,
      );
    },
  );

  test('landing estimate requires finite nonnegative height and descent', () {
    expect(
      const HudData(role: 1, radarAltitude: 100, verticalSpeed: -5).landingEta,
      20,
    );
    expect(
      const HudData(role: 1, radarAltitude: 0, verticalSpeed: -1).landingEta,
      0,
    );
    expect(
      const HudData(role: 1, radarAltitude: 1, verticalSpeed: -0.1).landingEta,
      10,
    );
    for (final speed in [
      0.0,
      1.0,
      -0.099,
      double.nan,
      double.infinity,
      double.negativeInfinity,
    ]) {
      expect(
        HudData(role: 1, radarAltitude: 100, verticalSpeed: speed).landingEta,
        isNull,
      );
    }
    for (final height in [
      -1.0,
      double.nan,
      double.infinity,
      double.negativeInfinity,
    ]) {
      expect(
        HudData(role: 1, radarAltitude: height, verticalSpeed: -1).landingEta,
        isNull,
      );
    }
    expect(const HudData(role: 1).landingEta, isNull);
    expect(
      const HudData(
        role: 1,
        radarAltitude: 1e308,
        verticalSpeed: -0.1,
      ).landingEta,
      isNull,
    );
  });

  test('G warning is strictly greater than ten and finite', () {
    for (final g in [
      9.99,
      10.0,
      double.nan,
      double.infinity,
      double.negativeInfinity,
    ]) {
      expect(HudData(role: 1, gForce: g).highG, isFalse);
    }
    expect(const HudData(role: 1, gForce: 10.01).highG, isTrue);
  });

  test('health and landing warning validate values and boundaries', () {
    expect(const HudData(role: 1, vehicleHealth: 0).healthRatio, 0);
    expect(const HudData(role: 1, vehicleHealth: 1).healthRatio, 1);
    for (final value in [null, -0.01, 1.01, double.nan, double.infinity]) {
      expect(HudData(role: 1, vehicleHealth: value).healthRatio, isNull);
    }
    expect(
      const HudData(role: 1, radarAltitude: 99, verticalSpeed: -10).landingSoon,
      isTrue,
    );
    expect(
      const HudData(
        role: 1,
        radarAltitude: 100,
        verticalSpeed: -10,
      ).landingSoon,
      isFalse,
    );
    expect(
      const HudData(
        role: 1,
        radarAltitude: 101,
        verticalSpeed: -10,
      ).landingSoon,
      isFalse,
    );
    expect(const HudData(role: 1).landingSoon, isFalse);
  });

  test('path angle uses valid total and vertical speeds in degrees', () {
    double? angle(
      double? total,
      double? vertical, {
      double? height = 100,
      bool quantum = false,
    }) => HudData(
      role: 1,
      radarAltitude: height,
      speedMetersPerSecond: total,
      verticalSpeed: vertical,
      quantumTraveling: quantum,
    ).pathAngleDegrees;

    expect(angle(10, 5), closeTo(30, 1e-10));
    expect(angle(10, -5), closeTo(-30, 1e-10));
    expect(angle(10, 0), 0);
    expect(angle(10, 10), closeTo(90, 1e-10));
    expect(angle(10, -10), closeTo(-90, 1e-10));
    expect(angle(10, 10.000001), closeTo(90, 1e-10));
    expect(angle(10, -10.000001), closeTo(-90, 1e-10));
    expect(angle(10, 10.001), isNull);
    expect(angle(10, -10.001), isNull);
    for (final total in [
      null,
      0.0,
      -1.0,
      double.nan,
      double.infinity,
      double.negativeInfinity,
    ]) {
      expect(angle(total, 0), isNull);
    }
    for (final vertical in [
      null,
      double.nan,
      double.infinity,
      double.negativeInfinity,
    ]) {
      expect(angle(10, vertical), isNull);
    }
    for (final height in [
      null,
      -1.0,
      double.nan,
      double.infinity,
      radarAltitudeSentinel,
    ]) {
      expect(angle(10, 5, height: height), isNull);
    }
    expect(angle(10, 5, height: 0), closeTo(30, 1e-10));
    expect(angle(10, 5, quantum: true), isNull);
    expect(angle(5e-324, 1e308), isNull);
  });

  test(
    'altitude validity controls landing estimate without changing speed',
    () {
      for (final height in [
        radarAltitudeSentinel,
        1e100,
        -1.0,
        double.nan,
        double.infinity,
        double.negativeInfinity,
      ]) {
        final data = HudData(role: 1, radarAltitude: height, verticalSpeed: -5);
        expect(data.altitude, isNull);
        expect(data.hasValidAltitude, isFalse);
        expect(data.landingEta, isNull);
        expect(data.speed, -5);
      }
      expect(const HudData(role: 1).hasValidAltitude, isFalse);
      expect(const HudData(role: 1, radarAltitude: 0).hasValidAltitude, isTrue);
      expect(
        HudData(
          role: 1,
          radarAltitude: radarAltitudeSentinel - 1e32,
        ).hasValidAltitude,
        isTrue,
      );
    },
  );

  test('fromFrame copies location and existing telemetry fields', () {
    const location = TelemetryLocation(
      hierarchy: [
        TelemetryLocationName(id: 'stable', displayName: ' 本地名称 '),
        TelemetryLocationName(id: ' fallback ', displayName: '  '),
        TelemetryLocationName(),
      ],
    );
    const frame = TelemetryFrame(
      role: 3,
      radarAltitude: 100,
      speedMetersPerSecond: 10,
      verticalSpeed: -5,
      gForce: 2,
      vehicleHealth: 0.75,
      quantumTraveling: true,
      destination: 'Target',
      quantumEtaSeconds: 30,
      location: location,
    );
    final data = HudData.fromFrame(frame);
    expect(data.role, 3);
    expect(data.altitude, 100);
    expect(data.speedMetersPerSecond, 10);
    expect(data.speed, -5);
    expect(data.g, 2);
    expect(data.healthRatio, 0.75);
    expect(data.quantumTraveling, isTrue);
    expect(data.destination, 'Target');
    expect(data.quantumEta, 30);
    expect(data.location, same(location));
    expect(data.location!.hierarchy.map((entry) => entry.name).toList(), [
      '本地名称',
      'fallback',
      null,
    ]);
    expect(HudData.fromFrame(const TelemetryFrame(role: 1)).location, isNull);
  });

  test('formatting and missing quantum data', () {
    expect(formatDuration(null), '—');
    expect(formatDuration(double.nan), '—');
    expect(formatDuration(-1), '—');
    expect(formatDuration(0), '0:00');
    expect(formatDuration(3661), '1:01:01');
    expect(formatNumber(double.infinity), '—');
    expect(const HudData(role: 1, destination: '  ').destinationLabel, '—');
    expect(const HudData(role: 1, quantumEtaSeconds: -1).quantumEta, isNull);
    expect(
      const HudData(role: 1, quantumEtaSeconds: double.nan).quantumEta,
      isNull,
    );
  });
}
