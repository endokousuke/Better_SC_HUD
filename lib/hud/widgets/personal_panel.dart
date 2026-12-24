import 'package:flutter/material.dart';

import '../state/personal_environment.dart';
import '../state/vitals_tracker.dart';
import 'hud_theme.dart'
    show
        hudCardDecoration,
        hudCyan,
        hudGreen,
        hudMuted,
        hudRed,
        personalTextScale,
        personalOverlayWarningStyle;
import 'personal_environment_readings.dart';

const _balanceNoticeDecoration = BoxDecoration(
  gradient: LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0x50142D3A), Color(0x500A1721)],
  ),
  border: Border.fromBorderSide(BorderSide(color: Color(0x995AB5CB))),
  borderRadius: BorderRadius.all(Radius.circular(8)),
);
const _missing = '—';
const _nutritionColor = Color(0xFFE6A23C);
const _hydrationColor = Color(0xFF42A5F5);
const _overlayLabel = TextStyle(
  color: Color(0xBF65FF80),
  fontSize: 11.5 * personalTextScale,
  fontWeight: FontWeight.w500,
  height: 1.15,
  fontFamily: 'Consolas',
);
const _overlayValue = TextStyle(
  color: Color(0xBF65FF80),
  fontSize: 11.5 * personalTextScale,
  fontWeight: FontWeight.w600,
  height: 1.15,
  fontFamily: 'Consolas',
);

bool _showOverlayVital(VitalsReading reading) {
  final duration = reading.timeToTenPercent;
  return reading.status == VitalsStatus.tracking &&
      duration != null &&
      !duration.isNegative;
}

/// Displays independent snapshots of the food and water gauges.
///
/// Values are supplied by the caller; this widget does not sample or tick.
class PersonalPanel extends StatelessWidget {
  const PersonalPanel({
    super.key,
    required this.hunger,
    required this.thirst,
    this.environment,
    this.pressureKpa = false,
    this.overlay = false,
    this.showWithoutCountdowns = false,
  });

  final VitalsReading hunger;
  final VitalsReading thirst;
  final PersonalEnvironment? environment;
  final bool pressureKpa;
  final bool overlay;
  final bool showWithoutCountdowns;

  static bool hasOverlayContent(
    VitalsReading hunger,
    VitalsReading thirst, {
    PersonalEnvironment? environment,
  }) =>
      environment != null ||
      _showOverlayVital(hunger) ||
      _showOverlayVital(thirst);

  @override
  Widget build(BuildContext context) {
    final children = [
      if (!overlay || showWithoutCountdowns || _showOverlayVital(hunger))
        _VitalSection(
          id: 'hunger',
          label: 'NUTRITION',
          color: _nutritionColor,
          icon: Icons.restaurant,
          reading: hunger,
          overlay: overlay,
        ),
      if (!overlay || showWithoutCountdowns || _showOverlayVital(thirst))
        _VitalSection(
          id: 'thirst',
          label: 'HYDRATION',
          color: _hydrationColor,
          icon: Icons.water_drop_outlined,
          reading: thirst,
          overlay: overlay,
        ),
    ];
    return _PanelSurface(
      panelKey: const ValueKey('personal-panel'),
      overlay: overlay,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!overlay) ...[
            const Row(
              children: [
                Icon(Icons.monitor_heart_outlined, color: hudCyan, size: 19),
                SizedBox(width: 9),
                Text(
                  '个人状态',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 14 * personalTextScale,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 17),
          ],
          if (environment case final conditions?) ...[
            PersonalEnvironmentReadings(
              environment: conditions,
              overlay: overlay,
              pressureKpa: pressureKpa,
            ),
            if (children.isNotEmpty) SizedBox(height: overlay ? 6 : 12),
          ],
          LayoutBuilder(
            builder: (context, constraints) {
              if (!overlay &&
                  constraints.maxWidth.isFinite &&
                  constraints.maxWidth >= 400) {
                final width = (constraints.maxWidth - 12) / 2;
                return Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (final child in children)
                      SizedBox(width: width, child: child),
                  ],
                );
              }
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < children.length; i++) ...[
                    if (i > 0) SizedBox(height: overlay ? 2 : 12),
                    children[i],
                  ],
                ],
              );
            },
          ),
          if (environment?.radiationRate case final rate?
              when rate.isFinite && rate > 0) ...[
            SizedBox(height: overlay ? 6 : 12),
            _radiationWarning(rate),
          ],
        ],
      ),
    );
  }

  Widget _radiationWarning(double rate) {
    final label = Text(
      '检测到辐射：${rate.toStringAsPrecision(4)}',
      textAlign: overlay ? TextAlign.right : TextAlign.start,
      style: overlay
          ? personalOverlayWarningStyle
          : const TextStyle(
              color: hudRed,
              fontSize: 14 * personalTextScale,
              fontWeight: FontWeight.w700,
            ),
    );
    if (overlay) return label;
    return Row(
      children: [
        const Icon(Icons.warning_amber_rounded, size: 16, color: hudRed),
        const SizedBox(width: 5),
        Flexible(child: label),
      ],
    );
  }
}

class _VitalSection extends StatelessWidget {
  const _VitalSection({
    required this.id,
    required this.label,
    required this.color,
    required this.icon,
    required this.reading,
    required this.overlay,
  });

  final String id;
  final String label;
  final Color color;
  final IconData icon;
  final VitalsReading reading;
  final bool overlay;

  @override
  Widget build(BuildContext context) {
    final available = reading.status != VitalsStatus.unavailable;
    final replenishing = reading.status == VitalsStatus.replenishing;
    final percentage = reading.percentage;
    final validPercentage =
        available &&
        percentage != null &&
        percentage.isFinite &&
        percentage >= 0 &&
        percentage <= 100;
    final rate = reading.decreasePerMinute;
    final validRate = available && rate != null && rate.isFinite && rate >= 0;
    final duration = reading.timeToTenPercent;
    final validDuration = available && duration != null && !duration.isNegative;
    final percentText = validPercentage
        ? '${percentage.toStringAsFixed(1)}%'
        : _missing;
    final rateText = validRate ? '-${rate.toStringAsFixed(2)}%/m' : _missing;
    if (overlay) {
      return Column(
        key: ValueKey('$id-section'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 1,
            children: [
              Text(label, style: _overlayLabel),
              Text(
                percentText,
                key: ValueKey('$id-percentage'),
                style: _overlayValue,
              ),
              Text(rateText, key: ValueKey('$id-rate'), style: _overlayValue),
            ],
          ),
          Text(
            validDuration && !replenishing
                ? _formatDuration(duration)
                : _missing,
            key: ValueKey('$id-time'),
            textAlign: TextAlign.right,
            style: _overlayLabel,
          ),
        ],
      );
    }
    return Container(
      key: ValueKey('$id-section'),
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
                  style: const TextStyle(
                    color: hudMuted,
                    fontSize: 12 * personalTextScale,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Text(
            percentText,
            key: ValueKey('$id-percentage'),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 24 * personalTextScale,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          Semantics(
            label: '$label 剩余 ${validPercentage ? percentText : '数据不可用'}',
            child: ExcludeSemantics(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  key: ValueKey('$id-progress'),
                  value: validPercentage ? percentage / 100 : 0,
                  minHeight: 7,
                  color: color,
                  backgroundColor: const Color(0xFF29434A),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          if (replenishing)
            Text(
              '补给中',
              key: ValueKey('$id-replenishing'),
              style: const TextStyle(
                color: hudMuted,
                fontSize: 12 * personalTextScale,
              ),
            )
          else ...[
            _WindowReading(
              label: '每分钟消耗',
              value: validRate ? '${rate.toStringAsFixed(2)}%/分钟' : _missing,
              valueKey: ValueKey('$id-rate'),
            ),
            _WindowReading(
              label: '预计至 10%',
              value: validDuration ? _formatDuration(duration) : _missing,
              valueKey: ValueKey('$id-time'),
            ),
          ],
        ],
      ),
    );
  }
}

class _WindowReading extends StatelessWidget {
  const _WindowReading({
    required this.label,
    required this.value,
    required this.valueKey,
  });
  final String label;
  final String value;
  final Key valueKey;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    children: [
      Text(
        label,
        style: const TextStyle(
          color: hudMuted,
          fontSize: 12 * personalTextScale,
        ),
      ),
      Text(
        value,
        key: valueKey,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 12 * personalTextScale,
          fontWeight: FontWeight.w600,
        ),
      ),
    ],
  );
}

String _formatDuration(Duration duration) {
  final wholeMinutes = duration.inMinutes;
  final minutes =
      wholeMinutes +
      (duration.inMicroseconds % Duration.microsecondsPerMinute == 0 ? 0 : 1);
  return '${minutes ~/ 60}小时${minutes % 60}分钟';
}

/// Displays a balance and, when provided, its signed change.
///
/// Overlay mode is hidden when [change] is null; zero is a visible change.
class BalancePanel extends StatelessWidget {
  const BalancePanel({
    super.key,
    required this.balance,
    this.change,
    this.overlay = false,
    this.net,
    this.perHour,
  });

  final BigInt? balance;
  final BigInt? change;
  final bool overlay;
  final BigInt? net;
  final BigInt? perHour;

  @override
  Widget build(BuildContext context) {
    final delta = change;
    if (overlay && delta == null) {
      return const SizedBox.shrink(key: ValueKey('balance-panel'));
    }
    final labelColor = overlay ? const Color(0xFFD1E9F0) : hudMuted;
    return _PanelSurface(
      panelKey: const ValueKey('balance-panel'),
      overlay: overlay,
      overlayDecoration: _balanceNoticeDecoration,
      overlayPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Column(
        // The native overlay places this layer using its painted height.
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: overlay
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.start,
        children: [
          Wrap(
            alignment: overlay ? WrapAlignment.center : WrapAlignment.start,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            runSpacing: 4,
            children: [
              if (overlay)
                const Icon(
                  Icons.account_balance_wallet_outlined,
                  size: 17,
                  color: hudCyan,
                ),
              Text(
                'UEC 余额',
                style: TextStyle(
                  color: labelColor,
                  fontSize: overlay ? 16.5 : null,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                balance == null ? _missing : _groupInteger(balance!),
                key: const ValueKey('balance-value'),
                style: TextStyle(
                  color: Colors.white,
                  fontSize: overlay ? 20 : null,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (delta != null)
                Text(
                  '${delta > BigInt.zero ? '+' : ''}${_groupInteger(delta)}',
                  key: const ValueKey('balance-change'),
                  style: TextStyle(
                    color: delta > BigInt.zero
                        ? hudGreen
                        : delta < BigInt.zero
                        ? hudRed
                        : labelColor,
                    fontSize: overlay ? 20 : null,
                    fontWeight: FontWeight.w700,
                  ),
                ),
            ],
          ),
          if (net != null) ...[
            const SizedBox(height: 8),
            Wrap(
              alignment: overlay ? WrapAlignment.center : WrapAlignment.start,
              spacing: 24,
              runSpacing: 6,
              children: [
                for (final (label, amount) in [
                  ('本次净收益', net),
                  ('近 1 小时净收益', perHour),
                ])
                  Text.rich(
                    TextSpan(
                      text: '$label  ',
                      style: TextStyle(
                        color: labelColor,
                        fontSize: overlay ? 14.3 : 13,
                      ),
                      children: [
                        TextSpan(
                          text: amount == null
                              ? _missing
                              : '${_groupInteger(amount)} UEC',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: amount == null || amount == BigInt.zero
                                ? labelColor
                                : amount.isNegative
                                ? hudRed
                                : hudGreen,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

String _groupInteger(BigInt value) {
  final digits = value.abs().toString();
  final buffer = StringBuffer(value.isNegative ? '-' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
    buffer.write(digits[i]);
  }
  return buffer.toString();
}

class _PanelSurface extends StatelessWidget {
  const _PanelSurface({
    required this.panelKey,
    required this.overlay,
    required this.child,
    this.overlayDecoration,
    this.overlayPadding = EdgeInsets.zero,
  });

  final Key panelKey;
  final bool overlay;
  final Widget child;
  final BoxDecoration? overlayDecoration;
  final EdgeInsets overlayPadding;

  @override
  Widget build(BuildContext context) => Container(
    key: panelKey,
    padding: overlay ? overlayPadding : const EdgeInsets.all(16),
    decoration: overlay ? overlayDecoration : hudCardDecoration,
    child: child,
  );
}
