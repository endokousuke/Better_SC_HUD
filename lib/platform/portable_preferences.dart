import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

class _WriteQueue {
  Future<void> pending = Future.value();
}

/// Settings beside the executable; the passphrase is intentionally separate.
class PortablePreferences extends SharedPreferencesAsync {
  PortablePreferences({File? file, SharedPreferencesAsync? legacy})
    : file =
          file ??
          File(
            '${File(Platform.resolvedExecutable).parent.path}${Platform.pathSeparator}hud_settings.json',
          ),
      _legacy = legacy ?? SharedPreferencesAsync();

  final File file;
  final SharedPreferencesAsync _legacy;
  static const _defaults = <String, Object>{
    'audio_enabled': true,
    'audio_volume': 1.0,
    'audio_over_g_enabled': true,
    'audio_pull_up_enabled': true,
    'audio_altitude_enabled': true,
    'audio_rwr_enabled': true,
    'audio_death_enabled': true,
    'audio_receipt_enabled': true,
    'altitude_feet': false,
    'pressure_kpa': false,
    'mining_enabled': false,
    'hotkey': 116,
    'script_hotkey': 118,
    'script_enabled': true,
    'panel_hotkey': 119,
    'mining_hotkey': 120,
    'crime_override': 0,
    'hud_position_x': 1.0,
    'hud_position_y': 0.5,
    'overlay_scale_percent': 100,
  };
  late final Future<Map<String, Object?>> _loaded = _load();
  final _writes = _WriteQueue();
  static int _temporarySequence = 0;

  Future<Map<String, Object?>> _load() async {
    if (await file.exists()) {
      if (await file.length() > 65536) {
        throw const FormatException('Settings file too large');
      }
      final text = (await file.readAsString()).replaceFirst(
        RegExp(r'^\uFEFF'),
        '',
      );
      final decoded = jsonDecode(text);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Expected a JSON object');
      }
      return Map<String, Object?>.from(decoded);
    }
    final values = <String, Object?>{..._defaults};
    try {
      final previous = await _legacy.getAll();
      for (final key in _defaults.keys) {
        if (previous.containsKey(key)) values[key] = previous[key];
      }
    } catch (_) {
      // Older settings are optional; retain defaults if unavailable.
    }
    await _writeFile(values);
    return values;
  }

  Future<void> _writeFile(Map<String, Object?> values) async {
    final temp = File('${file.path}.$pid.${_temporarySequence++}.tmp');
    try {
      await temp.writeAsString(
        '${const JsonEncoder.withIndent('  ').convert(values)}\n',
        flush: true,
      );
      await temp.rename(file.path);
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }

  Future<void> _set(String key, Object value) {
    final result = Completer<void>();
    _writes.pending = _writes.pending.then((_) async {
      try {
        final values = await _loaded;
        final next = <String, Object?>{...values, key: value};
        await _writeFile(next);
        values[key] = value;
        result.complete();
      } catch (error, stack) {
        result.completeError(error, stack);
      }
    });
    return result.future;
  }

  @override
  Future<bool?> getBool(String key) async =>
      (await _loaded)[key] is bool ? (await _loaded)[key] as bool : null;

  @override
  Future<int?> getInt(String key) async =>
      (await _loaded)[key] is int ? (await _loaded)[key] as int : null;

  @override
  Future<double?> getDouble(String key) async {
    final value = (await _loaded)[key];
    return value is num ? value.toDouble() : null;
  }

  @override
  Future<List<String>?> getStringList(String key) async {
    final value = (await _loaded)[key];
    return value is List && value.every((item) => item is String)
        ? List<String>.from(value)
        : null;
  }

  @override
  Future<void> setBool(String key, bool value) => _set(key, value);

  @override
  Future<void> setInt(String key, int value) => _set(key, value);

  @override
  Future<void> setDouble(String key, double value) => _set(key, value);

  @override
  Future<void> setStringList(String key, List<String> value) =>
      _set(key, List<String>.of(value));
}
