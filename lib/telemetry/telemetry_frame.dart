/// Largest finite IEEE-754 float32, observed as the deep-space altitude sentinel.
const double radarAltitudeSentinel = 3.4028234663852886e+38;

/// Null for missing, non-finite, negative, or sentinel/out-of-range altitudes.
double? validRadarAltitude(double? value) =>
    value != null &&
        value.isFinite &&
        value >= 0 &&
        value < radarAltitudeSentinel
    ? value
    : null;

/// A protocol uint32, or null for a missing or out-of-range value.
int? validCrimeStat(int? value) =>
    value != null && value >= 0 && value <= 0xffffffff ? value : null;

/// A protocol LocationName; either name may be absent or empty.
class TelemetryLocationName {
  const TelemetryLocationName({this.id, this.displayName});

  final String? id;
  final String? displayName;

  /// Prefer the localized name, falling back to the stable ID.
  String? get name {
    final display = displayName?.trim();
    if (display != null && display.isNotEmpty) return display;
    final stableId = id?.trim();
    return stableId == null || stableId.isEmpty ? null : stableId;
  }
}

/// Ordered outermost first; entry types are not supplied by the protocol.
class TelemetryLocation {
  const TelemetryLocation({this.hierarchy = const [], this.jurisdiction});

  final List<TelemetryLocationName> hierarchy;
  final TelemetryLocationName? jurisdiction;

  Iterable<String> get displayHierarchy {
    if (hierarchy.isNotEmpty) {
      return hierarchy.map((entry) => entry.name).nonNulls;
    }
    final fallback = jurisdiction?.name;
    return fallback == null ? const [] : [fallback];
  }
}

/// A present protocol Gauge; non-finite readings are represented by null.
class Gauge {
  const Gauge({required this.current, required this.max});

  final double? current;
  final double? max;
}

enum ActorLocomotion { unspecified, onFoot, eva, seated }

enum VehicleAnnunciator {
  power(1),
  weapons(2),
  thrusters(3),
  shields(4),
  cooling(5),
  quantumDrive(6),
  radar(7),
  proximity(8);

  const VehicleAnnunciator(this.field);
  final int field;
}

enum AnnunciatorSeverity { minor, major }

/// A present ActorEnvironment message. A missing message is represented by null.
class ActorEnvironment {
  const ActorEnvironment({
    required this.breathableAtmosphere,
    this.externalTemperature,
    this.ambientRadiationRate,
  });

  final bool breathableAtmosphere;
  final double? externalTemperature;
  final double? ambientRadiationRate;
}

/// A single snapshot. Missing parent messages are represented by null values.
class TelemetryFrame {
  const TelemetryFrame({
    required this.role,
    this.actorStatePresent = true,
    this.actorDied = false,
    this.atMainMenu = false,
    this.locomotion = ActorLocomotion.unspecified,
    this.seatName,
    this.actorChangedSeat = false,
    this.environment,
    this.uecBalance,
    int? crimeStat,
    this.health,
    this.oxygen,
    this.hunger,
    this.thirst,
    this.bodyTemperature,
    this.heartRate,
    this.gravity,
    this.pressure,
    this.intoxicationLevel,
    this.radarAltitude,
    this.speedMetersPerSecond,
    this.verticalSpeed,
    this.gForce,
    this.vehicleHealth,
    this.ifcsCoupled,
    this.landingGearState,
    this.missileWarningState,
    this.vehicleWarnings = const {},
    this.quantumTraveling = false,
    this.destination,
    this.quantumEtaSeconds,
    this.location,
    // Keep the named constructor parameter public while storing it privately.
    // ignore: prefer_initializing_formals
  }) : _crimeStat = crimeStat;

  /// Compatibility value: 0 when actor state is absent. Check presence first.
  final int role;
  final bool actorStatePresent;

  /// A discrete player-character death event reported in this frame.
  final bool actorDied;
  final bool atMainMenu;
  final ActorLocomotion locomotion;
  final String? seatName;
  final bool actorChangedSeat;
  final ActorEnvironment? environment;

  /// Signed int64 balance; null when actor state is absent.
  final BigInt? uecBalance;

  final int? _crimeStat;

  /// ActorState crime_stat uint32; null if unavailable or outside uint32.
  /// A decoded present state with an omitted scalar has value zero.
  int? get crimeStat => actorStatePresent ? validCrimeStat(_crimeStat) : null;

  final Gauge? health;
  final Gauge? oxygen;
  final Gauge? hunger;
  final Gauge? thirst;
  final Gauge? bodyTemperature;

  /// Null when vitals are absent or the float is non-finite.
  final double? heartRate;
  final double? gravity;
  final double? pressure;
  final int? intoxicationLevel;
  final double? radarAltitude;

  /// Total speed in meters per second, distinct from vertical speed.
  final double? speedMetersPerSecond;
  final double? verticalSpeed;
  final double? gForce;

  /// Official optional overall vehicle health ratio, from 0 to 1.
  final double? vehicleHealth;

  /// IFCS coupled mode's active state; null when its message is absent.
  final bool? ifcsCoupled;

  /// Official optional landing gear deployment enum; null when absent.
  final int? landingGearState;

  /// Official VehicleAnnunciator.misl enum, null when annunciators are absent.
  final int? missileWarningState;
  final Map<VehicleAnnunciator, AnnunciatorSeverity> vehicleWarnings;
  final bool quantumTraveling;
  final String? destination;
  final double? quantumEtaSeconds;
  final TelemetryLocation? location;
}
