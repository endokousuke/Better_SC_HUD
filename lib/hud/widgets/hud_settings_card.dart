import 'package:flutter/material.dart';

import 'hud_theme.dart';
import 'hud_window_components.dart';

class HudSettingsCard extends StatelessWidget {
  const HudSettingsCard({
    super.key,
    required this.feet,
    required this.onFeetChanged,
    required this.pressureKpa,
    required this.onPressureKpaChanged,
    required this.miningEnabled,
    required this.onMiningEnabled,
    required this.onEditMiningEndpoints,
    required this.audioEnabled,
    required this.audioReady,
    required this.onAudioEnabled,
    required this.audioVolume,
    required this.onAudioVolume,
    required this.audioChannels,
    required this.onAudioChannel,
    required this.crimeOverride,
    required this.onCrimeOverride,
    required this.windowControlsEnabled,
    required this.hotkey,
    required this.combatHotkey,
    required this.scriptHotkey,
    required this.panelHotkey,
    required this.miningHotkey,
    required this.scriptEnabled,
    required this.onScriptEnabled,
    required this.onHotkey,
    required this.onCombatHotkey,
    required this.onScriptHotkey,
    required this.onPanelHotkey,
    required this.onMiningHotkey,
    required this.combat,
    required this.onCombatChanged,
    required this.overlayScalePercent,
    required this.onOverlayScale,
    required this.positionEditor,
    required this.settingsError,
    required this.windowError,
  });

  final bool feet;
  final ValueChanged<bool> onFeetChanged;
  final bool pressureKpa;
  final ValueChanged<bool> onPressureKpaChanged;
  final bool miningEnabled;
  final ValueChanged<bool> onMiningEnabled;
  final VoidCallback onEditMiningEndpoints;
  final bool audioEnabled;
  final bool audioReady;
  final ValueChanged<bool> onAudioEnabled;
  final double audioVolume;
  final ValueChanged<double> onAudioVolume;
  final Map<String, bool> audioChannels;
  final void Function(String, bool) onAudioChannel;
  final int crimeOverride;
  final ValueChanged<int?> onCrimeOverride;
  final bool windowControlsEnabled;
  final int hotkey;
  final int combatHotkey;
  final int scriptHotkey;
  final int panelHotkey;
  final int miningHotkey;
  final bool scriptEnabled;
  final ValueChanged<bool> onScriptEnabled;
  final ValueChanged<int?> onHotkey;
  final ValueChanged<int?> onCombatHotkey;
  final ValueChanged<int?> onScriptHotkey;
  final ValueChanged<int?> onPanelHotkey;
  final ValueChanged<int?> onMiningHotkey;
  final bool combat;
  final ValueChanged<bool> onCombatChanged;
  final int overlayScalePercent;
  final ValueChanged<int?> onOverlayScale;
  final Widget positionEditor;
  final String? settingsError;
  final String? windowError;

  @override
  Widget build(BuildContext context) => HudWindowSection(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Row(
          children: [
            Icon(Icons.tune, color: hudCyan, size: 20),
            SizedBox(width: 10),
            Text(
              '显示设置',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 28,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('高度单位'),
                const SizedBox(width: 14),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('米')),
                    ButtonSegment(value: true, label: Text('英尺')),
                  ],
                  selected: {feet},
                  onSelectionChanged: (value) => onFeetChanged(value.first),
                ),
              ],
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('环境气压单位'),
                const SizedBox(width: 14),
                SegmentedButton<bool>(
                  key: const ValueKey('pressure-unit'),
                  segments: const [
                    ButtonSegment(value: false, label: Text('atm')),
                    ButtonSegment(value: true, label: Text('kPa')),
                  ],
                  selected: {pressureKpa},
                  onSelectionChanged: (value) =>
                      onPressureKpaChanged(value.first),
                ),
              ],
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('声音提示'),
                const SizedBox(width: 14),
                Switch(
                  key: const ValueKey('audio-enabled'),
                  value: audioEnabled,
                  onChanged: audioReady ? onAudioEnabled : null,
                ),
              ],
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('矿物查询'),
                const SizedBox(width: 14),
                Switch(
                  key: const ValueKey('mining-enabled'),
                  value: miningEnabled,
                  onChanged: onMiningEnabled,
                ),
                TextButton(
                  onPressed: onEditMiningEndpoints,
                  child: const Text('接口设置'),
                ),
              ],
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('犯罪等级'),
                const SizedBox(width: 14),
                DropdownButton<int>(
                  key: const ValueKey('crime-override'),
                  value: crimeOverride,
                  onChanged: onCrimeOverride,
                  items: [
                    const DropdownMenuItem(value: 0, child: Text('真实')),
                    for (var level = 1; level <= 5; level++)
                      DropdownMenuItem(value: level, child: Text('$level 级')),
                  ],
                ),
              ],
            ),
            _hotkeyControl('切换快捷键', 'overlay-hotkey', hotkey, onHotkey, {
              combatHotkey,
              scriptHotkey,
              panelHotkey,
              miningHotkey,
            }),
            _hotkeyControl(
              '战斗模式快捷键',
              'combat-hotkey',
              combatHotkey,
              onCombatHotkey,
              {hotkey, scriptHotkey, panelHotkey, miningHotkey},
            ),
            _hotkeyControl(
              '惊喜?',
              'script-hotkey',
              scriptHotkey,
              onScriptHotkey,
              {hotkey, combatHotkey, panelHotkey, miningHotkey},
            ),
            _hotkeyControl(
              '信息面板切换快捷键',
              'panel-hotkey',
              panelHotkey,
              onPanelHotkey,
              {hotkey, combatHotkey, scriptHotkey, miningHotkey},
            ),
            _hotkeyControl(
              'Overlay 采矿快捷键',
              'mining-hotkey',
              miningHotkey,
              onMiningHotkey,
              {hotkey, combatHotkey, scriptHotkey, panelHotkey},
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('惊喜快捷键开关'),
                const SizedBox(width: 14),
                Switch(
                  key: const ValueKey('script-enabled'),
                  value: scriptEnabled,
                  onChanged: onScriptEnabled,
                ),
              ],
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('战斗精简模式'),
                const SizedBox(width: 14),
                Switch(
                  key: const ValueKey('combat-mode'),
                  value: combat,
                  onChanged: onCombatChanged,
                ),
              ],
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Overlay 大小'),
                const SizedBox(width: 14),
                DropdownButton<int>(
                  key: const ValueKey('overlay-scale'),
                  value: overlayScalePercent,
                  onChanged: onOverlayScale,
                  items: [
                    for (var scale = 50; scale <= 200; scale += 10)
                      DropdownMenuItem(value: scale, child: Text('$scale%')),
                  ],
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            const Text('音频音量'),
            Expanded(
              child: Overlay.wrap(
                alwaysSizeToContent: true,
                clipBehavior: Clip.none,
                child: Slider(
                  key: const ValueKey('audio-volume'),
                  value: audioVolume,
                  onChanged: audioReady ? onAudioVolume : null,
                ),
              ),
            ),
            SizedBox(width: 42, child: Text('${(audioVolume * 100).round()}%')),
          ],
        ),
        Wrap(
          spacing: 20,
          children: [
            for (final (key, label) in [
              ('over_g', '过载'),
              ('pull_up', '拉起'),
              ('altitude', '高度'),
              ('rwr', '导弹'),
              ('death', '死亡语音'),
              ('receipt', '到账'),
            ])
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(label),
                  Switch(
                    key: ValueKey('audio-$key'),
                    value: audioChannels[key]!,
                    onChanged: audioReady
                        ? (value) => onAudioChannel(key, value)
                        : null,
                  ),
                ],
              ),
          ],
        ),
        const SizedBox(height: 18),
        positionEditor,
        const SizedBox(height: 10),
        const Text(
          '快捷键会同时传递给游戏，也可能触发游戏内绑定；Overlay 在部分游戏或权限环境下可能不可用。',
          style: TextStyle(color: hudMuted, fontSize: 12, height: 1.5),
        ),
        if (settingsError != null) ...[
          const SizedBox(height: 10),
          Text(settingsError!, style: const TextStyle(color: hudRed)),
        ],
        if (windowError != null) ...[
          const SizedBox(height: 10),
          Text(windowError!, style: const TextStyle(color: hudRed)),
        ],
      ],
    ),
  );
  Widget _hotkeyControl(
    String label,
    String key,
    int value,
    ValueChanged<int?> onChanged,
    Set<int> reservedKeys,
  ) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(label),
      const SizedBox(width: 14),
      DropdownButton<int>(
        key: ValueKey(key),
        value: value,
        onChanged: windowControlsEnabled ? onChanged : null,
        items: [
          for (var i = 1; i <= 12; i++)
            DropdownMenuItem(
              value: 0x6F + i,
              enabled: !reservedKeys.contains(0x6F + i),
              child: Text('F$i'),
            ),
        ],
      ),
    ],
  );
}

class HudPositionEditor extends StatelessWidget {
  const HudPositionEditor({
    super.key,
    required this.positionX,
    required this.positionY,
    required this.xInput,
    required this.yInput,
    required this.onMove,
    required this.onSave,
    required this.onSubmit,
  });

  final double positionX;
  final double positionY;
  final TextEditingController xInput;
  final TextEditingController yInput;
  final void Function(double, double) onMove;
  final VoidCallback onSave;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text('HUD 位置', style: TextStyle(fontWeight: FontWeight.bold)),
      const SizedBox(height: 6),
      const Text(
        '拖动示意预览或输入百分比；0% 和 100% 对应可移动范围的两端。',
        style: TextStyle(color: hudMuted, fontSize: 12),
      ),
      const SizedBox(height: 10),
      LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth.clamp(1.0, 480.0);
          final height = width * 9 / 16;
          final markerWidth = width * 0.3;
          final markerHeight = height * 0.3;
          void move(Offset delta) => onMove(
            positionX + delta.dx / (width - markerWidth),
            positionY + delta.dy / (height - markerHeight),
          );
          return Container(
            key: const ValueKey('position-preview'),
            width: width,
            height: height,
            decoration: BoxDecoration(border: Border.all(color: hudMuted)),
            child: Stack(
              children: [
                Align(
                  alignment: Alignment(positionX * 2 - 1, positionY * 2 - 1),
                  child: GestureDetector(
                    key: const ValueKey('position-marker'),
                    onPanUpdate: (details) => move(details.delta),
                    onPanEnd: (_) => onSave(),
                    onPanCancel: onSave,
                    child: Container(
                      width: markerWidth,
                      height: markerHeight,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        border: Border.all(color: hudGreen),
                      ),
                      child: const Text(
                        'HUD',
                        style: TextStyle(color: hudGreen, fontSize: 12),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
      const SizedBox(height: 10),
      _positionControl(
        '水平',
        positionX,
        xInput,
        (value) => onMove(value, positionY),
      ),
      _positionControl(
        '垂直',
        positionY,
        yInput,
        (value) => onMove(positionX, value),
      ),
    ],
  );

  Widget _positionControl(
    String label,
    double value,
    TextEditingController controller,
    ValueChanged<double> onChanged,
  ) => Row(
    children: [
      Text(label),
      Expanded(
        // Keep Slider's value-indicator portal in its own semantics subtree.
        // Flutter Windows can otherwise reject updates and crash on rebuild.
        child: Overlay.wrap(
          alwaysSizeToContent: true,
          clipBehavior: Clip.none,
          child: Slider(
            value: value,
            onChanged: onChanged,
            onChangeEnd: (_) => onSave(),
          ),
        ),
      ),
      SizedBox(
        width: 76,
        child: TextField(
          key: ValueKey('position-$label'),
          controller: controller,
          keyboardType: const TextInputType.numberWithOptions(
            decimal: true,
            signed: true,
          ),
          decoration: InputDecoration(labelText: '$label %', isDense: true),
          onSubmitted: (_) => onSubmit(),
          onEditingComplete: onSubmit,
        ),
      ),
    ],
  );
}
