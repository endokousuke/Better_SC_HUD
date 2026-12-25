import 'dart:collection';
import 'dart:math' as math;

import '../../telemetry/telemetry_frame.dart';
import 'personal_environment.dart';

/// The baseline survives temporary telemetry gaps within a game session.
class EarningsSession {
  EarningsSession(this.openingBalance)
    : _balance = openingBalance,
      _hourBaseline = openingBalance;

  final BigInt openingBalance;
  BigInt _balance;
  BigInt _hourBaseline;
  final _changes = Queue<({Duration time, BigInt balance})>();

  BigInt get net => _balance - openingBalance;
  BigInt get lastHour => _balance - _hourBaseline;

  void update(BigInt balance, Duration now) {
    // Keep the last known balance at the cutoff, even during idle periods.
    final cutoff = now - const Duration(hours: 1);
    while (_changes.isNotEmpty && _changes.first.time <= cutoff) {
      _hourBaseline = _changes.removeFirst().balance;
    }
    if (balance == _balance) return;
    _balance = balance;
    _changes.add((time: now, balance: balance));
  }
}

/// Presentation data for a single telemetry frame. Never carries previous values.
class HudData {
  const HudData({
    required this.role,
    this.actorStatePresent = true,
    this.personalEnvironment,
    int? crimeStat,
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

  /// Copies all fields from the current snapshot, including location.
  factory HudData.fromFrame(TelemetryFrame frame) => HudData(
    role: frame.role,
    actorStatePresent: frame.actorStatePresent,
    personalEnvironment: PersonalEnvironment.fromFrame(frame),
    crimeStat: frame.crimeStat,
    radarAltitude: frame.radarAltitude,
    speedMetersPerSecond: frame.speedMetersPerSecond,
    verticalSpeed: frame.verticalSpeed,
    gForce: frame.gForce,
    vehicleHealth: frame.vehicleHealth,
    ifcsCoupled: frame.ifcsCoupled,
    landingGearState: frame.landingGearState,
    missileWarningState: frame.missileWarningState,
    vehicleWarnings:
        frame.actorStatePresent &&
            !frame.atMainMenu &&
            frame.locomotion != ActorLocomotion.onFoot &&
            frame.locomotion != ActorLocomotion.eva
        ? frame.vehicleWarnings
        : const {},
    quantumTraveling: frame.quantumTraveling,
    destination: frame.destination,
    quantumEtaSeconds: frame.quantumEtaSeconds,
    location: frame.location,
  );

  final int role;
  final bool actorStatePresent;
  final PersonalEnvironment? personalEnvironment;
  final int? _crimeStat;

  /// Unclamped uint32 crime stat; null when unavailable or invalid.
  int? get crimeStat => actorStatePresent ? validCrimeStat(_crimeStat) : null;

  final double? radarAltitude;
  final double? speedMetersPerSecond;
  final double? verticalSpeed;
  final double? gForce;
  final double? vehicleHealth;
  final bool? ifcsCoupled;
  final int? landingGearState;
  final int? missileWarningState;
  final Map<VehicleAnnunciator, AnnunciatorSeverity> vehicleWarnings;
  final bool quantumTraveling;
  final String? destination;
  final double? quantumEtaSeconds;
  final TelemetryLocation? location;

  bool get allowed => personalEnvironment == null && (role == 1 || role == 3);
  bool get personal =>
      actorStatePresent && (role == 0 || personalEnvironment != null);
  double? get altitude => validRadarAltitude(radarAltitude);

  /// UI can use this to hide both altitude and vertical speed in deep space.
  bool get hasValidAltitude => altitude != null;
  double? get speed => _finite(verticalSpeed) ? verticalSpeed : null;
  double? get g => _finite(gForce) ? gForce : null;
  bool get highG => g != null && g! > 10;
  double? get healthRatio =>
      _finite(vehicleHealth) && vehicleHealth! >= 0 && vehicleHealth! <= 1
      ? vehicleHealth
      : null;

  /// Minor and major, flashing or steady, indicate an active warning.
  bool get incomingMissile => switch (missileWarningState) {
    3 || 4 || 5 || 6 => true,
    _ => false,
  };

  /// Flight path angle relative to the local horizontal, in degrees.
  double? get pathAngleDegrees {
    final total = speedMetersPerSecond;
    final vertical = speed;
    if (quantumTraveling ||
        !hasValidAltitude ||
        !_finite(total) ||
        total! <= 0 ||
        vertical == null) {
      return null;
    }
    final ratio = vertical / total;
    // Independent float32 measurements can differ by roughly one ULP.
    const tolerance = 2e-7;
    if (!ratio.isFinite || ratio.abs() > 1 + tolerance) return null;
    return math.asin(ratio.clamp(-1.0, 1.0)) * 180 / math.pi;
  }

  double? get landingEta {
    final height = altitude;
    final velocity = speed;
    if (height == null || velocity == null || velocity > -0.1) return null;
    final result = height / -velocity;
    return result.isFinite ? result : null;
  }

  bool get landingSoon => landingEta != null && landingEta! < 10;

  double? get quantumEta =>
      quantumTraveling && _finite(quantumEtaSeconds) && quantumEtaSeconds! >= 0
      ? quantumEtaSeconds
      : null;
  String get destinationLabel {
    final value = destination?.trim();
    return value == null || value.isEmpty ? '—' : value;
  }
}

bool _finite(double? value) => value != null && value.isFinite;

String formatNumber(double? value, {int decimals = 1}) =>
    value == null || !value.isFinite ? '—' : value.toStringAsFixed(decimals);

String formatDuration(double? seconds) {
  if (seconds == null || !seconds.isFinite || seconds < 0) return '—';
  if (seconds >= 360000000) return '>99999 小时';
  final total = seconds.floor();
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final remainder = total % 60;
  if (hours > 0) {
    return '$hours:${minutes.toString().padLeft(2, '0')}:${remainder.toString().padLeft(2, '0')}';
  }
  return '$minutes:${remainder.toString().padLeft(2, '0')}';
}
