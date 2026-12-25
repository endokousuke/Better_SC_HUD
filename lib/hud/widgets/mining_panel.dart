import 'dart:async';

import 'package:flutter/material.dart';

import '../../telemetry/telemetry_frame.dart';
import '../mining/wiki_mining_api.dart';
import 'hud_theme.dart';
import 'hud_window_components.dart';

class MiningPanel extends StatefulWidget {
  const MiningPanel({super.key, required this.location, required this.api});

  final TelemetryLocation location;
  final WikiMiningApi api;

  @override
  State<MiningPanel> createState() => _MiningPanelState();
}

class _MiningPanelState extends State<MiningPanel> {
  MiningMethod _method = MiningMethod.ship;
  late String _locationKey;
  late String _locationName;
  late Future<List<MiningMineral>?> _results;
  List<MiningMineral>? _previousResults;
  bool _retryingDetails = false;
  Timer? _retryTimer;
  final _automaticAttempts = <(String, MiningMethod), int>{};
  static const _maxAutomaticAttempts = 2;

  @override
  void initState() {
    super.initState();
    _scan();
  }

  @override
  void didUpdateWidget(covariant MiningPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.api != widget.api ||
        _locationKey != WikiMiningApi.locationKey(widget.location.hierarchy)) {
      _scan();
    }
  }

  @override
  void dispose() {
    _retryTimer?.cancel();
    super.dispose();
  }

  void _scan({List<MiningMineral>? previousResults, bool manual = false}) {
    _retryTimer?.cancel();
    _previousResults = previousResults;
    _retryingDetails = previousResults != null;
    final location = widget.location;
    _locationKey = WikiMiningApi.locationKey(location.hierarchy);
    _locationName =
        location.hierarchy.reversed
            .map((entry) => entry.name)
            .nonNulls
            .firstOrNull ??
        '未知地点';
    final api = widget.api;
    final method = _method;
    late final Future<List<MiningMineral>?> results;
    results = api.resolveLocation(location).then((resolved) async {
      if (!mounted || !identical(_results, results)) return null;
      if (resolved == null) return null;
      setState(() => _locationName = resolved.name);
      final minerals = await api.minerals(
        resolved,
        method,
        retryFailedDetails: previousResults != null,
        onProgress: (minerals) {
          if (mounted && identical(_results, results)) {
            setState(() => _previousResults = minerals);
          }
        },
      );
      if (mounted && identical(_results, results) && !manual) {
        final key = (resolved.uuid, method);
        final attempts = _automaticAttempts[key] ?? 0;
        if (attempts < _maxAutomaticAttempts &&
            minerals.any((mineral) => mineral.detailFailed)) {
          _retryTimer = Timer(const Duration(seconds: 1), () {
            _automaticAttempts[key] = attempts + 1;
            setState(() => _scan(previousResults: minerals));
          });
        }
      }
      return minerals;
    });
    _results = results;
  }

  void _selectMethod(MiningMethod method) {
    if (_method == method) return;
    setState(() {
      _method = method;
      _scan();
    });
  }

  @override
  Widget build(BuildContext context) => HudWindowSection(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Row(
          children: [
            Icon(Icons.terrain, color: hudCyan, size: 20),
            SizedBox(width: 8),
            Text(
              '矿物分布',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(_locationName, style: const TextStyle(color: hudCyan)),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          children: [
            for (final method in MiningMethod.values)
              ChoiceChip(
                label: Text(method.label),
                selected: method == _method,
                showCheckmark: false,
                backgroundColor: hudCardColor,
                selectedColor: hudCyan.withValues(alpha: 0.18),
                side: BorderSide(
                  color: method == _method ? hudCyan : hudCardBorder,
                ),
                onSelected: (_) => _selectMethod(method),
              ),
          ],
        ),
        const SizedBox(height: 12),
        FutureBuilder<List<MiningMineral>?>(
          future: _results,
          builder: (context, snapshot) {
            final waiting = snapshot.connectionState != ConnectionState.done;
            final minerals = waiting ? _previousResults : snapshot.data;
            final retrying = waiting || (_retryTimer?.isActive ?? false);
            if (waiting && minerals == null) {
              return const _ScanningLabel();
            }
            if (snapshot.hasError) {
              return Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text('无法获取矿物数据', style: TextStyle(color: hudRed)),
                  TextButton(
                    onPressed: () => setState(_scan),
                    child: const Text('重试'),
                  ),
                ],
              );
            }
            if (minerals == null || minerals.isEmpty) {
              return Text(
                minerals == null ? 'Wiki 未找到对应地点' : '此地点暂无该方式的矿物数据',
                style: const TextStyle(color: hudMuted),
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('相对生成概率', style: TextStyle(color: hudMuted)),
                if (minerals.any((mineral) => mineral.detailFailed) ||
                    (waiting && _retryingDetails))
                  Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (retrying)
                        const Text(
                          '正在重试失败项……',
                          style: TextStyle(color: hudCyan),
                        )
                      else
                        const Text(
                          '部分矿物详情获取失败',
                          style: TextStyle(color: hudMuted),
                        ),
                      if (!retrying)
                        TextButton(
                          onPressed: () => setState(
                            () =>
                                _scan(previousResults: minerals, manual: true),
                          ),
                          child: const Text('重试失败项'),
                        ),
                    ],
                  ),
                for (final mineral in minerals) _MineralRow(mineral),
              ],
            );
          },
        ),
      ],
    ),
  );
}

class _ScanningLabel extends StatefulWidget {
  const _ScanningLabel();

  @override
  State<_ScanningLabel> createState() => _ScanningLabelState();
}

class _ScanningLabelState extends State<_ScanningLabel>
    with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 800),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const label = Text('扫描中……', style: TextStyle(color: hudCyan));
    if (MediaQuery.disableAnimationsOf(context)) return label;
    return FadeTransition(
      opacity: _pulse.drive(Tween(begin: 0.45, end: 1.0)),
      child: label,
    );
  }
}

class _MineralRow extends StatelessWidget {
  const _MineralRow(this.mineral);

  final MiningMineral mineral;

  @override
  Widget build(BuildContext context) {
    final low = mineral.minimumPercent;
    final high = mineral.maximumPercent;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(child: Text(mineral.name)),
              const SizedBox(width: 8),
              Text(
                mineral.probabilityLabel,
                style: TextStyle(color: high == null ? hudMuted : hudCyan),
              ),
            ],
          ),
          if (low != null && high != null) ...[
            const SizedBox(height: 4),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: ExcludeSemantics(
                child: Stack(
                  children: [
                    LinearProgressIndicator(
                      value: high / 100,
                      minHeight: 5,
                      backgroundColor: hudCardBorder,
                      color: hudCyan.withValues(alpha: 0.35),
                    ),
                    LinearProgressIndicator(
                      value: low / 100,
                      minHeight: 5,
                      backgroundColor: Colors.transparent,
                      color: hudCyan,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
