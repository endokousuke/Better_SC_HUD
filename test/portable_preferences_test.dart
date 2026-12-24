import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sc_better_hud/platform/portable_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  late Directory directory;
  late File file;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('hud-settings-test-');
    file = File('${directory.path}${Platform.pathSeparator}hud_settings.json');
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.withData({
          'overlay_scale_percent': 150,
          'audio_enabled': false,
          'hud_position_x': 0.25,
          'unrelated': 'not migrated',
        });
  });
  tearDown(() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  test('migrates existing settings and creates editable JSON', () async {
    final settings = PortablePreferences(file: file);
    expect(await settings.getInt('overlay_scale_percent'), 150);
    final contents =
        jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    expect(contents['audio_enabled'], false);
    expect(contents['audio_volume'], 1.0);
    for (final key in ['over_g', 'pull_up', 'altitude', 'rwr', 'receipt', 'death']) {
      expect(contents['audio_${key}_enabled'], true);
    }
    expect(contents['hud_position_x'], 0.25);
    expect(contents['hud_position_y'], 0.5);
    expect(contents.containsKey('unrelated'), isFalse);
    expect(await SharedPreferencesAsync().getInt('overlay_scale_percent'), 150);
  });

  test('reads manual edits on restart and keeps unrelated JSON fields', () async {
    await file.writeAsString(
      '\uFEFF{"overlay_scale_percent": 180, "hud_position_x": 1, "custom": "keep"}',
    );
    final settings = PortablePreferences(file: file);
    expect(await settings.getInt('overlay_scale_percent'), 180);
    expect(await settings.getDouble('hud_position_x'), 1.0);
    await settings.setBool('audio_enabled', false);
    expect(jsonDecode(await file.readAsString())['custom'], 'keep');
    expect(
      await PortablePreferences(file: file).getInt('overlay_scale_percent'),
      180,
    );
  });

  test('serializes concurrent writes across settings', () async {
    final settings = PortablePreferences(file: file);
    await Future.wait([
      settings.setBool('audio_enabled', true),
      settings.setInt('overlay_scale_percent', 120),
      settings.setDouble('hud_position_x', 0.75),
      settings.setInt('overlay_scale_percent', 190),
    ]);
    final saved = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    expect(saved['audio_enabled'], true);
    expect(saved['overlay_scale_percent'], 190);
    expect(saved['hud_position_x'], 0.75);
  });

  test(
    'old JSON retains master switch and persists independent audio settings',
    () async {
      await file.writeAsString('{"audio_enabled":false}');
      final settings = PortablePreferences(file: file);
      expect(await settings.getBool('audio_enabled'), isFalse);
      expect(await settings.getDouble('audio_volume'), isNull);
      await Future.wait([
        settings.setDouble('audio_volume', 0.25),
        settings.setBool('audio_over_g_enabled', false),
        settings.setBool('audio_rwr_enabled', false),
      ]);
      final restarted = PortablePreferences(file: file);
      expect(await restarted.getBool('audio_enabled'), isFalse);
      expect(await restarted.getDouble('audio_volume'), 0.25);
      expect(await restarted.getBool('audio_over_g_enabled'), isFalse);
      expect(await restarted.getBool('audio_rwr_enabled'), isFalse);
    },
  );

  test('malformed files are never overwritten', () async {
    const invalid = '{invalid json';
    await file.writeAsString(invalid);
    final settings = PortablePreferences(file: file);
    await expectLater(
      settings.getInt('overlay_scale_percent'),
      throwsFormatException,
    );
    await expectLater(
      settings.setInt('overlay_scale_percent', 120),
      throwsFormatException,
    );
    expect(await file.readAsString(), invalid);
  });

  test('write failure is reported without replacing existing file', () async {
    await file.writeAsString('{"overlay_scale_percent": 100}');
    final settings = PortablePreferences(file: file);
    expect(await settings.getInt('overlay_scale_percent'), 100);
    await directory.delete(recursive: true);
    await expectLater(
      settings.setInt('overlay_scale_percent', 120),
      throwsA(isA<FileSystemException>()),
    );
  });
}
