// Selective decoder for the public Star Citizen 5.0.4 telemetry schema.
// Field paths and sources are documented in PROTOCOL.md.
import 'dart:convert';
import 'dart:typed_data';

import 'package:protobuf/protobuf.dart';

import 'telemetry_frame.dart';

const _actorDeadEvent = 2; // GAME_EVENT_TYPE_ACTOR_DEAD
const _actorEnterSeatEvent = 3;
const _actorLeaveSeatEvent = 4;

class DecodedTelemetry {
  const DecodedTelemetry(this.sequence, this.frame);
  final BigInt sequence;
  final TelemetryFrame frame;
}

UnknownFieldSet _parse(List<int> bytes) {
  if (bytes.length > 16 * 1024 * 1024) {
    throw const FormatException('Telemetry message too large');
  }
  final reader = CodedBufferReader(bytes, sizeLimit: 16 * 1024 * 1024);
  final fields = UnknownFieldSet()..mergeFromCodedBufferReader(reader);
  if (!reader.isAtEnd()) throw const FormatException('Invalid protobuf');
  return fields;
}

UnknownFieldSet? _message(UnknownFieldSet? parent, int field) {
  final parts = parent?.getField(field)?.lengthDelimited;
  if (parts == null || parts.isEmpty) return null;
  // Singular message occurrences merge rather than replacing each other.
  final result = UnknownFieldSet();
  for (final part in parts) {
    result.mergeFromUnknownFieldSet(_parse(part));
  }
  return result;
}

int _enum(UnknownFieldSet? parent, int field) =>
    parent?.getField(field)?.varints.lastOrNull?.toInt() ?? 0;

double? _float(UnknownFieldSet? parent, int field, {bool optional = false}) {
  if (parent == null) return null;
  final bits = parent.getField(field)?.fixed32s.lastOrNull;
  if (bits == null) return optional ? null : 0;
  final value = (ByteData(
    4,
  )..setUint32(0, bits, Endian.little)).getFloat32(0, Endian.little);
  return value.isFinite ? value : null;
}

Gauge? _gauge(UnknownFieldSet? parent, int field) {
  final gauge = _message(parent, field);
  if (gauge == null) return null;
  return Gauge(current: _float(gauge, 1), max: _float(gauge, 2));
}

BigInt? _int64(UnknownFieldSet? parent, int field) {
  if (parent == null) return null;
  final value = parent.getField(field)?.varints.lastOrNull;
  return BigInt.parse(value?.toStringUnsigned() ?? '0').toSigned(64);
}

int? _uint32(UnknownFieldSet? parent, int field) {
  if (parent == null) return null;
  final value = parent.getField(field)?.varints.lastOrNull;
  if (value == null) return 0;
  final unsigned = BigInt.parse(value.toStringUnsigned());
  if (unsigned > BigInt.from(0xffffffff)) return null;
  return unsigned.toInt();
}

String? _string(UnknownFieldSet? parent, int field) {
  final bytes = parent?.getField(field)?.lengthDelimited.lastOrNull;
  if (bytes == null) return null;
  final text = utf8.decode(bytes);
  return text.isEmpty ? null : text;
}

TelemetryLocation? _location(UnknownFieldSet? actor) {
  final location = _message(actor, 6);
  if (location == null) return null;
  final entries = location.getField(1)?.lengthDelimited ?? [];
  final jurisdiction = _message(location, 2);
  return TelemetryLocation(
    hierarchy: List.unmodifiable(
      entries.map((bytes) {
        final name = _parse(bytes);
        return TelemetryLocationName(
          id: _string(name, 1),
          displayName: _string(name, 2),
        );
      }),
    ),
    jurisdiction: jurisdiction == null
        ? null
        : TelemetryLocationName(
            id: _string(jurisdiction, 1),
            displayName: _string(jurisdiction, 2),
          ),
  );
}

Set<int> _eventTypes(UnknownFieldSet root) {
  final events = _message(root, 5)?.getField(1)?.lengthDelimited;
  return {
    if (events != null)
      for (final bytes in events) _enum(_parse(bytes), 1),
  };
}

DecodedTelemetry decodeTelemetry(List<int> bytes) {
  final root = _parse(bytes);
  final header = _message(root, 1);
  if (header == null) throw const FormatException('Telemetry header absent');
  final sequence = header.getField(1)?.varints.lastOrNull;
  // Sequence is a non-optional proto3 uint64, so absent means zero.
  final number = BigInt.parse(sequence?.toStringUnsigned() ?? '0');
  final actorFrame = _message(root, 6);
  final actor = _message(actorFrame, 2);
  final vitals = _message(actorFrame, 1);
  final environment = _message(actorFrame, 3);
  final events = _eventTypes(root);
  final vehicle = _message(_message(root, 3), 2);
  final flight = _message(vehicle, 8);
  final instruments = _message(flight, 3);
  final coupled = _message(_message(flight, 2), 1);
  final annunciators = _message(vehicle, 7);
  final annunciatorStates = {
    if (annunciators != null)
      for (final indicator in VehicleAnnunciator.values)
        indicator: _enum(annunciators, indicator.field),
  };
  final quantum = _message(vehicle, 13);
  final traveling = _enum(quantum, 1) == 4;
  final target = traveling ? _message(quantum, 4) : null;
  return DecodedTelemetry(
    number,
    TelemetryFrame(
      role: _enum(actor, 2),
      actorStatePresent: actor != null,
      actorDied: events.contains(_actorDeadEvent),
      actorChangedSeat:
          events.contains(_actorEnterSeatEvent) ||
          events.contains(_actorLeaveSeatEvent),
      seatName: _string(actor, 3),
      atMainMenu: _enum(_message(root, 9), 1) == 1,
      locomotion: switch (_enum(actor, 1)) {
        1 => ActorLocomotion.onFoot,
        2 => ActorLocomotion.eva,
        3 => ActorLocomotion.seated,
        _ => ActorLocomotion.unspecified,
      },
      environment: environment == null
          ? null
          : ActorEnvironment(
              breathableAtmosphere: _enum(environment, 3) != 0,
              externalTemperature: _float(environment, 1),
              ambientRadiationRate: _float(environment, 2),
            ),
      uecBalance: _int64(actor, 4),
      crimeStat: _uint32(actor, 8),
      health: _gauge(vitals, 1),
      oxygen: _gauge(vitals, 2),
      hunger: _gauge(vitals, 3),
      thirst: _gauge(vitals, 4),
      bodyTemperature: _gauge(vitals, 5),
      heartRate: _float(vitals, 7),
      gravity: _float(vitals, 8),
      pressure: _float(vitals, 9),
      intoxicationLevel: _int64(vitals, 10)?.toSigned(32).toInt(),
      radarAltitude: validRadarAltitude(_float(instruments, 7)),
      speedMetersPerSecond: _float(instruments, 1),
      verticalSpeed: _float(instruments, 8),
      gForce: _float(_message(instruments, 4), 1),
      vehicleHealth: _float(vehicle, 11, optional: true),
      ifcsCoupled: coupled == null ? null : _enum(coupled, 2) != 0,
      landingGearState: _message(
        flight,
        1,
      )?.getField(2)?.varints.lastOrNull?.toInt(),
      missileWarningState: annunciators == null
          ? null
          : _enum(annunciators, 10),
      vehicleWarnings: Map.unmodifiable({
        for (final MapEntry(:key, :value) in annunciatorStates.entries)
          if (value >= 3 && value <= 6)
            key: value <= 4
                ? AnnunciatorSeverity.minor
                : AnnunciatorSeverity.major,
      }),
      quantumTraveling: traveling,
      destination: TelemetryLocationName(
        id: _string(target, 1),
        displayName: _string(target, 2),
      ).name,
      quantumEtaSeconds: traveling ? _float(quantum, 5, optional: true) : null,
      location: _location(actor),
    ),
  );
}
