import 'package:flutter/material.dart';

import '../state/hud_data.dart' show formatNumber;
import '../state/personal_environment.dart';
import 'hud_theme.dart';

/// Environment readings above the food and water gauges.
class PersonalEnvironmentReadings extends StatelessWidget {
  const PersonalEnvironmentReadings({
    super.key,
    required this.environment,
    required this.overlay,
    this.pressureKpa = false,
  });

  final PersonalEnvironment environment;
  final bool overlay;
  final bool pressureKpa;

  @override
  Widget build(BuildContext context) {
    final breathable = environment.breathableAtmosphere;
    final gravity = environment.gravity;
    final temperature = environment.externalTemperature;
    final pressure = environment.pressure;
    final readings = [
      _text(
        switch (breathable) {
          true => '环境：可呼吸',
          false => '环境：不可呼吸',
          null => '环境：—',
        },
        Icons.air,
        warning: breathable == false,
      ),
      // Compare against the float32 representation of 1.2 from telemetry.
      _reading(
        '当前重力',
        gravity,
        'G',
        Icons.public,
        decimals: 2,
        warning: gravity != null && gravity > 1.2000000476837158,
      ),
      _reading(
        '环境气压',
        pressureKpa && pressure != null ? pressure * 100 : pressure,
        pressureKpa ? 'kPa' : 'atm',
        Icons.speed,
        decimals: 2,
        trimTrailingZeros: true,
      ),
      _reading(
        '外部温度',
        temperature,
        '°C',
        Icons.thermostat,
        decimals: 1,
        normalizeZero: true,
        warning: temperature != null && (temperature < -1 || temperature > 40),
      ),
    ];
    const key = ValueKey('personal-environment');
    if (overlay) {
      return Column(
        key: key,
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        spacing: 4,
        children: readings,
      );
    }
    return Wrap(
      key: key,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 18,
      runSpacing: 8,
      children: readings,
    );
  }

  Widget _reading(
    String label,
    double? value,
    String unit,
    IconData icon, {
    required int decimals,
    bool warning = false,
    bool trimTrailingZeros = false,
    bool normalizeZero = false,
  }) {
    var number = formatNumber(value, decimals: decimals);
    if (normalizeZero && (number == '0.0' || number == '-0.0')) {
      number = '0';
    }
    if (trimTrailingZeros && number.contains('.') && !number.contains('e')) {
      number = number.replaceFirst(RegExp(r'\.?0+$'), '');
    }
    return _text(
      '$label：$number${number == '—' ? '' : ' $unit'}',
      icon,
      warning: warning,
    );
  }

  Widget _text(String value, IconData icon, {bool warning = false}) {
    final color = warning ? hudRed : (overlay ? hudGreen : Colors.white);
    final label = Text(
      value,
      style: overlay && warning
          ? personalOverlayWarningStyle
          : TextStyle(
              color: color,
              fontSize: (overlay ? 11.5 : 14) * personalTextScale,
              fontWeight: overlay ? FontWeight.w600 : FontWeight.bold,
            ),
    );
    if (overlay) return label;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: warning ? hudRed : hudCyan),
        const SizedBox(width: 5),
        Flexible(child: label),
      ],
    );
  }
}
