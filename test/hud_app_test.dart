import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:sc_better_hud/hud/audio/alert_audio.dart';
import 'package:sc_better_hud/hud/hud_app.dart';
import 'package:sc_better_hud/hud/overlay/hud_overlay_renderer.dart';
import 'package:sc_better_hud/hud/audio/receipt_audio.dart';
import 'package:sc_better_hud/platform/window_controller.dart';
import 'package:sc_better_hud/telemetry/passphrase_store.dart';
import 'package:sc_better_hud/telemetry/telemetry_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

class FakeTelemetry extends ChangeNotifier implements TelemetryService {
  @override
  TelemetryStatus status = TelemetryStatus.disconnected;
  @override
  TelemetryFrame? frame;
  @override
  String? errorMessage;
  String? received;

  void update(TelemetryStatus next, {TelemetryFrame? data, String? error}) {
    status = next;
    frame = data;
    errorMessage = error;
    notifyListeners();
  }

  @override
  Future<void> connect(String passphrase) async {
    received = passphrase;
    update(TelemetryStatus.connecting);
  }

  @override
  Future<void> disconnect() async => update(TelemetryStatus.disconnected);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakePassphraseStore implements PassphraseStore {
  FakePassphraseStore([this.saved]);
  String? saved;
  final writes = <String>[];
  Completer<String?>? readGate;
  bool failWrite = false;

  @override
  Future<String?> read() async =>
      readGate == null ? saved : await readGate!.future;

  @override
  Future<void> write(String passphrase) async {
    if (failWrite) throw StateError('write failure');
    writes.add(passphrase);
    saved = passphrase;
  }
}

class FakeAlertSink implements AlertAudioSink {
  int overG = 0;
  int pullUp = 0;
  int deaths = 0;
  int stops = 0;
  bool disposed = false;
  Completer<void>? gDone;
  Completer<void>? pullDone;
  final volumes = <double>[];
  @override
  Future<void> setVolume(double volume) async => volumes.add(volume);
  @override
  Future<void> playOverG() {
    overG++;
    return (gDone = Completer<void>()).future;
  }

  @override
  Future<void> playPullUp() {
    pullUp++;
    return (pullDone = Completer<void>()).future;
  }

  @override
  Future<void> playAltitude() async {}
  @override
  Future<void> playRwr() async {}
  @override
  Future<void> playDeath() async => deaths++;
  @override
  Future<void> stopAltitude() async {}
  @override
  Future<void> stopRwr() async {}
  @override
  Future<void> stopDeath() async {}

  @override
  Future<void> stopOverG() async {
    stops++;
    if (gDone case final done? when !done.isCompleted) done.complete();
  }

  @override
  Future<void> stopPullUp() async {
    stops++;
    if (pullDone case final done? when !done.isCompleted) done.complete();
  }

  @override
  Future<void> dispose() async => disposed = true;
}

class FakeReceiptSink implements ReceiptAudioSink {
  final amounts = <BigInt>[];
  final volumes = <double>[];
  Completer<void>? active;
  bool disposed = false;

  @override
  Future<void> play(BigInt amount) async {
    amounts.add(amount);
    final done = active = Completer<void>();
    await done.future;
    if (identical(active, done)) active = null;
  }

  void finish() => active!.complete();

  @override
  Future<void> setVolume(double volume) async => volumes.add(volume);

  @override
  Future<void> dispose() async {
    disposed = true;
    final done = active;
    if (done != null && !done.isCompleted) done.complete();
  }
}

class FakeFrame extends TelemetryFrame {
  FakeFrame({
    super.role = 1,
    super.actorStatePresent,
    super.uecBalance,
    super.crimeStat,
    super.health,
    super.hunger,
    super.thirst,
    super.radarAltitude,
    super.verticalSpeed,
    super.speedMetersPerSecond,
    super.gForce,
    super.quantumTraveling = false,
    super.destination,
    super.quantumEtaSeconds,
    List<String> locationHierarchy = const [],
  }) : super(
         location: TelemetryLocation(
           hierarchy: [
             for (final name in locationHierarchy)
               TelemetryLocationName(displayName: name),
           ],
         ),
       );
}

class CapturedFrame {
  CapturedFrame(
    this.pixels,
    this.width,
    this.height,
    this.x,
    this.y, {
    this.starsPixels,
    this.starsWidth = 0,
    this.starsHeight = 0,
    this.starsRightInset = 0,
    this.starsTopInset = 0,
    this.balance,
    this.warnings,
  });
  final Uint8List pixels;
  final int width, height;
  final double x, y;
  final Uint8List? starsPixels;
  final int starsWidth, starsHeight, starsRightInset, starsTopInset;
  final OverlayLayer? warnings;
  final ({Uint8List pixels, int width, int height, double x, double y})?
  balance;
  bool get transparent => pixels.every((value) => value == 0);
}

class FakeWindow implements HudWindowController {
  void Function()? toggle;
  void Function()? combatToggle;
  void Function()? scriptTrigger;
  void Function()? panelToggle;
  void Function()? miningToggle;
  bool overlay = false;
  bool failInitialize = false;
  bool failOverlay = false;
  int? hotkey;
  int? combatHotkey;
  int? scriptHotkey;
  int? panelHotkey;
  int? miningHotkey;
  final frames = <CapturedFrame>[];
  HudDisplayInfo display = const HudDisplayInfo(
    left: 0,
    top: 0,
    width: 1920,
    height: 1080,
    dpi: 96,
    gameFound: true,
  );
  Completer<void>? blockDisplay;
  Completer<void>? blockPresent;
  Completer<void>? presentStarted;

  @override
  Future<HudDisplayInfo> getDisplayInfo() async {
    await blockDisplay?.future;
    return display;
  }

  @override
  Future<void> presentFrame({
    required Uint8List pixels,
    required int width,
    required int height,
    double x = 1,
    double y = .5,
    Uint8List? starsPixels,
    int starsWidth = 0,
    int starsHeight = 0,
    int starsRightInset = 0,
    int starsTopInset = 0,
    ({Uint8List pixels, int width, int height, double x, double y})? balance,
    OverlayLayer? warnings,
  }) async {
    if (presentStarted case final started? when !started.isCompleted) {
      started.complete();
    }
    await blockPresent?.future;
    frames.add(
      CapturedFrame(
        Uint8List.fromList(pixels),
        width,
        height,
        x,
        y,
        starsPixels: starsPixels == null
            ? null
            : Uint8List.fromList(starsPixels),
        starsWidth: starsWidth,
        starsHeight: starsHeight,
        starsRightInset: starsRightInset,
        starsTopInset: starsTopInset,
        balance: balance,
        warnings: warnings,
      ),
    );
  }

  @override
  Future<void> initialize({
    void Function()? onToggle,
    void Function()? onCombatToggle,
    void Function()? onScriptTrigger,
    void Function()? onPanelToggle,
    void Function()? onMiningToggle,
  }) async {
    if (failInitialize) throw StateError('unavailable');
    toggle = onToggle;
    combatToggle = onCombatToggle;
    scriptTrigger = onScriptTrigger;
    panelToggle = onPanelToggle;
    miningToggle = onMiningToggle;
  }

  @override
  Future<void> setOverlay(bool value) async {
    if (failOverlay) throw StateError('unavailable');
    overlay = value;
  }

  @override
  Future<void> setHotkey(int virtualKey) async => hotkey = virtualKey;
  @override
  Future<void> setHotkeys(
    int overlayKey,
    int combatKey, {
    int scriptKey = 0x76,
    int? panelKey,
    int? miningKey,
  }) async {
    hotkey = overlayKey;
    combatHotkey = combatKey;
    scriptHotkey = scriptKey;
    panelHotkey = panelKey;
    miningHotkey = miningKey;
  }

  @override
  Future<void> dispose() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class DelayedAudioPreferences extends InMemorySharedPreferencesAsync {
  DelayedAudioPreferences() : super.withData({'audio_enabled': false});

  final readGate = Completer<void>();
  final writeGate = Completer<void>();
  int writes = 0;

  @override
  Future<bool?> getBool(String key, SharedPreferencesOptions options) async {
    final value = await super.getBool(key, options);
    if (key == 'audio_enabled') await readGate.future;
    return value;
  }

  @override
  Future<bool> setBool(
    String key,
    bool value,
    SharedPreferencesOptions options,
  ) async {
    if (key == 'audio_enabled' && ++writes == 1) await writeGate.future;
    return super.setBool(key, value, options);
  }
}

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    HudScreen.preferencesFactory = SharedPreferencesAsync.new;
  });
  tearDown(() => HudScreen.preferencesFactory = null);

  testWidgets('crime rating follows telemetry and persisted override', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = FakeTelemetry();
    final window = FakeWindow();
    service.update(TelemetryStatus.connected, data: FakeFrame(crimeStat: 2));
    await tester.pumpWidget(HudApp(telemetry: service, window: window));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('star-filled-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('wanted-card')), findsOneWidget);
    expect(find.text('通缉等级'), findsOneWidget);
    expect(find.byKey(const ValueKey('star-filled-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('star-hollow-2')), findsOneWidget);
    final dropdown = find.byKey(const ValueKey('crime-override'));
    await tester.ensureVisible(dropdown);
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('5 级').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('star-filled-4')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(HudApp(telemetry: service, window: window));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('star-filled-4')), findsOneWidget);
    await tester.ensureVisible(dropdown);
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('真实').last);
    await tester.pumpAndSettle();
    service.update(TelemetryStatus.connected, data: FakeFrame(crimeStat: 0));
    await tester.pump();
    expect(find.byKey(const ValueKey('wanted-card')), findsOneWidget);
    for (var index = 0; index < 5; index++) {
      expect(find.byKey(ValueKey('star-hollow-$index')), findsOneWidget);
    }
    service.update(TelemetryStatus.connected, data: FakeFrame());
    await tester.pump();
    expect(find.byKey(const ValueKey('wanted-stars')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
  });

  testWidgets(
    'receipt demo uses volume with both sound switches off and restores balance',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final service = FakeTelemetry();
      final window = FakeWindow();
      final sink = FakeReceiptSink();
      final preferences = SharedPreferencesAsync();
      await preferences.setBool('audio_enabled', false);
      await preferences.setBool('audio_receipt_enabled', false);
      await preferences.setDouble('audio_volume', 0.35);
      service.update(
        TelemetryStatus.connected,
        data: FakeFrame(role: 0, uecBalance: BigInt.from(100)),
      );
      await tester.pumpWidget(
        HudApp(telemetry: service, window: window, receiptAudioSink: sink),
      );
      await tester.pumpAndSettle();
      window.scriptTrigger!();
      await tester.pump();
      expect(find.text('90,000,100'), findsOneWidget);
      expect(find.text('+90,000,000'), findsOneWidget);
      expect(sink.amounts, [BigInt.from(90000000)]);
      expect(sink.volumes.last, 0.35);
      tester
          .widget<Slider>(find.byKey(const ValueKey('audio-volume')))
          .onChanged!(0);
      await tester.pump();
      expect(sink.volumes.last, 0);
      service.update(
        TelemetryStatus.connected,
        data: FakeFrame(role: 0, uecBalance: BigInt.from(120)),
      );
      await tester.pump();
      expect(find.text('90,000,120'), findsOneWidget);
      expect(find.text('本次净收益  20 UEC'), findsOneWidget);
      expect(find.text('近 1 小时净收益  20 UEC'), findsOneWidget);
      expect(find.text('+90,000,000'), findsOneWidget);
      sink.finish();
      await tester.pump();
      expect(sink.amounts, [BigInt.from(90000000)]);
      await tester.pump(const Duration(seconds: 5));
      expect(find.byKey(const ValueKey('balance-change')), findsNothing);
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('120'), findsOneWidget);
      expect(find.text('-90,000,000'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      expect(find.byKey(const ValueKey('balance-change')), findsNothing);
      window.scriptTrigger!();
      await tester.pump();
      service.update(TelemetryStatus.stale);
      await tester.pump();
      await tester.pump(const Duration(seconds: 7));
      expect(find.text('-90,000,000'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      service.dispose();
    },
  );

  testWidgets('receipt demo switch blocks F7 and survives rebuilding the app', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = FakeTelemetry();
    final window = FakeWindow();
    final sink = FakeReceiptSink();
    service.update(
      TelemetryStatus.connected,
      data: FakeFrame(role: 0, uecBalance: BigInt.from(100)),
    );
    Widget app() =>
        HudApp(telemetry: service, window: window, receiptAudioSink: sink);
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final toggle = find.byKey(const ValueKey('script-enabled'));
    tester.widget<Switch>(toggle).onChanged!(false);
    await tester.pump();
    expect(await SharedPreferencesAsync().getBool('script_enabled'), isFalse);
    window.scriptTrigger!();
    await tester.pump();
    expect(sink.amounts, isEmpty);
    expect(find.byKey(const ValueKey('balance-change')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(HudApp(telemetry: service, window: window));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(toggle).value, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
  });

  testWidgets(
    'panel hotkey switches the quantum and personal views in both modes',
    (tester) async {
      final service = FakeTelemetry();
      final window = FakeWindow();
      service.update(
        TelemetryStatus.connected,
        data: FakeFrame(
          role: 1,
          quantumTraveling: true,
          destination: 'Stanton',
          hunger: const Gauge(current: 8, max: 100),
          thirst: const Gauge(current: 100, max: 100),
        ),
      );
      await tester.pumpWidget(HudApp(telemetry: service, window: window));
      await tester.pumpAndSettle();
      expect(window.panelHotkey, 0x77);
      expect(find.text('量子目的地'), findsOneWidget);
      window.panelToggle!();
      await tester.pump();
      expect(find.text('量子目的地'), findsNothing);
      expect(find.text('NUTRITION'), findsOneWidget);
      await tester.tap(find.text('进入 Overlay'));
      await tester.pump();
      expect(find.text('NUTRITION'), findsOneWidget);
      expect(find.text('HYDRATION'), findsNothing);
      window.panelToggle!();
      await tester.pump();
      expect(find.text('量子目的地'), findsOneWidget);
      expect(find.text('NUTRITION'), findsNothing);
      window.toggle!();
      await tester.pumpAndSettle();
      expect(find.text('量子目的地'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      service.dispose();
    },
  );

  testWidgets('F9 cycles the overlay mining views and F8 returns to flight', (
    tester,
  ) async {
    final service = FakeTelemetry();
    final window = FakeWindow();
    addTearDown(service.dispose);
    service.update(TelemetryStatus.connected, data: FakeFrame(role: 1));
    await tester.pumpWidget(HudApp(telemetry: service, window: window));
    await tester.pumpAndSettle();
    expect(window.miningHotkey, 0x78);
    window.miningToggle!();
    await tester.pump();
    expect(find.text('飞船采矿'), findsNothing);
    await tester.tap(find.text('进入 Overlay'));
    await tester.pump();
    for (final label in ['飞船采矿', 'ROC 采矿', '手持采矿', '飞船采矿']) {
      window.miningToggle!();
      await tester.pump();
      expect(find.text(label), findsOneWidget);
      expect(find.text('飞行仪表'), findsNothing);
      expect(find.text('暂无可查询地点'), findsOneWidget);
    }
    window.panelToggle!();
    await tester.pump();
    expect(find.text('飞行仪表'), findsOneWidget);
    expect(find.text('飞船采矿'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'seat changes return F8 to automatic selection in window and overlay',
    (tester) async {
      final service = FakeTelemetry();
      final window = FakeWindow();
      const pilot = TelemetryFrame(
        role: 1,
        locomotion: ActorLocomotion.seated,
        seatName: 'Pilot',
        hunger: Gauge(current: 100, max: 100),
        thirst: Gauge(current: 100, max: 100),
      );
      void send(TelemetryFrame frame) =>
          service.update(TelemetryStatus.connected, data: frame);
      send(pilot);
      await tester.pumpWidget(HudApp(telemetry: service, window: window));
      await tester.pumpAndSettle();
      for (final overlay in [false, true]) {
        if (overlay) {
          window.toggle!();
          await tester.pump();
        }
        window.panelToggle!();
        send(pilot);
        await tester.pump();
        expect(find.text('NUTRITION'), overlay ? findsNothing : findsOneWidget);
        expect(find.text('HYDRATION'), overlay ? findsNothing : findsOneWidget);
        expect(find.text('飞行仪表'), findsNothing);

        send(const TelemetryFrame(role: 0, locomotion: ActorLocomotion.onFoot));
        send(pilot);
        await tester.pump();
        expect(find.text('飞行仪表'), findsOneWidget);

        window.panelToggle!();
        send(
          const TelemetryFrame(
            role: 1,
            locomotion: ActorLocomotion.seated,
            seatName: 'Pilot',
            actorChangedSeat: true,
          ),
        );
        await tester.pump();
        expect(find.text('飞行仪表'), findsOneWidget);

        window.panelToggle!();
        send(
          const TelemetryFrame(
            role: 3,
            locomotion: ActorLocomotion.seated,
            seatName: 'Copilot',
          ),
        );
        await tester.pump();
        expect(find.text('CREW'), findsOneWidget);
        send(pilot);
        await tester.pump();
      }
      await tester.pumpWidget(const SizedBox.shrink());
      service.dispose();
    },
  );

  testWidgets('combat hotkey toggles independently in window and overlay', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = FakeTelemetry();
    final window = FakeWindow();
    service.update(
      TelemetryStatus.connected,
      data: FakeFrame(role: 1, radarAltitude: 100, verticalSpeed: -5),
    );
    await tester.pumpWidget(HudApp(telemetry: service, window: window));
    await tester.pumpAndSettle();
    expect(window.hotkey, 0x74);
    expect(window.combatHotkey, 0x75);
    expect(find.text('起落架'), findsOneWidget);
    window.combatToggle!();
    await tester.pump();
    expect(find.text('当前位置'), findsNothing);
    expect(find.text('起落架'), findsNothing);
    expect(find.text('估算落地时间'), findsNothing);
    expect(find.text('飞行速度'), findsOneWidget);
    await tester.ensureVisible(find.text('进入 Overlay'));
    await tester.tap(find.text('进入 Overlay'));
    await tester.pump();
    expect(find.text('起落架'), findsNothing);
    window.combatToggle!();
    await tester.pump();
    expect(find.text('起落架'), findsOneWidget);
    expect(find.text('当前位置'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
  });

  testWidgets(
    'vitals continue sampling while flying and when overlay is active',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final service = FakeTelemetry();
      final window = FakeWindow();
      FakeFrame frame(int role, double food, double water) => FakeFrame(
        role: role,
        hunger: Gauge(current: food, max: 100),
        thirst: Gauge(current: water, max: 100),
      );
      service.update(TelemetryStatus.connected, data: frame(1, 80, 90));
      await tester.pumpWidget(HudApp(telemetry: service, window: window));
      await tester.pump();
      await tester.ensureVisible(find.text('进入 Overlay'));
      await tester.tap(find.text('进入 Overlay'));
      await tester.pump();
      service.update(TelemetryStatus.connected, data: frame(1, 85, 95));
      await tester.pump(const Duration(seconds: 1));
      service.update(TelemetryStatus.connected, data: frame(0, 85, 95));
      await tester.pump();
      expect(find.byKey(const ValueKey('hunger-replenishing')), findsNothing);
      expect(find.byKey(const ValueKey('thirst-replenishing')), findsNothing);
      window.toggle!();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('hunger-replenishing')), findsOneWidget);
      expect(find.byKey(const ValueKey('thirst-replenishing')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      service.dispose();
    },
  );

  testWidgets(
    'EVA environment renders in the native overlay without countdowns',
    (tester) async {
      final service = FakeTelemetry();
      final window = FakeWindow();
      service.update(
        TelemetryStatus.connected,
        data: const TelemetryFrame(
          role: 0,
          locomotion: ActorLocomotion.eva,
          environment: ActorEnvironment(
            breathableAtmosphere: false,
            ambientRadiationRate: 0.5,
          ),
        ),
      );
      await tester.pumpWidget(HudApp(telemetry: service, window: window));
      await tester.pumpAndSettle();
      await tester.tap(find.text('进入 Overlay'));
      await tester.pump(const Duration(milliseconds: 100));
      for (
        var i = 0;
        i < 60 && !window.frames.any((f) => !f.transparent);
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(window.frames.any((f) => !f.transparent), isTrue);
      expect(find.text('环境：不可呼吸'), findsOneWidget);
      expect(find.text('检测到辐射：0.5000'), findsOneWidget);
      expect(find.text('NUTRITION'), findsNothing);

      service.update(
        TelemetryStatus.connected,
        data: const TelemetryFrame(role: 0, locomotion: ActorLocomotion.seated),
      );
      for (var i = 0; i < 60 && !window.frames.last.transparent; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(window.frames.last.transparent, isTrue);
      expect(find.textContaining('检测到辐射'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      service.dispose();
    },
  );

  testWidgets('pressure unit is saved and used in both window modes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = FakeTelemetry();
    final window = FakeWindow();
    final preferences = SharedPreferencesAsync();
    service.update(
      TelemetryStatus.connected,
      data: const TelemetryFrame(
        role: 0,
        locomotion: ActorLocomotion.onFoot,
        pressure: 0.25126,
      ),
    );
    await tester.pumpWidget(HudApp(telemetry: service, window: window));
    await tester.pumpAndSettle();
    expect(find.text('环境气压：0.25 atm'), findsOneWidget);
    expect(find.text('环境气压单位'), findsOneWidget);
    final selector = find.byKey(const ValueKey('pressure-unit'));
    tester.widget<SegmentedButton<bool>>(selector).onSelectionChanged!({true});
    await tester.pumpAndSettle();
    expect(await preferences.getBool('pressure_kpa'), isTrue);
    expect(find.text('环境气压：25.13 kPa'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(HudApp(telemetry: service, window: window));
    await tester.pumpAndSettle();
    expect(find.text('环境气压：25.13 kPa'), findsOneWidget);
    window.toggle!();
    await tester.pumpAndSettle();
    expect(find.text('环境气压：25.13 kPa'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
  });

  testWidgets('mining endpoints can be edited and are persisted together', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      HudApp(telemetry: FakeTelemetry(), window: FakeWindow()),
    );
    await tester.pumpAndSettle();
    tester
        .widget<TextButton>(find.widgetWithText(TextButton, '接口设置'))
        .onPressed!();
    await tester.pumpAndSettle();
    final primary = find.widgetWithText(TextFormField, '主接口');
    final backup = find.widgetWithText(TextFormField, '备用接口');
    expect(find.text('https://sc.mining.tmt.best:8080'), findsOneWidget);
    expect(find.text('https://api.star-citizen.wiki'), findsOneWidget);
    await tester.enterText(primary, 'https://mine.example:9000/');
    await tester.enterText(backup, 'https://backup.example');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(await SharedPreferencesAsync().getStringList('mining_endpoints'), [
      'https://mine.example:9000',
      'https://backup.example',
    ]);
  });

  testWidgets('personal overlay clears when its last countdown disappears', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = FakeTelemetry();
    final window = FakeWindow();
    FakeFrame frame(double food) => FakeFrame(
      role: 0,
      hunger: Gauge(current: food, max: 100),
      thirst: const Gauge(current: 90, max: 100),
    );
    service.update(TelemetryStatus.connected, data: frame(10));
    await tester.pumpWidget(HudApp(telemetry: service, window: window));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('进入 Overlay'));
    await tester.tap(find.text('进入 Overlay'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    for (var i = 0; i < 60 && !window.frames.any((f) => !f.transparent); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(window.frames.any((f) => !f.transparent), isTrue);
    service.update(TelemetryStatus.connected, data: frame(11));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 100));
    for (var i = 0; i < 60 && !window.frames.last.transparent; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(window.frames.last.transparent, isTrue);
    expect(find.text('NUTRITION'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
  });

  testWidgets(
    'old F6 overlay setting keeps its key and avoids combat conflict',
    (tester) async {
      await SharedPreferencesAsync().setInt('hotkey', 0x75);
      final service = FakeTelemetry();
      final window = FakeWindow();
      await tester.pumpWidget(HudApp(telemetry: service, window: window));
      await tester.pumpAndSettle();
      expect(window.hotkey, 0x75);
      expect(window.combatHotkey, 0x76);
      expect(window.scriptHotkey, 0x74);
      await tester.pumpWidget(const SizedBox.shrink());
      service.dispose();
    },
  );

  testWidgets('personal gauges and balance transitions follow telemetry', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = FakeTelemetry();
    final window = FakeWindow();
    FakeFrame frame(double food, double water, int balance, {int role = 0}) =>
        FakeFrame(
          role: role,
          hunger: Gauge(current: food, max: 100),
          thirst: Gauge(current: water, max: 100),
          uecBalance: BigInt.from(balance),
        );
    service.update(TelemetryStatus.connected, data: frame(80, 90, 1000));
    await tester.pumpWidget(HudApp(telemetry: service, window: window));
    await tester.pump();
    expect(find.byKey(const ValueKey('personal-panel')), findsOneWidget);
    expect(find.byKey(const ValueKey('hud-panel')), findsNothing);
    await tester.ensureVisible(find.byKey(const ValueKey('balance-value')));
    expect(find.text('1,000'), findsOneWidget);
    service.update(TelemetryStatus.connected, data: frame(80, 95, 1200));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('thirst-replenishing')), findsOneWidget);
    expect(find.byKey(const ValueKey('hunger-replenishing')), findsNothing);
    expect(find.text('+200'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('+200'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1999));
    expect(find.text('+200'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.byKey(const ValueKey('balance-change')), findsNothing);
    service.update(TelemetryStatus.connected, data: frame(80, 95, 1100));
    await tester.pump();
    expect(find.text('-100'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('-100'), findsOneWidget);
    await tester.ensureVisible(find.text('进入 Overlay'));
    await tester.tap(find.text('进入 Overlay'));
    await tester.pump();
    expect(find.byKey(const ValueKey('personal-panel')), findsOneWidget);
    expect(find.byKey(const ValueKey('balance-change')), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1999));
    expect(find.byKey(const ValueKey('balance-change')), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.byKey(const ValueKey('balance-panel')), findsNothing);
    expect(find.byKey(const ValueKey('personal-panel')), findsOneWidget);
    service.update(TelemetryStatus.stale);
    await tester.pump();
    expect(find.byKey(const ValueKey('personal-panel')), findsNothing);
    expect(window.frames.last.transparent, isTrue);
    service.update(TelemetryStatus.connected, data: frame(80, 95, 5000));
    await tester.pump();
    expect(find.byKey(const ValueKey('balance-panel')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
  });

  testWidgets('window balance change restarts five-second timer', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = FakeTelemetry();
    final window = FakeWindow();
    FakeFrame frame(int amount) =>
        FakeFrame(role: 0, uecBalance: BigInt.from(amount));
    service.update(TelemetryStatus.connected, data: frame(100));
    await tester.pumpWidget(HudApp(telemetry: service, window: window));
    await tester.pump();
    service.update(TelemetryStatus.connected, data: frame(150));
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('+50'), findsOneWidget);
    service.update(TelemetryStatus.connected, data: frame(130));
    await tester.pump(const Duration(milliseconds: 4999));
    expect(find.text('-20'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.byKey(const ValueKey('balance-change')), findsNothing);
    expect(find.text('130'), findsOneWidget);
    expect(find.text('本次净收益  30 UEC'), findsOneWidget);
    service.update(TelemetryStatus.connected, data: frame(140));
    await tester.pump();
    expect(find.text('+10'), findsOneWidget);
    service.update(TelemetryStatus.stale);
    await tester.pump();
    expect(find.byKey(const ValueKey('balance-change')), findsNothing);
    service.update(TelemetryStatus.connected, data: frame(80));
    await tester.pump();
    expect(find.text('本次净收益  -20 UEC'), findsOneWidget);
    service.update(
      TelemetryStatus.connected,
      data: const TelemetryFrame(role: 0, atMainMenu: true),
    );
    service.update(TelemetryStatus.connected, data: frame(80));
    await tester.pump();
    expect(find.text('本次净收益  0 UEC'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
  });

  testWidgets(
    'vehicle warnings stay on a fixed single line without a receipt',
    (tester) async {
      final service = FakeTelemetry();
      final window = FakeWindow();
      const frame = TelemetryFrame(
        role: 2,
        vehicleWarnings: {
          VehicleAnnunciator.power: AnnunciatorSeverity.minor,
          VehicleAnnunciator.cooling: AnnunciatorSeverity.major,
          VehicleAnnunciator.proximity: AnnunciatorSeverity.major,
        },
      );
      service.update(TelemetryStatus.connected, data: frame);
      await tester.pumpWidget(HudApp(telemetry: service, window: window));
      await tester.pumpAndSettle();
      final warning = find.byKey(const ValueKey('vehicle-warning-strip'));
      expect(warning, findsNothing);

      window.toggle!();
      await tester.pump();
      final text = tester.widget<Text>(warning);
      expect(text.data, '电力告警  ·  冷却严重告警  ·  碰撞警报');
      expect(text.maxLines, 1);
      expect(text.style?.color, const Color(0xFFFF646C));
      for (
        var i = 0;
        i < 60 && !window.frames.any((f) => f.warnings != null);
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 10));
      }
      final layer = window.frames.last.warnings!;
      expect(window.frames.last.balance, isNull);
      expect(layer.x, 0.5);
      expect(layer.y, greaterThan(overlayBalanceY));
      expect(layer.height, lessThan(50));
      expect(layer.pixels.any((value) => value != 0), isTrue);

      service.update(
        TelemetryStatus.connected,
        data: const TelemetryFrame(role: 2),
      );
      await tester.pump();
      expect(warning, findsNothing);
      for (var i = 0; i < 60 && window.frames.last.warnings != null; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(window.frames.last.warnings, isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      service.dispose();
    },
  );

  testWidgets('overlay balance works independently of crew role and expires', (
    tester,
  ) async {
    final service = FakeTelemetry();
    final window = FakeWindow();
    FakeFrame frame(int amount, {int role = 2}) =>
        FakeFrame(role: role, uecBalance: BigInt.from(amount));
    service.update(TelemetryStatus.connected, data: frame(100));
    await tester.pumpWidget(HudApp(telemetry: service, window: window));
    await tester.pumpAndSettle();
    await tester.tap(find.text('进入 Overlay'));
    await tester.pump();
    expect(find.byKey(const ValueKey('personal-panel')), findsNothing);
    expect(find.byKey(const ValueKey('balance-panel')), findsNothing);
    service.update(TelemetryStatus.connected, data: frame(150));
    await tester.pump();
    expect(find.text('+50'), findsOneWidget);
    expect(find.text('本次净收益  50 UEC'), findsOneWidget);
    expect(find.text('近 1 小时净收益  50 UEC'), findsOneWidget);
    for (var i = 0; i < 60 && window.frames.last.balance == null; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
    final captured = window.frames.last;
    expect(captured.transparent, isTrue);
    expect(
      (captured.balance?.x, captured.balance?.y),
      (overlayBalanceX, overlayBalanceY),
    );
    final balance = captured.balance!;
    expect(balance.width, (overlayBalanceWidth * overlayBalanceScale).round());
    expect(balance.height, lessThan(180));
    int alphaAt(int x, int y) =>
        balance.pixels[(y * balance.width + x) * 4 + 3];
    expect(alphaAt(0, 0), 0);
    expect(alphaAt(balance.width ~/ 2, 4), inExclusiveRange(0, 255));
    final screenTop = ((window.display.height - balance.height) * balance.y)
        .round();
    expect(
      screenTop,
      closeTo(window.display.height * overlayBalanceY, 180 * overlayBalanceY),
    );
    await tester.pump(const Duration(seconds: 2));
    service.update(TelemetryStatus.connected, data: frame(130));
    await tester.pump();
    expect(find.text('-20'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('balance-change')))
          .style!
          .color,
      const Color(0xFFFF646C),
    );
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('-20'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 2999));
    expect(find.text('-20'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.byKey(const ValueKey('balance-panel')), findsNothing);
    expect(window.frames.last.transparent, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
  });

  testWidgets('audio follows telemetry, persisted switch and disconnection', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = FakeTelemetry();
    final sink = FakeAlertSink();
    await tester.pumpWidget(
      HudApp(telemetry: service, window: FakeWindow(), audioSink: sink),
    );
    await tester.pumpAndSettle();
    service.update(
      TelemetryStatus.connected,
      data: FakeFrame(
        radarAltitude: 99,
        verticalSpeed: -41,
        speedMetersPerSecond: 101,
        gForce: 11,
      ),
    );
    await tester.pumpAndSettle();
    expect(sink.overG, 1);
    expect(sink.pullUp, 1);
    final toggle = find.byKey(const ValueKey('audio-enabled'));
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(sink.stops, 0);
    service.update(
      TelemetryStatus.connected,
      data: FakeFrame(
        radarAltitude: 99,
        verticalSpeed: -41,
        speedMetersPerSecond: 101,
        gForce: 11,
      ),
    );
    await tester.pumpAndSettle();
    expect(sink.overG, 1);
    sink.gDone!.complete();
    sink.pullDone!.complete();
    await tester.pump();
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(sink.overG, 2);
    expect(sink.pullUp, 2);
    service.update(TelemetryStatus.stale);
    await tester.pumpAndSettle();
    expect(sink.stops, 0);
    sink.gDone!.complete();
    sink.pullDone!.complete();
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(sink.disposed, isTrue);
    service.dispose();
  });

  testWidgets(
    'individual switch and volume update a playing alert immediately',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final service = FakeTelemetry();
      final sink = FakeAlertSink();
      service.update(TelemetryStatus.connected, data: FakeFrame(gForce: 11));
      await tester.pumpWidget(
        HudApp(telemetry: service, window: FakeWindow(), audioSink: sink),
      );
      await tester.pumpAndSettle();
      expect(sink.overG, 1);
      final toggle = find.byKey(const ValueKey('audio-over_g'));
      tester.widget<Switch>(toggle).onChanged!(false);
      tester
          .widget<Slider>(find.byKey(const ValueKey('audio-volume')))
          .onChanged!(0.2);
      await tester.pump();
      expect(sink.volumes.last, 0.2);
      expect(sink.stops, 0);
      expect(sink.gDone!.isCompleted, isFalse);
      sink.gDone!.complete();
      await tester.pump(const Duration(milliseconds: 100));
      expect(sink.overG, 1);
      final master = find.byKey(const ValueKey('audio-enabled'));
      tester.widget<Switch>(master).onChanged!(false);
      await tester.pump();
      tester.widget<Switch>(master).onChanged!(true);
      await tester.pump();
      expect(tester.widget<Switch>(toggle).value, isFalse);
      expect(sink.overG, 1);
      tester.widget<Switch>(toggle).onChanged!(true);
      await tester.pump();
      expect(sink.overG, 2);
      await tester.pumpWidget(const SizedBox.shrink());
      service.dispose();
    },
  );

  testWidgets('death audio uses the saved switch, master switch and volume', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = FakeTelemetry();
    final sink = FakeAlertSink();
    final window = FakeWindow();
    final preferences = SharedPreferencesAsync();
    await preferences.setBool('audio_death_enabled', false);
    await tester.pumpWidget(
      HudApp(telemetry: service, window: window, audioSink: sink),
    );
    await tester.pumpAndSettle();

    final toggle = find.byKey(const ValueKey('audio-death'));
    final master = find.byKey(const ValueKey('audio-enabled'));
    final slider = find.byKey(const ValueKey('audio-volume'));
    void sendDeathEvent() => service.update(
      TelemetryStatus.connected,
      data: const TelemetryFrame(
        role: 0,
        actorStatePresent: false,
        actorDied: true,
      ),
    );

    expect(tester.widget<Switch>(toggle).value, isFalse);
    sendDeathEvent();
    await tester.pump();
    expect(sink.deaths, 0);
    tester.widget<Switch>(toggle).onChanged!(true);
    tester.widget<Slider>(slider).onChanged!(0.33);
    await tester.pump();
    expect(await preferences.getBool('audio_death_enabled'), isTrue);
    expect(sink.volumes.last, 0.33);
    expect(sink.deaths, 0);

    tester.widget<Switch>(master).onChanged!(false);
    sendDeathEvent();
    await tester.pump();
    expect(sink.deaths, 0);
    tester.widget<Switch>(master).onChanged!(true);
    await tester.pump();
    expect(sink.deaths, 0);
    for (final health in [100.0, 0.0]) {
      service.update(
        TelemetryStatus.connected,
        data: FakeFrame(role: 0, health: Gauge(current: health, max: 100)),
      );
    }
    await tester.pump();
    expect(sink.deaths, 0);
    sendDeathEvent();
    await tester.pump();
    expect(sink.deaths, 1);
    await tester.ensureVisible(find.text('进入 Overlay'));
    await tester.tap(find.text('进入 Overlay'));
    await tester.pump();
    expect(find.text('进入 Overlay'), findsNothing);
    sendDeathEvent();
    await tester.pump();
    expect(sink.deaths, 2);

    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
  });

  testWidgets('receipt audio follows positive balance changes and settings', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = FakeTelemetry();
    final sink = FakeReceiptSink();
    final preferences = SharedPreferencesAsync();
    FakeFrame frame(BigInt? balance, {bool actor = true}) =>
        FakeFrame(role: 2, actorStatePresent: actor, uecBalance: balance);
    final large = BigInt.parse('90071992547409930');
    service.update(TelemetryStatus.connected, data: frame(large));
    await tester.pumpWidget(
      HudApp(telemetry: service, window: FakeWindow(), receiptAudioSink: sink),
    );
    await tester.pumpAndSettle();
    expect(sink.amounts, isEmpty);
    expect(find.text('到账'), findsOneWidget);
    final toggle = find.byKey(const ValueKey('audio-receipt'));
    final master = find.byKey(const ValueKey('audio-enabled'));
    final slider = find.byKey(const ValueKey('audio-volume'));
    service.update(
      TelemetryStatus.connected,
      data: frame(large + BigInt.from(123)),
    );
    await tester.pump();
    expect(sink.amounts, [BigInt.from(123)]);
    tester.widget<Slider>(slider).onChanged!(0.33);
    await tester.pump();
    expect(sink.volumes.last, 0.33);
    service.update(
      TelemetryStatus.connected,
      data: frame(large + BigInt.from(128)),
    );
    await tester.pump();
    expect(sink.amounts, [BigInt.from(123)]);
    sink.finish();
    await tester.pump();
    expect(sink.amounts, [BigInt.from(123), BigInt.from(5)]);
    service.update(
      TelemetryStatus.connected,
      data: frame(large + BigInt.from(130)),
    );
    tester.widget<Switch>(toggle).onChanged!(false);
    await tester.pump();
    expect(await preferences.getBool('audio_receipt_enabled'), isFalse);
    sink.finish();
    await tester.pump();
    expect(sink.amounts.length, 2);
    service.update(
      TelemetryStatus.connected,
      data: frame(large + BigInt.from(131)),
    );
    await tester.pump();
    tester.widget<Switch>(toggle).onChanged!(true);
    tester.widget<Switch>(master).onChanged!(false);
    await tester.pump();
    service.update(
      TelemetryStatus.connected,
      data: frame(large + BigInt.from(132)),
    );
    await tester.pump();
    tester.widget<Switch>(master).onChanged!(true);
    await tester.pump();
    service.update(
      TelemetryStatus.connected,
      data: frame(large + BigInt.from(130)),
    );
    service.update(
      TelemetryStatus.connected,
      data: frame(large + BigInt.from(130)),
    );
    await tester.pump();
    expect(sink.amounts.length, 2);
    service.update(TelemetryStatus.connected, data: frame(null));
    service.update(
      TelemetryStatus.connected,
      data: frame(large + BigInt.from(150)),
    );
    await tester.pump();
    expect(sink.amounts.length, 2);
    service.update(TelemetryStatus.connected, data: frame(large, actor: false));
    service.update(
      TelemetryStatus.connected,
      data: frame(large + BigInt.from(200)),
    );
    await tester.pump();
    expect(sink.amounts.length, 2);
    service.update(TelemetryStatus.stale);
    service.update(
      TelemetryStatus.connected,
      data: frame(large + BigInt.from(300)),
    );
    await tester.pump();
    expect(sink.amounts.length, 2);
    service.update(
      TelemetryStatus.connected,
      data: frame(large + BigInt.from(310)),
    );
    await tester.pump();
    expect(sink.amounts.last, BigInt.from(10));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(sink.disposed, isTrue);
    service.dispose();
  });

  testWidgets('audio setting defaults on and persists without the passphrase', (
    tester,
  ) async {
    final service = FakeTelemetry();
    final window = FakeWindow();
    final audio = find.byKey(const ValueKey('audio-enabled'));
    final preferences = SharedPreferencesAsync();
    await tester.pumpWidget(HudApp(telemetry: service, window: window));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '通行短语'), 'secret');
    await tester.ensureVisible(audio);
    expect(tester.widget<Switch>(audio).value, isTrue);
    await tester.tap(audio);
    await tester.pumpAndSettle();
    expect(await preferences.getBool('audio_enabled'), isFalse);
    expect(await preferences.getAll(), {'audio_enabled': false});

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(HudApp(telemetry: service, window: window));
    await tester.pumpAndSettle();
    await tester.ensureVisible(audio);
    expect(tester.widget<Switch>(audio).value, isFalse);
    expect(
      tester
          .widget<TextField>(find.widgetWithText(TextField, '通行短语'))
          .controller!
          .text,
      isEmpty,
    );
    await tester.tap(audio);
    await tester.pumpAndSettle();
    expect(await preferences.getAll(), {'audio_enabled': true});
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(HudApp(telemetry: service, window: window));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(audio).value, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
  });

  testWidgets(
    'independent audio settings and volume persist with legacy master',
    (tester) async {
      final preferences = SharedPreferencesAsync();
      await preferences.setBool('audio_enabled', false);
      final service = FakeTelemetry();
      final sink = FakeAlertSink();
      final keys = ['over_g', 'pull_up', 'altitude', 'rwr', 'receipt'];
      await tester.pumpWidget(
        HudApp(telemetry: service, window: FakeWindow(), audioSink: sink),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Switch>(find.byKey(const ValueKey('audio-enabled')))
            .value,
        isFalse,
      );
      for (final key in keys) {
        expect(
          tester.widget<Switch>(find.byKey(ValueKey('audio-$key'))).value,
          isTrue,
        );
      }
      final slider = find.byKey(const ValueKey('audio-volume'));
      expect(tester.widget<Slider>(slider).value, 1);
      tester.widget<Slider>(slider).onChanged!(0.42);
      for (final key in keys) {
        tester.widget<Switch>(find.byKey(ValueKey('audio-$key'))).onChanged!(
          false,
        );
      }
      await tester.pumpAndSettle();
      expect(sink.volumes.last, 0.42);
      expect(await preferences.getDouble('audio_volume'), 0.42);
      for (final key in keys) {
        expect(await preferences.getBool('audio_${key}_enabled'), isFalse);
      }
      expect(await preferences.getBool('audio_enabled'), isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
      final nextSink = FakeAlertSink();
      await tester.pumpWidget(
        HudApp(telemetry: service, window: FakeWindow(), audioSink: nextSink),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<Slider>(slider).value, 0.42);
      expect(nextSink.volumes.last, 0.42);
      for (final key in keys) {
        expect(
          tester.widget<Switch>(find.byKey(ValueKey('audio-$key'))).value,
          isFalse,
        );
      }
      expect(
        tester
            .widget<Switch>(find.byKey(const ValueKey('audio-enabled')))
            .value,
        isFalse,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      service.dispose();
    },
  );

  testWidgets('invalid stored audio volume falls back to full volume', (
    tester,
  ) async {
    for (final value in [-1.0, 1.1, double.nan, double.infinity]) {
      await SharedPreferencesAsync().setDouble('audio_volume', value);
      final service = FakeTelemetry();
      final sink = FakeAlertSink();
      await tester.pumpWidget(
        HudApp(telemetry: service, window: FakeWindow(), audioSink: sink),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<Slider>(find.byKey(const ValueKey('audio-volume'))).value,
        1,
      );
      expect(sink.volumes.last, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      service.dispose();
    }
  });

  testWidgets('audio loading and rapid toggles do not overwrite newer state', (
    tester,
  ) async {
    final preferences = DelayedAudioPreferences();
    SharedPreferencesAsyncPlatform.instance = preferences;
    final service = FakeTelemetry();
    final audio = find.byKey(const ValueKey('audio-enabled'));
    await tester.pumpWidget(HudApp(telemetry: service, window: FakeWindow()));
    await tester.pump();
    expect(tester.widget<Switch>(audio).value, isTrue);
    expect(tester.widget<Switch>(audio).onChanged, isNull);
    preferences.readGate.complete();
    await tester.pumpAndSettle();
    await tester.ensureVisible(audio);
    expect(tester.widget<Switch>(audio).value, isFalse);
    await tester.tap(audio);
    await tester.pumpAndSettle();
    await tester.tap(audio);
    await tester.pumpAndSettle();
    expect(preferences.writes, 1);
    preferences.writeGate.complete();
    await tester.pumpAndSettle();
    expect(preferences.writes, 2);
    expect(await SharedPreferencesAsync().getBool('audio_enabled'), isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
  });

  testWidgets(
    'desktop scrollbars are hidden while wheel and drag still scroll',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final service = FakeTelemetry();
      final window = FakeWindow();
      await tester.pumpWidget(HudApp(telemetry: service, window: window));
      await tester.pumpAndSettle();
      final scrollable = find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first;
      final position = tester.state<ScrollableState>(scrollable).position;
      expect(position.maxScrollExtent, greaterThan(0));
      expect(find.byType(Scrollbar), findsNothing);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(find.byType(ListView)));
      await tester.pump();
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: tester.getCenter(find.byType(ListView)),
          scrollDelta: const Offset(0, 180),
          kind: PointerDeviceKind.mouse,
        ),
      );
      await tester.pumpAndSettle();
      expect(position.pixels, greaterThan(0));
      final afterWheel = position.pixels;
      await tester.drag(find.byType(ListView), const Offset(0, -180));
      await tester.pumpAndSettle();
      expect(position.pixels, greaterThan(afterWheel));
      expect(find.byType(Scrollbar), findsNothing);
      service.update(TelemetryStatus.connected, data: FakeFrame());
      await tester.pump();
      await tester.scrollUntilVisible(
        find.text('进入 Overlay'),
        -300,
        scrollable: scrollable,
      );
      await tester.tap(find.text('进入 Overlay'));
      await tester.pumpAndSettle();
      expect(find.byType(Scrollbar), findsNothing);
      await mouse.removePointer();
      await tester.pumpWidget(const SizedBox.shrink());
      service.dispose();
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets('position sliders remain isolated during connection', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final semantics = tester.ensureSemantics();
    final service = FakeTelemetry();
    await tester.pumpWidget(HudApp(telemetry: service, window: FakeWindow()));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('position-水平')));
    await tester.pumpAndSettle();
    expect(find.byType(Slider), findsNWidgets(3));
    for (final slider in tester.widgetList<Slider>(find.byType(Slider))) {
      expect(slider.onChanged, isNotNull);
    }
    for (final slider in find.byType(Slider).evaluate()) {
      expect(
        slider.findAncestorWidgetOfExactType<Overlay>()?.initialEntries,
        isNotEmpty,
      );
    }
    await tester.ensureVisible(find.text('连接'));
    await tester.enterText(find.byType(TextField).first, 'diagnostic');
    await tester.tap(find.text('连接'));
    await tester.pumpAndSettle();
    expect(service.status, TelemetryStatus.connecting);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
    semantics.dispose();
  });

  testWidgets('settings persist after recreating the screen', (tester) async {
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = FakeTelemetry();
    final window = FakeWindow();
    service.update(
      TelemetryStatus.connected,
      data: FakeFrame(radarAltitude: 100),
    );
    await tester.pumpWidget(HudApp(telemetry: service, window: window));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('英尺'));
    await tester.tap(find.text('英尺'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('overlay-hotkey')));
    await tester.tap(find.byKey(const ValueKey('overlay-hotkey')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('F11').last);
    await tester.pumpAndSettle();
    final combatKey = find.byKey(const ValueKey('combat-hotkey'));
    await tester.ensureVisible(combatKey);
    await tester.tap(combatKey);
    await tester.pumpAndSettle();
    await tester.tap(find.text('F10').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('position-水平')));
    await tester.enterText(find.byKey(const ValueKey('position-水平')), '42.5');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('position-垂直')), '75');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(HudApp(telemetry: service, window: window));
    await tester.pumpAndSettle();
    expect(window.hotkey, 0x7a);
    expect(window.combatHotkey, 0x79);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('position-水平')))
          .controller!
          .text,
      '42.5',
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('position-垂直')))
          .controller!
          .text,
      '75.0',
    );
    await tester.ensureVisible(find.text('328'));
    expect(find.text('328'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
  });

  testWidgets('overlay scale persists and changes captured frame size', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = FakeTelemetry();
    final window = FakeWindow();
    service.update(
      TelemetryStatus.connected,
      data: FakeFrame(radarAltitude: 100),
    );
    Future<void> waitForFrame(int count) async {
      for (
        var i = 0;
        i < 60 && window.frames.where((f) => !f.transparent).length < count;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(
        window.frames.where((f) => !f.transparent).length,
        greaterThanOrEqualTo(count),
      );
    }

    await tester.pumpWidget(HudApp(telemetry: service, window: window));
    await tester.pumpAndSettle();
    final scaleFinder = find.byKey(const ValueKey('overlay-scale'));
    await tester.ensureVisible(scaleFinder);
    expect(tester.widget<DropdownButton<int>>(scaleFinder).value, 100);
    await tester.ensureVisible(find.text('进入 Overlay'));
    await tester.tap(find.text('进入 Overlay'));
    await tester.pump(const Duration(milliseconds: 100));
    await waitForFrame(1);
    final original = window.frames.lastWhere((f) => !f.transparent);
    window.toggle!();
    await tester.pumpAndSettle();
    await tester.ensureVisible(scaleFinder);
    await tester.tap(scaleFinder);
    await tester.pumpAndSettle();
    await tester.tap(find.text('150%').last);
    await tester.pumpAndSettle();
    expect(await SharedPreferencesAsync().getInt('overlay_scale_percent'), 150);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(HudApp(telemetry: service, window: window));
    await tester.pumpAndSettle();
    await tester.ensureVisible(scaleFinder);
    expect(tester.widget<DropdownButton<int>>(scaleFinder).value, 150);
    await tester.ensureVisible(find.text('进入 Overlay'));
    await tester.tap(find.text('进入 Overlay'));
    await tester.pump(const Duration(milliseconds: 100));
    await waitForFrame(2);
    final enlarged = window.frames.lastWhere((f) => !f.transparent);
    expect(enlarged.width, closeTo(original.width * 1.5, 1));
    expect(enlarged.height, closeTo(original.height * 1.5, 2));
    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
  });

  testWidgets('saved passphrase connects and failures leave it editable', (
    tester,
  ) async {
    final service = FakeTelemetry();
    final store = FakePassphraseStore('old-secret');
    final window = FakeWindow();
    await tester.pumpWidget(
      HudApp(telemetry: service, window: window, passphraseStore: store),
    );
    await tester.pumpAndSettle();
    expect(service.received, 'old-secret');
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller!.text,
      'old-secret',
    );
    expect(find.text('进入 Overlay'), findsNothing);
    window.toggle!();
    await tester.pump();
    expect(window.overlay, isFalse);
    service.update(TelemetryStatus.unauthenticated, error: '认证失败');
    await tester.pump();
    expect(find.text('断开'), findsNothing);
    expect(store.writes, isEmpty);
    await tester.enterText(find.byType(TextField).first, 'new-secret');
    await tester.tap(find.text('连接'));
    await tester.pump();
    expect(service.received, 'new-secret');
    service.update(TelemetryStatus.connected, data: FakeFrame());
    await tester.pumpAndSettle();
    expect(store.writes, ['new-secret']);
    expect(find.text('进入 Overlay'), findsOneWidget);
    expect(find.text('断开'), findsOneWidget);
    service.update(TelemetryStatus.connected, data: FakeFrame());
    await tester.pump();
    expect(store.writes, ['new-secret']);
    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
  });

  testWidgets('delayed load never overwrites user edits', (tester) async {
    final service = FakeTelemetry();
    final store = FakePassphraseStore()..readGate = Completer<String?>();
    await tester.pumpWidget(
      HudApp(telemetry: service, window: FakeWindow(), passphraseStore: store),
    );
    await tester.pump();
    await tester.enterText(find.byType(TextField).first, 'typed');
    store.readGate!.complete('saved');
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller!.text,
      'typed',
    );
    expect(service.received, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
  });

  testWidgets('initial network failure retains saved passphrase', (
    tester,
  ) async {
    final service = FakeTelemetry();
    final store = FakePassphraseStore('saved-secret');
    await tester.pumpWidget(
      HudApp(telemetry: service, window: FakeWindow(), passphraseStore: store),
    );
    await tester.pumpAndSettle();
    service.update(TelemetryStatus.error, error: '游戏未开启');
    await tester.pump();
    expect(find.text('断开'), findsNothing);
    expect(find.text('进入 Overlay'), findsNothing);
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller!.text,
      'saved-secret',
    );
    expect(store.writes, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
  });

  testWidgets('storage write failures are shown without the secret', (
    tester,
  ) async {
    final service = FakeTelemetry();
    final store = FakePassphraseStore()..failWrite = true;
    await tester.pumpWidget(
      HudApp(telemetry: service, window: FakeWindow(), passphraseStore: store),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'test-secret');
    await tester.tap(find.text('连接'));
    await tester.pump();
    service.update(TelemetryStatus.connected, data: FakeFrame());
    await tester.pumpAndSettle();
    expect(find.textContaining('无法保存通行短语'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
  });

  testWidgets('authentication errors are shown', (tester) async {
    final service = FakeTelemetry();
    final window = FakeWindow();
    await tester.pumpWidget(HudApp(telemetry: service, window: window));
    await tester.pumpAndSettle();
    expect(window.hotkey, 0x74);
    service.update(TelemetryStatus.unauthenticated, error: '认证失败，请检查短语');
    await tester.pump();
    expect(find.textContaining('认证失败，请检查短语'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
  });

  testWidgets('window logo precedes title and is hidden in overlay', (
    tester,
  ) async {
    PackageInfo.setMockInitialValues(
      appName: 'Better SC HUD',
      packageName: 'sc_better_hud',
      version: '2.3.4',
      buildNumber: '1',
      buildSignature: '',
    );
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = FakeTelemetry();
    final window = FakeWindow();
    service.update(
      TelemetryStatus.connected,
      data: FakeFrame(radarAltitude: 123),
    );
    await tester.pumpWidget(HudApp(telemetry: service, window: window));
    await tester.pumpAndSettle();
    final logo = find.byKey(const ValueKey('window-logo'));
    final title = find.text('Better SC HUD');
    expect(logo, findsOneWidget);
    expect(
      tester.widget<Image>(logo).image,
      isA<AssetImage>().having(
        (image) => image.assetName,
        'assetName',
        'asset/img/logo_full.png',
      ),
    );
    expect(tester.getTopLeft(logo).dx, lessThan(tester.getTopLeft(title).dx));
    final clip = find
        .ancestor(of: logo, matching: find.byType(ClipRRect))
        .first;
    expect(
      tester.widget<ClipRRect>(clip).borderRadius,
      BorderRadius.circular(20),
    );
    expect(find.text('实时遥测 · 飞行状态与航行信息 · v2.3.4'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('进入 Overlay'));
    await tester.pumpAndSettle();
    expect(logo, findsNothing);
    expect(find.textContaining('v2.3.4'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
  });

  testWidgets('overlay hides stale, disconnected and ineligible frames', (
    tester,
  ) async {
    final service = FakeTelemetry();
    final window = FakeWindow();
    service.update(
      TelemetryStatus.connected,
      data: FakeFrame(radarAltitude: 123),
    );
    await tester.pumpWidget(HudApp(telemetry: service, window: window));
    await tester.pumpAndSettle();
    await tester.tap(find.text('进入 Overlay'));
    await tester.pumpAndSettle();
    expect(window.overlay, isTrue);
    expect(find.text('123 m'), findsOneWidget);
    expect(
      tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
      Colors.transparent,
    );
    service.update(TelemetryStatus.stale, data: FakeFrame(radarAltitude: 123));
    await tester.pump();
    expect(find.byKey(const ValueKey('hud-panel')), findsNothing);
    service.update(
      TelemetryStatus.connected,
      data: FakeFrame(role: 2, radarAltitude: 123),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('hud-panel')), findsNothing);
    service.update(
      TelemetryStatus.disconnected,
      data: FakeFrame(radarAltitude: 123),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('hud-panel')), findsNothing);
    window.toggle!();
    await tester.pumpAndSettle();
    expect(find.text('Better SC HUD'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
  });

  testWidgets('wanted stars are an independent fixed corner layer', (
    tester,
  ) async {
    final service = FakeTelemetry();
    final window = FakeWindow()
      ..display = const HudDisplayInfo(
        left: -1920,
        top: 0,
        width: 1920,
        height: 1080,
        dpi: 192,
        gameFound: true,
      );
    service.update(
      TelemetryStatus.connected,
      data: FakeFrame(role: 2, crimeStat: 2),
    );
    await tester.pumpWidget(HudApp(telemetry: service, window: window));
    await tester.pumpAndSettle();
    await tester.tap(find.text('进入 Overlay'));
    await tester.pump(const Duration(milliseconds: 100));
    for (
      var i = 0;
      i < 80 && !window.frames.any((f) => f.starsPixels != null);
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    final frame = window.frames.lastWhere((f) => f.starsPixels != null);
    expect(frame.transparent, isTrue);
    expect((frame.starsWidth, frame.starsHeight), (392, 104));
    expect((frame.starsRightInset, frame.starsTopInset), (80, 48));
    expect(frame.starsPixels!.any((v) => v != 0), isTrue);
    service.update(
      TelemetryStatus.connected,
      data: FakeFrame(role: 2, crimeStat: 5),
    );
    await tester.pump(const Duration(milliseconds: 100));
    for (
      var i = 0;
      i < 80 &&
          (window.frames.last.starsPixels == null ||
              listEquals(window.frames.last.starsPixels, frame.starsPixels));
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(window.frames.last.starsPixels, isNotNull);
    expect(
      listEquals(window.frames.last.starsPixels, frame.starsPixels),
      isFalse,
    );
    service.update(
      TelemetryStatus.connected,
      data: FakeFrame(role: 2, crimeStat: 0),
    );
    await tester.pump();
    expect(window.frames.last.starsPixels, isNull);
    expect(window.frames.last.transparent, isTrue);
    service.update(TelemetryStatus.stale);
    await tester.pump();
    expect(window.frames.last.transparent, isTrue);
    expect(window.frames.last.starsPixels, isNull);
    window.toggle!();
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
  });

  testWidgets(
    'overlay submits compact transparent premultiplied pixels at display DPI',
    (tester) async {
      final service = FakeTelemetry();
      final window = FakeWindow()
        ..display = const HudDisplayInfo(
          left: -800,
          top: 0,
          width: 320,
          height: 600,
          dpi: 192,
          gameFound: true,
        );
      service.update(
        TelemetryStatus.connected,
        data: FakeFrame(radarAltitude: 123),
      );
      await tester.pumpWidget(HudApp(telemetry: service, window: window));
      await tester.pumpAndSettle();
      await tester.tap(find.text('进入 Overlay'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      for (
        var i = 0;
        i < 50 && !window.frames.any((f) => !f.transparent);
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      final frame = window.frames.lastWhere((f) => !f.transparent);
      expect(frame.width, lessThanOrEqualTo(320));
      expect(frame.height, lessThanOrEqualTo(600));
      expect(frame.width, greaterThan(1));
      expect(frame.x, 1);
      expect(frame.y, .5);
      expect(frame.pixels.length, frame.width * frame.height * 4);
      expect(frame.pixels.where((v) => v != 0), isNotEmpty);
      var transparentPixels = 0;
      for (var i = 0; i < frame.pixels.length; i += 4) {
        final alpha = frame.pixels[i + 3];
        if (alpha == 0) transparentPixels++;
        expect(frame.pixels[i], lessThanOrEqualTo(alpha));
        expect(frame.pixels[i + 1], lessThanOrEqualTo(alpha));
        expect(frame.pixels[i + 2], lessThanOrEqualTo(alpha));
      }
      expect(transparentPixels, greaterThan(0));
      await tester.pumpWidget(const SizedBox.shrink());
      service.dispose();
    },
  );

  testWidgets('pending capture cannot overwrite disconnect or role changes', (
    tester,
  ) async {
    final service = FakeTelemetry();
    final window = FakeWindow();
    service.update(
      TelemetryStatus.connected,
      data: FakeFrame(radarAltitude: 123),
    );
    await tester.pumpWidget(HudApp(telemetry: service, window: window));
    await tester.pumpAndSettle();
    await tester.tap(find.text('进入 Overlay'));
    await tester.pump();
    window.blockDisplay = Completer<void>();
    await tester.pump(const Duration(milliseconds: 100));
    service.update(TelemetryStatus.disconnected);
    await tester.pump();
    window.blockDisplay!.complete();
    await tester.pump();
    await tester.pump();
    expect(window.frames.last.transparent, isTrue);
    expect(window.frames.where((frame) => !frame.transparent), isEmpty);
    window.blockDisplay = null;
    service.update(TelemetryStatus.connected, data: FakeFrame(role: 2));
    await tester.pump();
    expect(window.frames.last.transparent, isTrue);
    window.toggle!();
    await tester.pumpAndSettle();
    expect(window.overlay, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
  });

  testWidgets(
    'an in-flight frame is followed by a clear before switching modes',
    (tester) async {
      final service = FakeTelemetry();
      final window = FakeWindow();
      service.update(
        TelemetryStatus.connected,
        data: FakeFrame(radarAltitude: 200),
      );
      await tester.pumpWidget(HudApp(telemetry: service, window: window));
      await tester.pumpAndSettle();
      await tester.tap(find.text('进入 Overlay'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      for (
        var i = 0;
        i < 50 && !window.frames.any((f) => !f.transparent);
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(window.frames.any((f) => !f.transparent), isTrue);
      final before = window.frames.length;
      service.update(TelemetryStatus.connected, data: FakeFrame(role: 3));
      await tester.pump();
      expect(window.frames.length, greaterThan(before));
      expect(window.frames.last.transparent, isTrue);
      window.toggle!();
      await tester.pumpAndSettle();
      expect(window.overlay, isFalse);
      window.toggle!();
      await tester.pumpAndSettle();
      expect(window.overlay, isTrue);
      service.update(TelemetryStatus.stale);
      await tester.pump();
      expect(window.frames.last.transparent, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(window.overlay, isFalse);
      service.dispose();
    },
  );

  testWidgets('telemetry bursts are coalesced before display readback', (
    tester,
  ) async {
    final service = FakeTelemetry();
    final window = FakeWindow();
    service.update(
      TelemetryStatus.connected,
      data: FakeFrame(radarAltitude: 1),
    );
    await tester.pumpWidget(HudApp(telemetry: service, window: window));
    await tester.pumpAndSettle();
    await tester.tap(find.text('进入 Overlay'));
    await tester.pump();
    for (var i = 0; i < 10; i++) {
      service.update(
        TelemetryStatus.connected,
        data: FakeFrame(radarAltitude: i.toDouble()),
      );
    }
    await tester.pump(const Duration(milliseconds: 99));
    expect(window.frames.where((frame) => !frame.transparent), isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    for (var i = 0; i < 50 && !window.frames.any((f) => !f.transparent); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(window.frames.where((frame) => !frame.transparent).length, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
  });

  testWidgets('disconnect clears after an already in-flight present', (
    tester,
  ) async {
    final service = FakeTelemetry();
    final window = FakeWindow();
    service.update(
      TelemetryStatus.connected,
      data: FakeFrame(radarAltitude: 1),
    );
    await tester.pumpWidget(HudApp(telemetry: service, window: window));
    await tester.pumpAndSettle();
    await tester.tap(find.text('进入 Overlay'));
    await tester.pump();
    window.blockPresent = Completer<void>();
    window.presentStarted = Completer<void>();
    await tester.pump(const Duration(milliseconds: 100));
    for (var i = 0; i < 50 && !window.presentStarted!.isCompleted; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(window.presentStarted!.isCompleted, isTrue);
    service.update(TelemetryStatus.disconnected);
    await tester.pump();
    window.blockPresent!.complete();
    await tester.pump();
    await tester.pump();
    expect(window.frames.any((f) => !f.transparent), isTrue);
    expect(window.frames.last.transparent, isTrue);
    window.toggle!();
    await tester.pumpAndSettle();
    expect(window.overlay, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
  });

  testWidgets('location and deep space values render in both modes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = FakeTelemetry();
    final window = FakeWindow();
    service.update(
      TelemetryStatus.connected,
      data: FakeFrame(
        radarAltitude: 3.4028234663852886e38,
        verticalSpeed: -10,
        locationHierarchy: ['Stanton', 'Crusader', 'Yela'],
      ),
    );
    await tester.pumpWidget(HudApp(telemetry: service, window: window));
    await tester.pumpAndSettle();
    expect(find.text('Stanton / Crusader / Yela'), findsOneWidget);
    expect(find.text('矿物分布'), findsNothing);
    final miningToggle = find.byKey(const ValueKey('mining-enabled'));
    tester.widget<Switch>(miningToggle).onChanged!(true);
    await tester.pumpAndSettle();
    expect(await SharedPreferencesAsync().getBool('mining_enabled'), isTrue);
    expect(find.text('矿物分布'), findsOneWidget);
    expect(find.text('雷达高度'), findsNothing);
    expect(find.text('垂直速度'), findsNothing);
    expect(find.text('估算落地时间'), findsNothing);
    await tester.tap(find.text('进入 Overlay'));
    await tester.pumpAndSettle();
    expect(find.text('Stanton / Crusader / Yela'), findsOneWidget);
    expect(find.text('矿物分布'), findsNothing);
    expect(find.text('雷达高度'), findsNothing);
    expect(find.text('垂直速度'), findsNothing);
    expect(find.text('估算落地时间'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
  });

  testWidgets('position drag and percentage input clamp and follow viewport', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = FakeTelemetry();
    final window = FakeWindow();
    service.update(
      TelemetryStatus.connected,
      data: FakeFrame(radarAltitude: 50, locationHierarchy: ['Yela']),
    );
    await tester.pumpWidget(HudApp(telemetry: service, window: window));
    await tester.pumpAndSettle();
    await Scrollable.ensureVisible(
      tester.element(find.byKey(const ValueKey('position-marker'))),
      alignment: 0.5,
    );
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('position-marker'))),
    );
    await gesture.moveBy(const Offset(-30, -30));
    await tester.pump();
    await gesture.moveBy(const Offset(-1000, -1000));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('position-水平')))
          .controller!
          .text,
      '0.0',
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('position-垂直')))
          .controller!
          .text,
      '0.0',
    );
    await tester.enterText(find.byKey(const ValueKey('position-水平')), '150');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('position-水平')))
          .controller!
          .text,
      '100.0',
    );
    await tester.scrollUntilVisible(
      find.text('进入 Overlay'),
      -300,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.ensureVisible(find.text('进入 Overlay'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('进入 Overlay'));
    await tester.pumpAndSettle();
    final panel = find.byKey(const ValueKey('hud-panel'));
    expect(tester.getTopRight(panel).dx, 1200);
    expect(tester.getTopRight(panel).dy, 0);
    expect(find.text('Yela'), findsOneWidget);
    tester.view.physicalSize = const Size(800, 600);
    await tester.pumpAndSettle();
    expect(tester.getTopRight(panel).dx, 800);
    expect(tester.getTopRight(panel).dy, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
  });

  testWidgets('platform failure preserves normal mode', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = FakeTelemetry();
    service.update(TelemetryStatus.connected, data: FakeFrame());
    final window = FakeWindow()..failInitialize = true;
    await tester.pumpWidget(HudApp(telemetry: service, window: window));
    await tester.pumpAndSettle();
    expect(find.textContaining('窗口功能不可用'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '进入 Overlay'))
          .onPressed,
      isNull,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
  });

  testWidgets('hotkey can be changed and failed overlay stays in normal mode', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = FakeTelemetry();
    service.update(TelemetryStatus.connected, data: FakeFrame());
    final window = FakeWindow()..failOverlay = true;
    await tester.pumpWidget(HudApp(telemetry: service, window: window));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('overlay-hotkey')));
    await tester.tap(find.byKey(const ValueKey('overlay-hotkey')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('F11').last);
    await tester.pumpAndSettle();
    expect(window.hotkey, 0x7a);
    await tester.scrollUntilVisible(
      find.text('进入 Overlay'),
      -300,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(find.text('进入 Overlay'));
    await tester.pumpAndSettle();
    expect(window.overlay, isFalse);
    expect(find.text('Better SC HUD'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('切换窗口模式失败'),
      300,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.textContaining('切换窗口模式失败'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
  });

  testWidgets('console adapts to a narrow viewport', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = FakeTelemetry();
    service.update(
      TelemetryStatus.connected,
      data: FakeFrame(radarAltitude: 100),
    );
    await tester.pumpWidget(HudApp(telemetry: service, window: FakeWindow()));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(
      find.text('雷达高度'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('100'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
  });
}
