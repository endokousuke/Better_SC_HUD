import 'package:flutter/material.dart';

import '../../telemetry/telemetry_frame.dart';
import 'hud_theme.dart';

class VehicleWarningStrip extends StatelessWidget {
  const VehicleWarningStrip({super.key, required this.warnings});

  final Map<VehicleAnnunciator, AnnunciatorSeverity> warnings;

  @override
  Widget build(BuildContext context) {
    return Center(
      heightFactor: 1,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          [
            for (final indicator in VehicleAnnunciator.values)
              if (warnings[indicator] case final severity?)
                _label(indicator, severity),
          ].join('  ·  '),
          key: const ValueKey('vehicle-warning-strip'),
          maxLines: 1,
          softWrap: false,
          style: const TextStyle(
            color: hudRed,
            fontSize: 16,
            fontWeight: FontWeight.bold,
            shadows: [Shadow(color: Colors.black, blurRadius: 4)],
          ),
        ),
      ),
    );
  }

  String _label(VehicleAnnunciator indicator, AnnunciatorSeverity severity) {
    final name = switch (indicator) {
      VehicleAnnunciator.power => '电力',
      VehicleAnnunciator.weapons => '武器',
      VehicleAnnunciator.thrusters => '推进器',
      VehicleAnnunciator.shields => '护盾',
      VehicleAnnunciator.cooling => '冷却',
      VehicleAnnunciator.quantumDrive => '量子引擎',
      VehicleAnnunciator.radar => '雷达',
      VehicleAnnunciator.proximity => '碰撞警报',
    };
    if (indicator == VehicleAnnunciator.proximity) return name;
    return '$name${severity == AnnunciatorSeverity.major ? '严重告警' : '告警'}';
  }
}
