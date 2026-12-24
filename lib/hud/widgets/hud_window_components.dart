import 'package:flutter/material.dart';

import '../../telemetry/telemetry_service.dart';
import 'hud_theme.dart';

class HudWindowHeader extends StatelessWidget {
  const HudWindowHeader({
    super.key,
    required this.appVersion,
    required this.connected,
    required this.onEnterOverlay,
  });

  final String? appVersion;
  final bool connected;
  final VoidCallback? onEnterOverlay;

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    runSpacing: 14,
    spacing: 16,
    children: [
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: Image.asset(
              'asset/img/logo_full.png',
              key: const ValueKey('window-logo'),
              width: 100,
              height: 100,
              fit: BoxFit.contain,
              semanticLabel: 'Better SC HUD 标志',
            ),
          ),
          const SizedBox(width: 14),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'SC  /  FLIGHT SYSTEMS',
                  style: TextStyle(
                    color: hudCyan,
                    fontWeight: FontWeight.w700,
                    fontSize: 11,
                    letterSpacing: 2,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Better SC HUD',
                  style: TextStyle(fontSize: 28, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  '实时遥测 · 飞行状态与航行信息${appVersion == null ? '' : ' · v$appVersion'}',
                  style: const TextStyle(color: hudMuted),
                ),
              ],
            ),
          ),
        ],
      ),
      if (connected)
        FilledButton.tonalIcon(
          onPressed: onEnterOverlay,
          icon: const Icon(Icons.open_in_full, size: 18),
          label: const Text('进入 Overlay'),
        ),
    ],
  );
}

class TelemetryConnectionCard extends StatelessWidget {
  const TelemetryConnectionCard({
    super.key,
    required this.status,
    required this.passphrase,
    required this.onPassphraseChanged,
    required this.onConnect,
    required this.onDisconnect,
    required this.connectionError,
    required this.passphraseError,
  });

  final TelemetryStatus status;
  final TextEditingController passphrase;
  final ValueChanged<String> onPassphraseChanged;
  final VoidCallback onConnect;
  final VoidCallback? onDisconnect;
  final String? connectionError;
  final String? passphraseError;

  @override
  Widget build(BuildContext context) => HudWindowSection(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.cell_tower, color: hudCyan, size: 20),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                '遥测连接',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
              ),
            ),
            _StatusBadge(status: status),
          ],
        ),
        const SizedBox(height: 12),
        const Text(
          '在游戏设置中启用 Telemetry，复制通行短语后连接。',
          style: TextStyle(color: hudMuted, height: 1.5),
        ),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, constraints) {
            final input = TextField(
              controller: passphrase,
              onChanged: onPassphraseChanged,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              enableInteractiveSelection: true,
              decoration: const InputDecoration(
                labelText: '通行短语',
                hintText: '输入游戏提供的通行短语',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onSubmitted: (_) => onConnect(),
            );
            final actions = Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton(
                  onPressed: status == TelemetryStatus.connecting
                      ? null
                      : onConnect,
                  child: const Text('连接'),
                ),
                if (onDisconnect != null)
                  OutlinedButton(
                    onPressed: onDisconnect,
                    child: const Text('断开'),
                  ),
              ],
            );
            return constraints.maxWidth < 500
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [input, const SizedBox(height: 12), actions],
                  )
                : Row(
                    children: [
                      Expanded(child: input),
                      const SizedBox(width: 12),
                      actions,
                    ],
                  );
          },
        ),
        if (connectionError != null && connectionError!.trim().isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('连接说明：$connectionError', style: const TextStyle(color: hudRed)),
        ],
        if (passphraseError != null) ...[
          const SizedBox(height: 12),
          Text(passphraseError!, style: const TextStyle(color: hudRed)),
        ],
      ],
    ),
  );
}

class HudWindowSection extends StatelessWidget {
  const HudWindowSection({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: const Color(0xFF10232C),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: const Color(0xFF203D45)),
    ),
    child: child,
  );
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.status});
  final TelemetryStatus status;
  @override
  Widget build(BuildContext context) {
    final label = switch (status) {
      TelemetryStatus.disconnected => '未连接',
      TelemetryStatus.connecting => '连接中',
      TelemetryStatus.connected => '已连接',
      TelemetryStatus.unauthenticated => '认证失败',
      TelemetryStatus.stale => '数据已过期',
      TelemetryStatus.error => '连接错误',
    };
    final color = status == TelemetryStatus.connected
        ? hudCyan
        : status == TelemetryStatus.connecting
        ? const Color(0xFFFFCB79)
        : hudMuted;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(label, style: TextStyle(color: color, fontSize: 12)),
    );
  }
}
