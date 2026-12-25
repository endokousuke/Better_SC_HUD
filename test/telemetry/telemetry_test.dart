import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:grpc/grpc.dart';
import 'package:sc_better_hud/hud/state/hud_data.dart';
import 'package:sc_better_hud/telemetry/protocol.dart';
import 'package:sc_better_hud/telemetry/telemetry_service.dart';
import 'package:sc_better_hud/telemetry/telemetry_source.dart';

List<int> varint(int n) {
  final out = <int>[];
  while (n >= 128) {
    out.add((n & 127) | 128);
    n >>= 7;
  }
  return out..add(n);
}

List<int> v(int n, int value) => [...varint(n << 3), ...varint(value)];
List<int> signedVarint(int field, BigInt value) {
  var bits = value.toUnsigned(64);
  final out = <int>[...varint(field << 3)];
  while (bits >= BigInt.from(128)) {
    out.add((bits & BigInt.from(127)).toInt() | 128);
    bits >>= 7;
  }
  return out..add(bits.toInt());
}

List<int> m(int n, List<int> value) => [
  ...varint((n << 3) | 2),
  ...varint(value.length),
  ...value,
];
List<int> f(int n, double value) => [
  ...varint((n << 3) | 5),
  ...(ByteData(4)..setFloat32(0, value, Endian.little)).buffer.asUint8List(),
];

List<int> packet({int sequence = 1, int state = 4}) => [
  ...m(1, v(1, sequence)),
  ...m(6, m(2, v(2, 1))),
  ...m(
    3,
    m(2, [
      ...m(
        8,
        m(3, [...f(1, 10), ...m(4, f(1, 2.5)), ...f(7, 100), ...f(8, -5)]),
      ),
      ...m(13, [
        ...v(1, state),
        ...m(4, m(2, utf8.encode('Stanton'))),
        ...f(5, 42),
      ]),
    ]),
  ),
];

class FakeSession implements TelemetrySession {
  final controller = StreamController<DecodedTelemetry>();
  bool closed = false;
  @override
  Stream<DecodedTelemetry> get frames => controller.stream;
  @override
  Future<void> close() async {
    closed = true;
    await controller.close();
  }
}

class LocalTelemetryServer extends Service {
  LocalTelemetryServer() {
    $addMethod(
      ServiceMethod<List<int>, List<int>>(
        'TelemetryStream',
        stream,
        false,
        true,
        (bytes) => bytes,
        (bytes) => bytes,
      ),
    );
  }

  @override
  String get $name => 'sc.game.telemetry.v1.GameTelemetryService';
  final requests = <List<int>>[];
  final metadata = <String?>[];

  Stream<List<int>> stream(ServiceCall call, Future<List<int>> request) async* {
    requests.add(await request);
    metadata.add(call.clientMetadata?['authorization']);
    if (metadata.last != 'Bearer correct') {
      throw GrpcError.unauthenticated();
    }
    var sequence = 0;
    while (!call.isCanceled) {
      yield packet(sequence: ++sequence);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }
}

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  test('decodes only actor death as a death event in the current frame', () {
    TelemetryFrame frame(List<int> events) =>
        decodeTelemetry([...m(1, []), ...events]).frame;
    List<int> event(int type) => m(1, v(1, type));

    expect(frame([]).actorDied, isFalse);
    expect(frame(m(5, [])).actorDied, isFalse);
    final otherEvents = [
      for (final type in [0, 1, 3, 4, 5, 6, 99]) ...event(type),
    ];
    expect(frame(m(5, otherEvents)).actorDied, isFalse);
    final death = frame([...m(5, event(6)), ...m(5, event(2))]);
    expect(death.actorDied, isTrue);
    expect(death.actorStatePresent, isFalse);
    expect(frame([]).actorDied, isFalse);
  });

  test('initial transport failure stops until user retries', () async {
    final sessions = <FakeSession>[];
    final service = TelemetryService(
      sessionFactory: (_) {
        final session = FakeSession();
        sessions.add(session);
        return session;
      },
      retryInitial: const Duration(milliseconds: 10),
      retryMaximum: const Duration(milliseconds: 20),
    );
    await service.connect('test');
    sessions.single.controller.addError(GrpcError.unavailable());
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(service.status, TelemetryStatus.error);
    expect(sessions.length, 1);
    await service.connect('other');
    expect(sessions.length, 2);
    await service.disconnect();
    service.dispose();
  });

  test(
    'local gRPC sends metadata, streams frames and stops on auth refusal',
    () async {
      final implementation = LocalTelemetryServer();
      final server = Server.create(services: [implementation]);
      await server.serve(address: '127.0.0.1', port: 0);
      final service = TelemetryService(
        sessionFactory: (secret) =>
            GrpcTelemetrySession(secret, port: server.port!),
        staleAfter: const Duration(seconds: 2),
        retryInitial: const Duration(milliseconds: 40),
        retryMaximum: const Duration(milliseconds: 80),
      );
      addTearDown(() async {
        await service.disconnect();
        service.dispose();
        await server.shutdown();
      });
      final connected = Completer<void>();
      var count = 0;
      service.addListener(() {
        if (service.status == TelemetryStatus.connected &&
            ++count >= 3 &&
            !connected.isCompleted) {
          connected.complete();
        }
      });
      await service.connect('correct');
      await connected.future.timeout(const Duration(seconds: 5));
      expect(implementation.requests.single, isEmpty);
      expect(implementation.metadata.single, 'Bearer correct');
      expect(service.frame?.destination, 'Stanton');
      await service.connect('wrong');
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (service.status != TelemetryStatus.unauthenticated &&
          DateTime.now().isBefore(deadline)) {
        await settle();
      }
      expect(service.status, TelemetryStatus.unauthenticated);
      expect(service.frame, isNull);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(implementation.requests.length, 2);
    },
  );

  test('official field paths and proto3 presence map correctly', () {
    final decoded = decodeTelemetry(packet());
    expect(decoded.sequence, BigInt.one);
    expect(decoded.frame.role, 1);
    expect(decoded.frame.radarAltitude, 100);
    expect(decoded.frame.speedMetersPerSecond, 10);
    expect(decoded.frame.verticalSpeed, -5);
    expect(decoded.frame.gForce, 2.5);
    expect(decoded.frame.quantumTraveling, true);
    expect(decoded.frame.destination, 'Stanton');
    expect(decoded.frame.quantumEtaSeconds, 42);
    final empty = decodeTelemetry(m(1, [])).frame;
    expect(empty.role, 0);
    expect(empty.radarAltitude, isNull);
    expect(empty.speedMetersPerSecond, isNull);
    expect(empty.gForce, isNull);
    final defaults = decodeTelemetry([
      ...m(1, []),
      ...m(3, m(2, m(8, m(3, [])))),
    ]).frame;
    expect(defaults.radarAltitude, 0);
    expect(defaults.speedMetersPerSecond, 0);
    expect(defaults.verticalSpeed, 0);
    expect(() => decodeTelemetry([]), throwsFormatException);
  });

  test(
    'coupled mode uses availability active and preserves message presence',
    () {
      TelemetryFrame frame(List<int> vehicle) =>
          decodeTelemetry([...m(1, []), ...m(3, m(2, vehicle))]).frame;
      List<int> settings(List<int> content) => m(8, m(2, content));

      expect(frame([]).ifcsCoupled, isNull);
      expect(frame(m(8, [])).ifcsCoupled, isNull);
      expect(frame(settings([])).ifcsCoupled, isNull);
      expect(frame(settings(m(1, []))).ifcsCoupled, isFalse);
      expect(frame(settings(m(1, v(1, 1)))).ifcsCoupled, isFalse);
      expect(
        frame(settings(m(1, [...v(1, 0), ...v(2, 1)]))).ifcsCoupled,
        isTrue,
      );
      expect(frame(settings(m(1, v(2, 0)))).ifcsCoupled, isFalse);
      final merged = frame([
        ...settings(m(1, v(2, 1))),
        ...settings(m(1, v(2, 0))),
      ]);
      expect(merged.ifcsCoupled, isFalse);
      expect(HudData.fromFrame(merged).ifcsCoupled, isFalse);
      expect(
        HudData.fromFrame(frame(settings(m(1, v(2, 1))))).ifcsCoupled,
        isTrue,
      );
      expect(HudData.fromFrame(frame([])).ifcsCoupled, isNull);
    },
  );

  test('only traveling exposes quantum information', () {
    TelemetryFrame decode(int state) {
      final quantum = [
        ...v(1, state),
        ...f(2, 1),
        ...f(3, 1),
        ...m(4, m(1, utf8.encode('Hurston'))),
        ...f(5, 90),
      ];
      return decodeTelemetry([
        ...m(1, []),
        ...m(3, m(2, m(13, quantum))),
      ]).frame;
    }

    for (final state in [0, 1, 2, 3, 5, 99]) {
      final frame = decode(state);
      expect(frame.quantumTraveling, isFalse);
      expect(frame.destination, isNull);
      expect(frame.quantumEtaSeconds, isNull);
    }
    final traveling = decode(4);
    expect(traveling.quantumTraveling, isTrue);
    expect(traveling.destination, 'Hurston');
    expect(traveling.quantumEtaSeconds, 90);
  });

  test('decodes local conditions and exposes them only on foot or in EVA', () {
    TelemetryFrame frame(int locomotion, List<int>? environment) {
      final actor = [
        ...m(1, [...f(8, 0.5), ...f(9, 0.25)]),
        ...m(2, v(1, locomotion)),
        if (environment != null) ...m(3, environment),
      ];
      return decodeTelemetry([...m(1, []), ...m(6, actor)]).frame;
    }

    final conditions = [...f(1, -40), ...f(2, 0.125), ...v(3, 1)];
    for (final mode in [1, 2]) {
      final decoded = frame(mode, conditions);
      expect(
        decoded.locomotion,
        mode == 1 ? ActorLocomotion.onFoot : ActorLocomotion.eva,
      );
      expect(decoded.environment?.ambientRadiationRate, 0.125);
      final environment = HudData.fromFrame(decoded).personalEnvironment!;
      expect(environment.gravity, 0.5);
      expect(environment.pressure, 0.25);
      expect(environment.externalTemperature, -40);
      expect(environment.breathableAtmosphere, isTrue);
      expect(environment.radiationRate, 0.125);
    }

    for (final mode in [0, 3, 99]) {
      expect(
        HudData.fromFrame(frame(mode, conditions)).personalEnvironment,
        isNull,
      );
    }
    final missing = HudData.fromFrame(frame(2, null)).personalEnvironment!;
    expect(missing.breathableAtmosphere, isNull);
    expect(missing.radiationRate, isNull);
    final vacuum = HudData.fromFrame(frame(2, [])).personalEnvironment!;
    expect(vacuum.breathableAtmosphere, isFalse);
    expect(vacuum.radiationRate, isNull);
    for (final rate in [double.nan, double.infinity, -1.0]) {
      final environment = HudData.fromFrame(
        frame(2, f(2, rate)),
      ).personalEnvironment!;
      expect(environment.radiationRate, isNull);
    }
  });

  test('decodes the main menu game state', () {
    expect(
      decodeTelemetry([...m(1, []), ...m(9, v(1, 1))]).frame.atMainMenu,
      isTrue,
    );
  });

  test('landing gear uses optional deployment enum and merge semantics', () {
    TelemetryFrame frame(List<int> vehicle) =>
        decodeTelemetry([...m(1, []), ...m(3, m(2, vehicle))]).frame;
    List<int> gear(List<int> value) => m(8, m(1, value));
    expect(frame([]).landingGearState, isNull);
    expect(frame(gear([])).landingGearState, isNull);
    for (final state in [0, 1, 2, 3, 4, 99]) {
      final result = frame(gear(v(2, state)));
      expect(result.landingGearState, state);
      expect(HudData.fromFrame(result).landingGearState, state);
    }
    expect(frame([...gear(v(2, 1)), ...gear(v(2, 3))]).landingGearState, 3);
  });

  test(
    'actor state presence distinguishes absent role and balance from zero',
    () {
      TelemetryFrame frame(List<int>? actor) => decodeTelemetry([
        ...m(1, []),
        if (actor != null) ...m(6, actor),
      ]).frame;

      for (final absent in [frame(null), frame([]), frame(m(1, []))]) {
        expect(absent.actorStatePresent, isFalse);
        expect(absent.role, 0); // Compatibility placeholder, not a real role.
        expect(absent.uecBalance, isNull);
      }
      for (final state in [
        <int>[],
        [...v(2, 0), ...v(4, 0)],
      ]) {
        final present = frame(m(2, state));
        expect(present.actorStatePresent, isTrue);
        expect(present.role, 0);
        expect(present.uecBalance, BigInt.zero);
      }
      expect(const TelemetryFrame(role: 0).actorStatePresent, isTrue);
      expect(
        const TelemetryFrame(
          role: 0,
          actorStatePresent: false,
        ).actorStatePresent,
        isFalse,
      );
    },
  );

  test('actor balance decodes signed int64 varints exactly', () {
    final values = [
      BigInt.zero,
      BigInt.one,
      BigInt.from(-1),
      BigInt.from(-137),
      BigInt.parse('9007199254740993'),
      BigInt.parse('9223372036854775807'),
      BigInt.parse('-9223372036854775808'),
    ];
    BigInt balance(BigInt value) => decodeTelemetry([
      ...m(1, []),
      ...m(6, m(2, signedVarint(4, value))),
    ]).frame.uecBalance!;
    for (final value in values) {
      expect(balance(value), value);
    }
    expect(
      balance(values.last) - balance(values[values.length - 2]),
      BigInt.parse('-18446744073709551615'),
    );
    final merged = decodeTelemetry([
      ...m(1, []),
      ...m(6, m(2, signedVarint(4, BigInt.from(-1)))),
      ...m(6, m(2, signedVarint(4, BigInt.from(42)))),
    ]).frame;
    expect(merged.uecBalance, BigInt.from(42));
    expect(merged.actorStatePresent, isTrue);
  });

  test('crime stat decodes actor state uint32 presence and boundaries', () {
    TelemetryFrame frame(List<int>? actor) =>
        decodeTelemetry([...m(1, []), if (actor != null) ...m(6, actor)]).frame;

    for (final absent in [frame(null), frame([]), frame(m(1, []))]) {
      expect(absent.crimeStat, isNull);
      expect(HudData.fromFrame(absent).crimeStat, isNull);
    }
    expect(frame(m(2, [])).crimeStat, 0);
    for (final value in [0, 1, 2, 5, 6, 0xffffffff]) {
      final decoded = frame(m(2, v(8, value)));
      expect(decoded.crimeStat, value);
      expect(HudData.fromFrame(decoded).crimeStat, value);
    }
    // Other fields, including ActorVitals field 8, are not crime_stat.
    expect(frame([...m(1, v(8, 3)), ...m(2, v(7, 5))]).crimeStat, 0);
  });

  test(
    'crime stat rejects oversized varints without affecting other fields',
    () {
      for (final value in [
        BigInt.parse('4294967296'),
        BigInt.parse('9223372036854775808'),
        BigInt.parse('18446744073709551615'),
      ]) {
        final frame = decodeTelemetry([
          ...m(1, v(1, 23)),
          ...m(6, [
            ...m(1, m(3, f(1, 25))),
            ...m(2, [...v(2, 3), ...v(4, 42), ...signedVarint(8, value)]),
          ]),
        ]);
        expect(frame.sequence, BigInt.from(23));
        expect(frame.frame.crimeStat, isNull);
        expect(HudData.fromFrame(frame.frame).crimeStat, isNull);
        expect(frame.frame.role, 3);
        expect(frame.frame.uecBalance, BigInt.from(42));
        expect(frame.frame.hunger!.current, 25);
      }
    },
  );

  test('crime stat uses last scalar across merged states and fresh frames', () {
    TelemetryFrame frame(List<int> first, List<int> second) => decodeTelemetry([
      ...m(1, []),
      ...m(6, m(2, first)),
      ...m(6, m(2, second)),
    ]).frame;

    expect(frame(v(8, 5), []).crimeStat, 5);
    expect(frame(v(8, 5), v(8, 0)).crimeStat, 0);
    expect(frame(v(8, 0xffffffff + 1), v(8, 3)).crimeStat, 3);
    expect(frame(v(8, 3), v(8, 0xffffffff + 1)).crimeStat, isNull);
    expect(frame([], []).crimeStat, 0);
    expect(decodeTelemetry(m(1, [])).frame.crimeStat, isNull);
  });

  test('actor vitals use ActorFrame field one and preserve gauge presence', () {
    TelemetryFrame frame(List<int>? vitals) => decodeTelemetry([
      ...m(1, []),
      ...m(6, [if (vitals != null) ...m(1, vitals)]),
    ]).frame;
    final absent = frame(null);
    expect(absent.health, isNull);
    expect(absent.oxygen, isNull);
    expect(absent.hunger, isNull);
    expect(absent.thirst, isNull);
    expect(absent.bodyTemperature, isNull);
    expect(absent.heartRate, isNull);
    expect(absent.gravity, isNull);
    expect(absent.pressure, isNull);
    expect(absent.intoxicationLevel, isNull);

    final empty = frame([]);
    expect(empty.hunger, isNull);
    expect(empty.thirst, isNull);
    expect(empty.heartRate, 0);
    expect(empty.gravity, 0);
    expect(empty.pressure, 0);
    expect(empty.intoxicationLevel, 0);

    final decoded = frame([
      ...m(1, [...f(1, 80), ...f(2, 100)]),
      ...m(2, [...f(1, 90), ...f(2, 100)]),
      ...m(3, [...f(1, 25.5), ...f(2, 100)]),
      ...m(4, [...f(1, 0), ...f(2, 80)]),
      ...m(5, [...f(1, 36.5), ...f(2, 40)]),
      ...f(7, 72),
      ...f(8, 1),
      ...f(9, 0.5),
      ...v(10, 2),
    ]);
    expect(decoded.actorStatePresent, isFalse);
    expect(decoded.health!.current, 80);
    expect(decoded.health!.max, 100);
    expect(decoded.oxygen!.current, 90);
    expect(decoded.oxygen!.max, 100);
    expect(decoded.hunger!.current, 25.5);
    expect(decoded.hunger!.max, 100);
    expect(decoded.thirst!.current, 0);
    expect(decoded.thirst!.max, 80);
    expect(decoded.bodyTemperature!.current, 36.5);
    expect(decoded.bodyTemperature!.max, 40);
    expect(decoded.heartRate, 72);
    expect(decoded.gravity, 1);
    expect(decoded.pressure, 0.5);
    expect(decoded.intoxicationLevel, 2);

    final defaults = frame([...m(3, []), ...m(4, f(2, 0))]);
    expect(defaults.hunger!.current, 0);
    expect(defaults.hunger!.max, 0);
    expect(defaults.thirst!.current, 0);
    expect(defaults.thirst!.max, 0);
  });

  test(
    'actor vitals merge singular messages and reject non-finite readings',
    () {
      final decoded = decodeTelemetry([
        ...m(1, []),
        ...m(6, m(1, m(3, [...f(1, 10), ...f(2, 20)]))),
        ...m(
          6,
          m(1, [
            ...m(3, f(1, 15)),
            ...m(4, [...f(1, double.nan), ...f(2, double.infinity)]),
            ...f(7, double.negativeInfinity),
            ...signedVarint(10, BigInt.from(-1)),
          ]),
        ),
      ]).frame;
      expect(decoded.hunger!.current, 15);
      expect(decoded.hunger!.max, 20);
      expect(decoded.thirst, isNotNull);
      expect(decoded.thirst!.current, isNull);
      expect(decoded.thirst!.max, isNull);
      expect(decoded.heartRate, isNull);
      expect(decoded.intoxicationLevel, -1);
      final next = decodeTelemetry([...m(1, []), ...m(6, m(1, []))]).frame;
      expect(next.hunger, isNull);
      expect(next.thirst, isNull);
    },
  );

  test('incoming missile annunciator uses official path and presence', () {
    TelemetryFrame frame(List<int> vehicle) =>
        decodeTelemetry([...m(1, []), ...m(3, m(2, vehicle))]).frame;
    expect(frame([]).missileWarningState, isNull);
    expect(frame(m(7, [])).missileWarningState, 0);
    for (final state in [0, 1, 2, 3, 4, 5, 6, 99]) {
      final result = frame(m(7, v(10, state)));
      expect(result.missileWarningState, state);
      expect(
        HudData.fromFrame(result).incomingMissile,
        state >= 3 && state <= 6,
      );
    }
    final merged = frame([...m(7, v(10, 3)), ...m(7, v(10, 1))]);
    expect(merged.missileWarningState, 1);
    final threats = frame(m(7, [...v(9, 4), ...v(10, 6)]));
    expect(threats.vehicleWarnings, isEmpty);
    expect(HudData.fromFrame(threats).incomingMissile, isTrue);
  });

  test(
    'each annunciator exposes minor and major flashing and steady warnings',
    () {
      for (final indicator in VehicleAnnunciator.values) {
        for (final state in [0, 1, 2, 3, 4, 5, 6, 99]) {
          final frame = decodeTelemetry([
            ...m(1, []),
            ...m(3, m(2, m(7, v(indicator.field, state)))),
          ]).frame;
          expect(frame.vehicleWarnings, switch (state) {
            3 || 4 => {indicator: AnnunciatorSeverity.minor},
            5 || 6 => {indicator: AnnunciatorSeverity.major},
            _ => isEmpty,
          });
        }
      }
    },
  );

  test('optional overall vehicle health decodes field 11', () {
    TelemetryFrame frame(List<int> vehicle) =>
        decodeTelemetry([...m(1, []), ...m(3, m(2, vehicle))]).frame;
    expect(frame([]).vehicleHealth, isNull);
    expect(frame(f(11, 0)).vehicleHealth, 0);
    expect(frame(f(11, 0.75)).vehicleHealth, 0.75);
    expect(frame(f(11, 1)).vehicleHealth, 1);
    expect(frame(f(11, double.nan)).vehicleHealth, isNull);
    expect(frame(f(11, double.infinity)).vehicleHealth, isNull);
    expect(decodeTelemetry(m(1, [])).frame.vehicleHealth, isNull);
  });

  test(
    'radar height uses instrument field seven rather than sea level field six',
    () {
      TelemetryFrame frame(List<int> instruments) => decodeTelemetry([
        ...m(1, []),
        ...m(3, m(2, m(8, m(3, instruments)))),
      ]).frame;
      expect(frame([...f(6, 1234), ...f(7, 37)]).radarAltitude, 37);
      expect(frame([...f(6, 1234), ...f(7, 0)]).radarAltitude, 0);
      expect(frame(f(6, 1234)).radarAltitude, 0);
      expect(decodeTelemetry(m(1, [])).frame.radarAltitude, isNull);
    },
  );

  test('optional and non-finite fields never reuse previous values', () {
    final badInstruments = m(3, [
      ...f(1, double.negativeInfinity),
      ...f(7, double.nan),
      ...f(8, double.infinity),
      ...m(4, f(1, double.negativeInfinity)),
    ]);
    final decoded = decodeTelemetry([
      ...m(1, []),
      ...m(3, m(2, [...m(8, badInstruments), ...m(13, v(1, 4))])),
    ]).frame;
    expect(decoded.radarAltitude, isNull);
    expect(decoded.speedMetersPerSecond, isNull);
    expect(decoded.verticalSpeed, isNull);
    expect(decoded.gForce, isNull);
    expect(decoded.quantumTraveling, isTrue);
    expect(decoded.destination, isNull);
    expect(decoded.quantumEtaSeconds, isNull);
  });

  test('decodes ordered repeated location names and empty entries', () {
    final response = [
      ...m(1, []),
      ...m(
        6,
        m(2, [
          ...m(6, [
            ...m(1, [
              ...m(1, utf8.encode('system-id')),
              ...m(2, utf8.encode('星系')),
            ]),
            ...m(1, m(1, utf8.encode('body-id'))),
            ...m(1, []),
          ]),
          // A second occurrence of the singular location merges its repeated names.
          ...m(6, [
            ...m(1, m(2, utf8.encode('卫星或地点'))),
            ...m(2, m(2, utf8.encode('Stanton System'))),
          ]),
        ]),
      ),
    ];
    final location = decodeTelemetry(response).frame.location!;
    expect(location.hierarchy.map((entry) => entry.name).toList(), [
      '星系',
      'body-id',
      null,
      '卫星或地点',
    ]);
    expect(location.hierarchy.first.id, 'system-id');
    expect(location.hierarchy[1].displayName, isNull);
    expect(location.hierarchy[2].id, isNull);
    expect(location.jurisdiction?.name, 'Stanton System');
    expect(location.displayHierarchy, ['星系', 'body-id', '卫星或地点']);
    expect(
      TelemetryLocation(jurisdiction: location.jurisdiction).displayHierarchy,
      ['Stanton System'],
    );
    expect(() => location.hierarchy.clear(), throwsUnsupportedError);
  });

  test('location is a new snapshot when hierarchy changes or disappears', () {
    List<int> response(List<List<int>>? names) => [
      ...m(1, []),
      ...m(
        6,
        m(
          2,
          names == null ? [] : m(6, [for (final name in names) ...m(1, name)]),
        ),
      ),
    ];
    final first = decodeTelemetry(
      response([m(2, utf8.encode('System')), m(2, utf8.encode('First'))]),
    ).frame;
    final second = decodeTelemetry(
      response([m(2, utf8.encode('System')), m(2, utf8.encode('Second'))]),
    ).frame;
    final empty = decodeTelemetry(response([])).frame;
    final absent = decodeTelemetry(response(null)).frame;
    expect(first.location!.hierarchy.last.name, 'First');
    expect(second.location!.hierarchy.last.name, 'Second');
    expect(empty.location!.hierarchy, isEmpty);
    expect(absent.location, isNull);
    expect(decodeTelemetry(m(1, [])).frame.location, isNull);
  });

  test(
    'float32 radar altitude sentinel and its predecessor decode correctly',
    () {
      double float32Bits(int bits) => (ByteData(
        4,
      )..setUint32(0, bits, Endian.little)).getFloat32(0, Endian.little);
      double? decodeHeight(double value) => decodeTelemetry([
        ...m(1, []),
        ...m(3, m(2, m(8, m(3, f(7, value))))),
      ]).frame.radarAltitude;
      final predecessor = float32Bits(0x7f7ffffe);
      expect(float32Bits(0x7f7fffff), radarAltitudeSentinel);
      expect(decodeHeight(predecessor), predecessor);
      for (final value in [
        radarAltitudeSentinel,
        -1.0,
        double.nan,
        double.infinity,
        double.negativeInfinity,
      ]) {
        expect(decodeHeight(value), isNull);
      }
      expect(decodeHeight(0), 0);
    },
  );
  test('wire snapshots reach HUD without stale locations or invalid ETA', () {
    List<int> response(int sequence, String? location, double height) => [
      ...m(1, v(1, sequence)),
      ...m(
        6,
        m(2, [
          ...v(2, 1),
          if (location != null) ...m(6, m(1, m(2, utf8.encode(location)))),
        ]),
      ),
      ...m(3, m(2, m(8, m(3, [...f(1, 10), ...f(7, height), ...f(8, -5)])))),
    ];
    final first = HudData.fromFrame(
      decodeTelemetry(response(1, 'First', 100)).frame,
    );
    final second = HudData.fromFrame(
      decodeTelemetry(response(2, 'Second', radarAltitudeSentinel)).frame,
    );
    final third = HudData.fromFrame(
      decodeTelemetry(response(3, null, 0)).frame,
    );
    expect(first.location!.hierarchy.single.name, 'First');
    expect(first.landingEta, 20);
    expect(first.pathAngleDegrees, closeTo(-30, 1e-10));
    expect(second.location!.hierarchy.single.name, 'Second');
    expect(second.hasValidAltitude, isFalse);
    expect(second.landingEta, isNull);
    expect(second.pathAngleDegrees, isNull);
    expect(third.location, isNull);
    expect(third.hasValidAltitude, isTrue);
  });

  test('dispose closes the current session without notifications', () async {
    final session = FakeSession();
    final service = TelemetryService(sessionFactory: (_) => session);
    await service.connect('test');
    var notifications = 0;
    service.addListener(() => notifications++);
    service.dispose();
    await settle();
    expect(session.closed, isTrue);
    expect(notifications, 0);
  });

  test('stale frozen frames are cleared and retry succeeds', () async {
    final sessions = <FakeSession>[];
    final service = TelemetryService(
      sessionFactory: (_) {
        final s = FakeSession();
        sessions.add(s);
        return s;
      },
      staleAfter: const Duration(milliseconds: 80),
      retryInitial: const Duration(milliseconds: 30),
      retryMaximum: const Duration(milliseconds: 60),
    );
    await service.connect('test');
    sessions.first.controller.add(decodeTelemetry(packet()));
    await settle();
    expect(service.status, TelemetryStatus.connected);
    sessions.first.controller.add(decodeTelemetry(packet()));
    await Future<void>.delayed(const Duration(milliseconds: 75));
    expect(service.status, TelemetryStatus.stale);
    expect(service.frame, isNull);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(sessions.length, 2);
    expect(sessions.first.closed, true);
    sessions.last.controller.add(decodeTelemetry(packet(sequence: 2)));
    await settle();
    expect(service.status, TelemetryStatus.connected);
    await service.disconnect();
    expect(service.frame, isNull);
    expect(service.status, TelemetryStatus.disconnected);
    expect(sessions.last.closed, true);
    service.dispose();
  });

  test(
    'authentication rejection stops retry and never reveals errors',
    () async {
      final sessions = <FakeSession>[];
      final service = TelemetryService(
        sessionFactory: (_) {
          final s = FakeSession();
          sessions.add(s);
          return s;
        },
        retryInitial: const Duration(milliseconds: 10),
        retryMaximum: const Duration(milliseconds: 20),
      );
      await service.connect('secret');
      sessions.single.controller.addError(GrpcError.unauthenticated('secret'));
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(service.status, TelemetryStatus.unauthenticated);
      expect(service.errorMessage, isNot(contains('secret')));
      expect(sessions.length, 1);
      expect(sessions.single.closed, true);
      await service.connect('new');
      expect(sessions.length, 2);
      await service.disconnect();
      service.dispose();
    },
  );

  test('disconnect prevents later retries', () async {
    final sessions = <FakeSession>[];
    final service = TelemetryService(
      sessionFactory: (_) {
        final s = FakeSession();
        sessions.add(s);
        return s;
      },
      retryInitial: const Duration(milliseconds: 40),
      retryMaximum: const Duration(milliseconds: 40),
    );
    await service.connect('test');
    sessions.single.controller.addError(GrpcError.unavailable('offline'));
    await settle();
    expect(service.status, TelemetryStatus.error);
    await service.disconnect();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(sessions.length, 1);
    service.dispose();
  });
}
