import '../../telemetry/telemetry_frame.dart';

/// Local conditions displayed while the player is on foot or in EVA.
class PersonalEnvironment {
  const PersonalEnvironment({
    this.breathableAtmosphere,
    this.gravity,
    this.pressure,
    this.externalTemperature,
    this.radiationRate,
  });

  static PersonalEnvironment? fromFrame(TelemetryFrame frame) {
    if (!frame.actorStatePresent || frame.atMainMenu) return null;
    if (frame.locomotion != ActorLocomotion.onFoot &&
        frame.locomotion != ActorLocomotion.eva) {
      return null;
    }
    final environment = frame.environment;
    final radiation = environment?.ambientRadiationRate;
    final gravity = frame.gravity;
    final pressure = frame.pressure;
    return PersonalEnvironment(
      breathableAtmosphere: environment?.breathableAtmosphere,
      gravity: gravity != null && gravity.isFinite && gravity >= 0
          ? gravity
          : null,
      pressure: pressure != null && pressure.isFinite && pressure >= 0
          ? pressure
          : null,
      externalTemperature: environment?.externalTemperature,
      radiationRate: radiation != null && radiation.isFinite && radiation > 0
          ? radiation
          : null,
    );
  }

  final bool? breathableAtmosphere;
  final double? gravity;
  final double? pressure;
  final double? externalTemperature;
  final double? radiationRate;
}
