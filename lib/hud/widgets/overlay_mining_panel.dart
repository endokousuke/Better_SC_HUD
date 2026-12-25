import 'package:flutter/material.dart';

import '../mining/wiki_mining_api.dart';
import 'hud_theme.dart';

class OverlayMiningPanel extends StatelessWidget {
  const OverlayMiningPanel({
    super.key,
    required this.method,
    required this.location,
    required this.minerals,
    required this.status,
  });

  final MiningMethod method;
  final String location;
  final List<MiningMineral>? minerals;
  final String? status;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(method.label, style: flightOverlayHeading),
      const SizedBox(height: 5),
      const Divider(color: hudGreen, thickness: 1, height: 1),
      const SizedBox(height: 8),
      _row('当前位置', location.isEmpty ? '—' : location),
      if (minerals?.isNotEmpty == true) ...[
        const SizedBox(height: 4),
        Text('相对生成概率', style: flightOverlayHeading),
        for (final mineral in minerals!)
          _row(mineral.name, mineral.probabilityLabel),
      ] else if (status case final message?)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Text(message, style: flightOverlayLabel),
        ),
      const SizedBox(height: 5),
      const Divider(color: hudGreen, thickness: 1, height: 1),
    ],
  );

  Widget _row(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 128, child: Text(label, style: flightOverlayLabel)),
        Expanded(child: Text(value, style: flightOverlayValue)),
      ],
    ),
  );
}
