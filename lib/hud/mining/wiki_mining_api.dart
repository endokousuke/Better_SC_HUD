import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../telemetry/telemetry_frame.dart';
import 'mining_endpoints.dart';

enum MiningMethod {
  ship('ship', 'SpaceShip_Mineables', '飞船采矿'),
  roc('ground_vehicle', 'GroundVehicle_Mineables', 'ROC 采矿'),
  hand('fps', 'FPS_Mineables', '手持采矿');

  const MiningMethod(this.filter, this.group, this.label);

  final String filter;
  final String group;
  final String label;
}

typedef _Json = Map<String, dynamic>;
typedef _Query = Map<String, String>;

class MiningLocation {
  const MiningLocation(this.uuid, this.name);

  final String uuid;
  final String name;
}

class MiningMineral {
  const MiningMineral(
    this.name,
    this.minimumPercent,
    this.maximumPercent, {
    this.detailFailed = false,
    this.detailPending = false,
    this.uuid,
  });

  final String name;
  final double? minimumPercent;
  final double? maximumPercent;
  final bool detailFailed;
  final bool detailPending;
  final String? uuid;

  static String _percent(double value) =>
      '${value.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '')}%';

  String get probabilityLabel => switch ((minimumPercent, maximumPercent)) {
    (final double low, final double high) when low != high =>
      '${_percent(low)}–${_percent(high)}',
    (_, final double high) => _percent(high),
    _ when detailPending => '计算中……',
    _ => detailFailed ? '获取失败' : '暂无概率',
  };
}

class WikiMiningApi {
  WikiMiningApi({
    MiningEndpoints? endpoints,
    Future<Map<String, dynamic>> Function(Uri)? getJson,
  }) : _endpoints = endpoints ?? MiningEndpoints.defaults {
    _getJson = getJson ?? _readJson;
  }

  late final Future<_Json> Function(Uri) _getJson;
  final MiningEndpoints _endpoints;
  bool _closed = false;
  final _clients = <HttpClient>{};
  final _locations = <String, Future<MiningLocation?>>{};
  final _commodities = <(String, MiningMethod), Future<List<_Json>>>{};
  final _distributions =
      <(String, MiningMethod), Future<List<MiningMineral>>>{};
  final _details = <String, Future<_Json>>{};
  final _progress =
      <(String, MiningMethod), ValueNotifier<List<MiningMineral>?>>{};

  static String locationKey(Iterable<TelemetryLocationName> hierarchy) =>
      jsonEncode([
        for (final entry in hierarchy)
          if (entry.name != null) [entry.id?.trim(), entry.displayName?.trim()],
      ]);

  static bool hasLocalLocation(TelemetryLocation location) =>
      location.hierarchy.skip(1).any((entry) => entry.name != null);

  Future<MiningLocation?> resolveLocation(TelemetryLocation location) async {
    final hierarchy = location.hierarchy;
    final index = hierarchy.lastIndexWhere((entry) => entry.name != null);
    if (index < 1) return null;
    final key = locationKey(hierarchy);
    return _cached(_locations, key, () {
      _log('Resolving current location. Telemetry hierarchy: $key');
      return _findLocation(hierarchy[index], hierarchy.take(index));
    });
  }

  Future<MiningLocation?> _findLocation(
    TelemetryLocationName entry,
    Iterable<TelemetryLocationName> ancestors,
  ) async {
    final id = entry.id?.trim() ?? '';
    final display = entry.displayName?.trim() ?? '';
    final candidates = <String, _Json>{};
    _Json? match;
    final nameFirst =
        id.isNotEmpty &&
        display.contains(' ') &&
        _normalize(display) == _normalize(id);
    if (nameFirst) {
      for (final item in await _all('/locations', {'filter[name]': display})) {
        candidates[item['uuid'] as String] = item;
      }
      match = _bestMatch(candidates.values, entry, ancestors);
    }
    if (match == null && _uuid.hasMatch(id)) {
      final location = await _get('/locations/$id');
      if (location['data'] case final _Json data) {
        candidates[id] = data;
      }
      match = _bestMatch(candidates.values, entry, ancestors);
    } else if (match == null && id.isNotEmpty) {
      // Telemetry can prefix a Lagrange point's Wiki tag with RR_.
      final wikiTag = _lagrangeTelemetryId.firstMatch(id)?.group(1);
      for (final tag in {id, ?wikiTag}) {
        if (tag != id) _log('Trying Wiki Lagrange tag "$tag" for "$id"');
        for (final item in await _all('/locations', {'filter[tag]': tag})) {
          candidates[item['uuid'] as String] = item;
        }
        match = _bestMatch(candidates.values, entry, ancestors, lookupId: tag);
        if (match != null) break;
      }
    }
    if (match == null) {
      final names = {
        if (!nameFirst) display,
        id.replaceAll(RegExp(r'[_-]+'), ' '),
      }..remove('');
      for (final name in names) {
        for (final item in await _all('/locations', {'filter[name]': name})) {
          candidates[item['uuid'] as String] = item;
        }
        match = _bestMatch(candidates.values, entry, ancestors);
        if (match != null) break;
      }
    }
    if (match == null) {
      _log(
        'No unique Wiki match for "${entry.name}" '
        '(ID: "$id", candidates: ${candidates.length})',
      );
      return null;
    }
    _log(
      'Matched "${entry.name}" to Wiki location '
      '"${match['name']}" (${match['uuid']})',
    );
    return MiningLocation(
      match['uuid'] as String,
      display.isNotEmpty ? display : match['name'] as String,
    );
  }

  static final _uuid = RegExp(
    r'^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$',
    caseSensitive: false,
  );
  static final _lagrangeTelemetryId = RegExp(
    r'^RR_([A-Z]{3}_L[1-5])$',
    caseSensitive: false,
  );

  static String _normalize(Object? value) => value is String
      ? value.toLowerCase().replaceAll(RegExp(r'[\s_\-]+'), '')
      : '';

  static _Json? _bestMatch(
    Iterable<_Json> candidates,
    TelemetryLocationName entry,
    Iterable<TelemetryLocationName> ancestors, {
    String? lookupId,
  }) {
    final id = _normalize(lookupId ?? entry.id);
    final display = _normalize(entry.displayName);
    final context = {
      for (final ancestor in ancestors) ...[
        _normalize(ancestor.id),
        _normalize(ancestor.displayName),
      ],
    }..remove('');
    _Json? match;
    var bestScore = 0;
    for (final item in candidates) {
      final tag = _normalize((item['tag'] as _Json?)?['name']);
      final matchesId =
          id.isNotEmpty && (tag == id || _normalize(item['uuid']) == id);
      final names = {
        _normalize(item['name']),
        _normalize(item['slug']),
        _normalize(item['designation']),
      }..remove('');
      if (!matchesId && !names.contains(id) && !names.contains(display)) {
        continue;
      }
      final parent = item['parent'] as _Json?;
      final star = item['star'] as _Json?;
      final score =
          (matchesId ? 4 : 1) +
          (context.contains(_normalize(parent?['name'])) ? 2 : 0) +
          (context.contains(_normalize(star?['name'])) ||
                  context.contains(_normalize(item['system']))
              ? 1
              : 0);
      if (score > bestScore) {
        bestScore = score;
        match = item;
      } else if (score == bestScore) {
        match = null;
      }
    }
    return match;
  }

  Future<List<MiningMineral>> minerals(
    MiningLocation location,
    MiningMethod method, {
    bool retryFailedDetails = false,
    ValueChanged<List<MiningMineral>>? onProgress,
  }) async {
    final key = (location.uuid, method);
    final previous = _distributions[key];
    List<MiningMineral>? previousResults;
    if (retryFailedDetails && previous != null) {
      final results = await previous;
      if (results.any((mineral) => mineral.detailFailed) &&
          identical(_distributions[key], previous)) {
        _distributions.remove(key);
        previousResults = results;
      }
    }
    final result = _cached(_distributions, key, () async {
      final progress = ValueNotifier<List<MiningMineral>?>(null);
      _progress[key] = progress;
      try {
        final local = await _cached(
          _commodities,
          key,
          () => _localCommodities(location, method),
        );
        final known = {
          for (final mineral in previousResults ?? <MiningMineral>[])
            if (!mineral.detailFailed) mineral.uuid: mineral,
        };
        final minerals = [
          for (final item in local)
            known[item['uuid']] ??
                MiningMineral(
                  item['name'] as String,
                  null,
                  null,
                  detailPending: true,
                ),
        ];
        progress.value = List.unmodifiable(minerals);
        var next = 0;
        Future<void> loadDetails() async {
          while (next < local.length) {
            final index = next++;
            if (!minerals[index].detailPending) continue;
            minerals[index] = await _mineral(local[index], location, method);
            progress.value = List.unmodifiable(minerals);
          }
        }

        await Future.wait([
          for (var worker = 0; worker < 4; worker++) loadDetails(),
        ]);
        minerals.sort((a, b) {
          final order = (b.maximumPercent ?? -1).compareTo(
            a.maximumPercent ?? -1,
          );
          return order != 0 ? order : a.name.compareTo(b.name);
        });
        return minerals;
      } finally {
        if (identical(_progress[key], progress)) _progress.remove(key);
      }
    });
    final progress = _progress[key];
    if (onProgress == null || progress == null) return result;
    void publish() {
      if (progress.value case final minerals?) onProgress(minerals);
    }

    progress.addListener(publish);
    try {
      publish();
      return await result;
    } finally {
      progress.removeListener(publish);
    }
  }

  Future<List<_Json>> _localCommodities(
    MiningLocation location,
    MiningMethod method,
  ) async {
    final commodities = await _all('/locations/${location.uuid}/commodities', {
      'filter[mineable]': 'true',
      'filter[${method.filter}]': 'true',
    });
    // The filter applies to commodities globally. Confirm the mining group
    // also occurs at this specific location.
    final local = commodities.where((item) {
      return _objects(item['locations']).any(
        (place) =>
            place['uuid'] == location.uuid &&
            _objects(
              place['entries'],
            ).any((entry) => entry['group_name'] == method.group),
      );
    }).toList();
    _log(
      '"${location.name}" (${location.uuid}), method ${method.filter}: '
      '${commodities.length} commodities returned, '
      '${local.length} match the local mining group',
    );
    return local;
  }

  Future<MiningMineral> _mineral(
    _Json item,
    MiningLocation location,
    MiningMethod method,
  ) async {
    final uuid = item['uuid'] as String;
    final name = item['name'] as String;
    final _Json detail;
    try {
      detail = await _cached(_details, uuid, () async {
        final response = await _get('/commodities/$uuid');
        if (response['data'] case final _Json data) return data;
        throw const FormatException('Expected a Wiki commodity detail');
      });
    } catch (error) {
      _log(
        'Could not load details for "$name" ($uuid) at '
        '"${location.name}", method ${method.filter} (${error.runtimeType})',
      );
      return MiningMineral(name, null, null, detailFailed: true, uuid: uuid);
    }
    double? minimum;
    double? maximum;
    for (final place in _objects(detail['locations'])) {
      if (place['uuid'] != location.uuid) continue;
      for (final deposit in _objects(place['resources'])) {
        if (deposit['group_name'] != method.group) continue;
        final low = _percent(deposit['relative_probability_min_percent']);
        final high = _percent(deposit['relative_probability_max_percent']);
        if (low == null || high == null || low > high) continue;
        minimum = minimum == null ? low : math.min(minimum, low);
        maximum = maximum == null ? high : math.max(maximum, high);
      }
    }
    if (minimum == null) {
      _log(
        'No valid relative probability for "$name" ($uuid) '
        'at "${location.name}" (${location.uuid}), method ${method.filter}',
      );
    }
    return MiningMineral(name, minimum, maximum, uuid: uuid);
  }

  static double? _percent(Object? value) =>
      value is num && value >= 0 && value <= 100 ? value.toDouble() : null;

  static Iterable<_Json> _objects(Object? value) =>
      value is List ? value.whereType<_Json>() : const [];

  Future<List<_Json>> _all(String path, _Query filters) async {
    final items = <_Json>[];
    for (var page = 1; ; page++) {
      final response = await _get(path, {
        ...filters,
        'page[size]': '200',
        'page[number]': '$page',
      });
      final data = response['data'];
      if (data is! List) throw const FormatException('Expected a Wiki list');
      items.addAll(data.cast<_Json>());
      final last = (response['meta'] as _Json?)?['last_page'];
      if (last is! int || page >= last) return items;
    }
  }

  Future<_Json> _get(String path, [_Query? query]) async {
    try {
      return await _request(_endpoints.primary, path, query);
    } on Exception catch (_) {
      if (_closed || _endpoints.primary == _endpoints.backup) rethrow;
      _log('Trying backup interface for $path');
      return _request(_endpoints.backup, path, query);
    }
  }

  Future<_Json> _request(Uri endpoint, String path, _Query? query) async {
    if (_closed) throw StateError('Wiki mining queries are disabled');
    final uri = endpoint.replace(path: '/api$path', queryParameters: query);
    _log('GET $uri');
    try {
      return await _getJson(uri);
    } catch (error) {
      final description = error is FormatException ? error.message : error;
      _log('GET $uri failed (${error.runtimeType}): $description');
      rethrow;
    }
  }

  static void _log(String message) {
    if (kDebugMode) debugPrint('[Wiki Mining] $message');
  }

  static Future<V> _cached<K, V>(
    Map<K, Future<V>> cache,
    K key,
    Future<V> Function() load,
  ) {
    final existing = cache.remove(key);
    if (existing != null) return cache[key] = existing;
    if (cache.length >= 96) cache.remove(cache.keys.first);
    late final Future<V> result;
    result = Future.sync(load).onError((Object error, stackTrace) {
      if (identical(cache[key], result)) cache.remove(key);
      Error.throwWithStackTrace(error, stackTrace);
    });
    return cache[key] = result;
  }

  void close() {
    _closed = true;
    for (final client in _clients) {
      client.close(force: true);
    }
  }

  Future<_Json> _readJson(Uri uri) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    _clients.add(client);
    try {
      return await (() async {
        final request = await client.getUrl(uri);
        request.headers.set(HttpHeaders.acceptHeader, 'application/json');
        final response = await request.close();
        if (response.statusCode == HttpStatus.notFound &&
            uri.pathSegments.length == 3 &&
            uri.pathSegments[1] == 'locations') {
          _log('HTTP 404 for ${uri.path}');
          return <String, dynamic>{};
        }
        if (response.statusCode != HttpStatus.ok) {
          throw HttpException('Wiki API HTTP ${response.statusCode}', uri: uri);
        }
        final json = jsonDecode(await response.transform(utf8.decoder).join());
        final isList =
            uri.path == '/api/locations' || uri.pathSegments.length == 4;
        if (json is! _Json ||
            (isList ? json['data'] is! List : json['data'] is! _Json)) {
          throw const FormatException('Unexpected Wiki response structure');
        }
        return json;
      })().timeout(const Duration(seconds: 20));
    } finally {
      _clients.remove(client);
      client.close(force: true);
    }
  }
}
