import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../telemetry/telemetry_frame.dart';
import 'wiki_mining_api.dart';

class OverlayMiningState extends ChangeNotifier {
  MiningMethod? method;
  List<MiningMineral>? minerals;
  String? status;
  String? _locationKey;
  int _generation = 0;

  void cycle() {
    final methods = MiningMethod.values;
    method = methods[((method?.index ?? -1) + 1) % methods.length];
    _locationKey = null;
  }

  void clear() {
    method = null;
    _generation++;
    _locationKey = null;
    minerals = null;
    status = null;
  }

  void update(TelemetryLocation? location, WikiMiningApi Function() api) {
    final currentMethod = method;
    if (currentMethod == null) return;
    final key = WikiMiningApi.locationKey(location?.hierarchy ?? const []);
    if (_locationKey == key) return;
    _locationKey = key;
    final generation = ++_generation;
    minerals = null;
    if (location == null || !WikiMiningApi.hasLocalLocation(location)) {
      status = '暂无可查询地点';
      return;
    }
    status = '扫描中……';
    unawaited(_load(api(), location, currentMethod, generation));
  }

  Future<void> _load(
    WikiMiningApi api,
    TelemetryLocation location,
    MiningMethod method,
    int generation,
  ) async {
    try {
      final resolved = await api.resolveLocation(location);
      if (_generation != generation) return;
      if (resolved == null) {
        status = 'Wiki 未找到对应地点';
      } else {
        final results = await api.minerals(
          resolved,
          method,
          onProgress: (rows) {
            if (_generation != generation || rows.isEmpty) return;
            minerals = rows;
            notifyListeners();
          },
        );
        if (_generation != generation) return;
        minerals = results;
        status = results.isEmpty ? '此地点暂无该方式的矿物数据' : null;
      }
    } catch (_) {
      if (_generation != generation) return;
      status = '无法获取矿物数据';
    }
    notifyListeners();
  }

  @override
  void dispose() {
    clear();
    super.dispose();
  }
}
