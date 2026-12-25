// Test is kept here because this task only owns lib/platform and runner.
// ignore_for_file: depend_on_referenced_packages

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'window_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('sc_better_hud/window');
  const codec = StandardMethodCodec();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('initialization failure propagates and allows retry', () async {
    var fail = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'initialize' && fail) {
        throw PlatformException(code: 'initialize_failed');
      }
      return null;
    });
    final controller = HudWindowController();
    await expectLater(
      controller.initialize(),
      throwsA(isA<PlatformException>()),
    );
    fail = false;
    await controller.initialize();
    await controller.dispose();
  });

  test('forwards events and arguments and releases controller', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    var toggles = 0;
    var combatToggles = 0;
    var scriptTriggers = 0;
    var panelToggles = 0;
    var miningToggles = 0;
    final statuses = <String>[];
    final errors = <PlatformException>[];
    final controller = HudWindowController(
      onStatus: statuses.add,
      onError: errors.add,
    );
    await controller.initialize(
      onToggle: () => toggles++,
      onCombatToggle: () => combatToggles++,
      onScriptTrigger: () => scriptTriggers++,
      onPanelToggle: () => panelToggles++,
      onMiningToggle: () => miningToggles++,
    );
    await controller.setHotkey(0x7b);
    await controller.setHotkeys(0x74, 0x75, miningKey: 0x78);
    await controller.setOverlay(true);
    Future<void> event(String name, String data) async {
      await messenger.handlePlatformMessage(
        channel.name,
        codec.encodeMethodCall(MethodCall(name, data)),
        (_) {},
      );
    }

    await event('onToggle', '');
    await event('onCombatToggle', '');
    await event('onScriptTrigger', '');
    await event('onPanelToggle', '');
    await event('onMiningToggle', '');
    await event('onStatus', 'game_not_focused');
    await event('onError', 'position failed');
    expect(toggles, 1);
    expect(combatToggles, 1);
    expect(scriptTriggers, 1);
    expect(panelToggles, 1);
    expect(miningToggles, 1);
    expect(statuses, ['game_not_focused']);
    expect(errors.single.message, 'position failed');
    expect(calls.map((c) => c.method), [
      'initialize',
      'setHotkey',
      'setHotkeys',
      'setOverlay',
    ]);
    expect(calls[1].arguments, 0x7b);
    expect(calls[2].arguments, {
      'overlay': 0x74,
      'combat': 0x75,
      'script': 0x76,
      'mining': 0x78,
    });
    expect(calls[3].arguments, true);
    await controller.dispose();
    expect(calls.last.method, 'dispose');
    await event('onScriptTrigger', '');
    expect(scriptTriggers, 1);
  });

  test('script callback is replaced or cleared on reinitialization', () async {
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    final controller = HudWindowController();
    var oldTriggers = 0;
    var newTriggers = 0;
    Future<void> trigger() async {
      await messenger.handlePlatformMessage(
        channel.name,
        codec.encodeMethodCall(const MethodCall('onScriptTrigger', '')),
        (_) {},
      );
    }

    await controller.initialize(onScriptTrigger: () => oldTriggers++);
    await trigger();
    await controller.initialize(onScriptTrigger: () => newTriggers++);
    await trigger();
    await controller.initialize();
    await trigger();
    expect(oldTriggers, 1);
    expect(newTriggers, 1);
    await controller.dispose();
  });

  test('validates three distinct function keys and forwards changes', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    final controller = HudWindowController();
    await controller.initialize();
    for (final operation in [
      () => controller.setHotkeys(0x76, 0x75),
      () => controller.setHotkeys(0x74, 0x76),
      () => controller.setHotkeys(0x74, 0x74, scriptKey: 0x77),
      () => controller.setHotkeys(0x74, 0x75, scriptKey: 0x74),
      () => controller.setHotkeys(0x74, 0x75, scriptKey: 0x75),
      () => controller.setHotkeys(0x6f, 0x75),
      () => controller.setHotkeys(0x74, 0x7c),
      () => controller.setHotkeys(0x74, 0x75, scriptKey: 0x7c),
    ]) {
      await expectLater(
        operation(),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.code,
            'code',
            'invalid_hotkey',
          ),
        ),
      );
    }
    expect(calls.map((call) => call.method), ['initialize']);
    await controller.setHotkeys(0x76, 0x70, scriptKey: 0x7b);
    await controller.setHotkey(0x75);
    expect(calls[1].arguments, {
      'overlay': 0x76,
      'combat': 0x70,
      'script': 0x7b,
    });
    expect(calls[2].arguments, 0x75);
    await controller.dispose();
  });

  test('failed disposal remains retryable', () async {
    var fail = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'dispose' && fail) {
        throw PlatformException(code: 'dispose_failed');
      }
      return null;
    });
    final controller = HudWindowController();
    var triggers = 0;
    await controller.initialize(onScriptTrigger: () => triggers++);
    await expectLater(controller.dispose(), throwsA(isA<PlatformException>()));
    await messenger.handlePlatformMessage(
      channel.name,
      codec.encodeMethodCall(const MethodCall('onScriptTrigger', '')),
      (_) {},
    );
    expect(triggers, 1);
    fail = false;
    await controller.dispose();
  });

  test(
    'exposes display geometry and submits premultiplied HUD pixels',
    () async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'getDisplayInfo') {
          return {
            'left': -1920,
            'top': 0,
            'width': 1920,
            'height': 1080,
            'dpi': 144,
            'gameFound': true,
          };
        }
        return null;
      });
      final controller = HudWindowController();
      await controller.initialize();
      final display = await controller.getDisplayInfo();
      expect(display.left, -1920);
      expect(display.width, 1920);
      expect(display.devicePixelRatio, 1.5);
      expect(display.gameFound, true);
      final pixels = Uint8List.fromList([20, 10, 0, 40]);
      await controller.presentFrame(pixels: pixels, width: 1, height: 1);
      final frame = calls.last.arguments as Map;
      expect(frame['pixels'], pixels);
      expect(frame['x'], 1.0);
      expect(frame['y'], .5);
      expect(
        () => controller.presentFrame(pixels: pixels, width: 2, height: 1),
        throwsArgumentError,
      );
      expect(
        () => controller.presentFrame(
          pixels: pixels,
          width: 1,
          height: 1,
          x: double.nan,
        ),
        throwsArgumentError,
      );
      await controller.dispose();
    },
  );
}
