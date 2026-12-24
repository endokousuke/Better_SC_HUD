import 'package:flutter/material.dart';

import '../state/hud_data.dart';
import '../state/stopping_tracker.dart';

import 'hud_theme.dart';

List<String> _location(HudData data) {
  return data.location?.hierarchy
          .map((entry) => entry.name)
          .whereType<String>()
          .toList() ??
      const [];
}

class HudPanel extends StatelessWidget {
  const HudPanel({
    super.key,
    required this.data,
    this.feet = false,
    this.overlay = false,
    this.combat = false,
    this.showForAnyRole = false,
    this.stoppingEstimate,
  });
  final HudData? data;
  final bool feet;
  final bool overlay;
  final bool combat;
  final bool showForAnyRole;
  final StoppingEstimate? stoppingEstimate;

  @override
  Widget build(BuildContext context) {
    final frame = data;
    if (frame == null || (!showForAnyRole && !frame.allowed)) {
      return const SizedBox.shrink();
    }
    final roleLabel = frame.allowed
        ? (frame.role == 1 ? 'PILOT' : 'CREW')
        : null;
    final hasAltitude = frame.hasValidAltitude;
    final location = _location(frame);
    final stopping = combat || frame.quantumTraveling ? null : stoppingEstimate;
    final stoppingMetrics = stopping == null
        ? const <({String label, String value, String unit, IconData icon})>[]
        : [
            (
              label: '预计停止时间',
              value: stopping.seconds.toStringAsFixed(1),
              unit: 's',
              icon: Icons.timer_outlined,
            ),
            (
              label: '预计制动距离',
              value: stopping.meters.toStringAsFixed(0),
              unit: 'm',
              icon: Icons.straighten,
            ),
          ];
    final metrics =
        <
          ({
            String label,
            String value,
            String? unit,
            IconData icon,
            bool warning,
          })
        >[
          if (!combat)
            (
              label: '当前位置',
              value: location.isEmpty ? '—' : location.join(' / '),
              unit: null,
              icon: Icons.public,
              warning: false,
            ),
          (
            label: '飞船健康',
            value: formatNumber(
              frame.healthRatio == null ? null : frame.healthRatio! * 100,
              decimals: 0,
            ),
            unit: frame.healthRatio == null ? null : '%',
            icon: Icons.health_and_safety_outlined,
            warning: false,
          ),
          if (frame.quantumTraveling) ...[
            (
              label: '量子目的地',
              value: frame.destinationLabel,
              unit: null,
              icon: Icons.near_me_outlined,
              warning: false,
            ),
            (
              label: '预计抵达',
              value: formatDuration(frame.quantumEta),
              unit: null,
              icon: Icons.schedule,
              warning: false,
            ),
          ] else ...[
            if (!combat)
              (
                label: '当前过载',
                value: formatNumber(frame.g, decimals: 2),
                unit: 'G',
                icon: Icons.speed,
                warning: frame.highG,
              ),
            (
              label: '飞行速度',
              value: formatNumber(
                frame.speedMetersPerSecond == null ||
                        frame.speedMetersPerSecond! < 0
                    ? null
                    : frame.speedMetersPerSecond,
              ),
              unit: 'm/s',
              icon: Icons.flight,
              warning: false,
            ),
            if (hasAltitude) ...[
              (
                label: '垂直速度',
                value: formatNumber(
                  frame.speed == null
                      ? null
                      : frame.speed! * (feet ? 3.280839895 : 1),
                ),
                unit: feet ? 'ft/s' : 'm/s',
                icon: Icons.swap_vert,
                warning: false,
              ),
              (
                label: '雷达高度',
                value: BigInt.from(
                  frame.altitude! * (feet ? 3.280839895 : 1),
                ).toString(),
                unit: feet ? 'ft' : 'm',
                icon: Icons.height,
                warning: false,
              ),
              (
                label: '矢量角',
                value: formatNumber(frame.pathAngleDegrees),
                unit: '°',
                icon: Icons.trending_up,
                warning: false,
              ),
            ],
            if (!combat)
              (
                label: '起落架',
                value: switch (frame.landingGearState) {
                  1 => '已收起',
                  2 => '展开中',
                  3 => '已展开',
                  4 => '收起中',
                  _ => '—',
                },
                unit: null,
                icon: Icons.flight_land,
                warning: false,
              ),
            if (!combat)
              (
                label: '飞行模式',
                value: switch (frame.ifcsCoupled) {
                  true => '耦合',
                  false => '解耦',
                  null => '—',
                },
                unit: null,
                icon: Icons.flight_outlined,
                warning: frame.ifcsCoupled == false,
              ),
            if (hasAltitude && !combat)
              (
                label: '估算落地时间',
                value: formatDuration(frame.landingEta),
                unit: null,
                icon: Icons.timer_outlined,
                warning: frame.landingSoon,
              ),
          ],
        ];

    if (overlay) {
      return Column(
        key: const ValueKey('hud-panel'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  frame.quantumTraveling ? '量子航行' : '飞行仪表',
                  style: _overlayHeading,
                ),
              ),
              if (roleLabel != null) Text(roleLabel, style: _overlayHeading),
            ],
          ),
          const SizedBox(height: 5),
          const Divider(color: hudGreen, thickness: 1, height: 1),
          const SizedBox(height: 8),
          for (final metric in metrics)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 101.2,
                    child: Text(metric.label, style: _overlayLabel),
                  ),
                  Expanded(
                    child: Text(
                      '${metric.value}${metric.unit == null ? '' : ' ${metric.unit}'}',
                      key: metric.label == '当前过载'
                          ? const ValueKey('g-value')
                          : null,
                      textAlign: TextAlign.right,
                      style: metric.warning
                          ? _overlayValue.copyWith(color: hudRed)
                          : _overlayValue,
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 5),
          const Divider(color: hudGreen, thickness: 1, height: 1),
          if (stoppingMetrics.isNotEmpty) ...[
            const SizedBox(height: 5),
            for (final metric in stoppingMetrics)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    Expanded(child: Text(metric.label, style: _overlayLabel)),
                    Text(
                      '${metric.value} ${metric.unit}',
                      style: _overlayValue,
                    ),
                  ],
                ),
              ),
          ],
        ],
      );
    }
    return Container(
      key: const ValueKey('hud-panel'),
      padding: const EdgeInsets.all(20),
      decoration: hudCardDecoration,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(Icons.radar, color: hudCyan, size: 19),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  frame.quantumTraveling ? '量子航行' : '飞行仪表',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1,
                  ),
                ),
              ),
              if (roleLabel != null)
                Text(
                  roleLabel,
                  style: const TextStyle(
                    color: hudCyan,
                    fontSize: 11,
                    letterSpacing: 1.5,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 17),
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth < 400 ? 1 : 2;
              final width =
                  (constraints.maxWidth - (columns - 1) * 12) / columns;
              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final metric in metrics)
                    SizedBox(
                      width: width,
                      child: _Metric(
                        label: metric.label,
                        value: metric.value,
                        unit: metric.unit,
                        icon: metric.icon,
                        warning: metric.warning,
                      ),
                    ),
                  for (final metric in stoppingMetrics)
                    SizedBox(
                      width: width,
                      child: _Metric(
                        label: metric.label,
                        value: metric.value,
                        unit: metric.unit,
                        icon: metric.icon,
                      ),
                    ),
                ],
              );
            },
          ),
          if (!combat && !frame.quantumTraveling && hasAltitude) ...[
            const SizedBox(height: 14),
            const Text(
              '落地时间按当前垂直速度恒定估算，非碰撞预测',
              style: TextStyle(color: hudMuted, fontSize: 11),
            ),
          ],
        ],
      ),
    );
  }
}

const _overlayHeading = TextStyle(
  color: hudGreen,
  fontSize: 14.3,
  fontWeight: FontWeight.w500,
  letterSpacing: 1,
);
const _overlayLabel = TextStyle(
  color: hudGreen,
  fontSize: 14.3,
  fontWeight: FontWeight.w700,
);
const _overlayValue = TextStyle(
  color: hudGreen,
  fontSize: 16.5,
  fontWeight: FontWeight.w700,
  fontFamily: 'monospace',
);

class _Metric extends StatelessWidget {
  const _Metric({
    required this.label,
    required this.value,
    required this.icon,
    this.unit,
    this.warning = false,
  });
  final String label;
  final String value;
  final String? unit;
  final IconData icon;
  final bool warning;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: const Color(0xFF142E37),
      borderRadius: BorderRadius.circular(9),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 15, color: hudMuted),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(color: hudMuted, fontSize: 12),
              ),
            ),
          ],
        ),
        const SizedBox(height: 9),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 6,
          children: [
            Text(
              value,
              key: label == '当前过载' ? const ValueKey('g-value') : null,
              style: TextStyle(
                color: warning ? hudRed : Colors.white,
                fontSize: 24,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (unit != null)
              Text(
                unit!,
                style: const TextStyle(color: hudMuted, fontSize: 12),
              ),
          ],
        ),
      ],
    ),
  );
}
