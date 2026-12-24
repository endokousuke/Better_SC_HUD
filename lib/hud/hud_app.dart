import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../platform/portable_preferences.dart';
import '../platform/window_controller.dart';
import '../telemetry/passphrase_store.dart';
import '../telemetry/telemetry_service.dart';
import 'alert_audio.dart';
import 'hud_data.dart';
import 'hud_panel.dart';
import 'personal_panel.dart';
import 'receipt_audio.dart';
import 'vitals_tracker.dart';
import 'wanted_stars.dart';

class HudApp extends StatelessWidget {
  const HudApp({
    super.key,
    this.telemetry,
    this.window,
    this.audioSink,
    this.receiptAudioSink,
    this.passphraseStore,
  });

  /// Injected dependencies remain owned by the caller.
  final TelemetryService? telemetry;
  final HudWindowController? window;
  final AlertAudioSink? audioSink;
  final ReceiptAudioSink? receiptAudioSink;
  final PassphraseStore? passphraseStore;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Better SC HUD',
    debugShowCheckedModeBanner: false,
    scrollBehavior: const MaterialScrollBehavior().copyWith(scrollbars: false),
    theme: ThemeData(
      brightness: Brightness.dark,
      colorScheme: ColorScheme.fromSeed(
        seedColor: hudCyan,
        brightness: Brightness.dark,
      ),
      scaffoldBackgroundColor: const Color(0xFF09151B),
      useMaterial3: true,
    ),
    home: HudScreen(
      telemetry: telemetry,
      window: window,
      audioSink: audioSink,
      receiptAudioSink: receiptAudioSink,
      passphraseStore: passphraseStore,
    ),
  );
}

class HudScreen extends StatefulWidget {
  const HudScreen({
    super.key,
    this.telemetry,
    this.window,
    this.audioSink,
    this.receiptAudioSink,
    this.passphraseStore,
  });
  final TelemetryService? telemetry;
  final HudWindowController? window;
  final AlertAudioSink? audioSink;
  final ReceiptAudioSink? receiptAudioSink;
  final PassphraseStore? passphraseStore;

  @visibleForTesting
  static SharedPreferencesAsync Function()? preferencesFactory;

  @override
  State<HudScreen> createState() => _HudScreenState();
}

class _HudScreenState extends State<HudScreen> {
  late final TelemetryService _telemetry;
  late final HudWindowController _window;
  late final AlertAudioController _alerts;
  late final ReceiptAudioController _receipts;
  late final PassphraseStore _passphraseStore;
  final _passphrase = TextEditingController();
  String? _attemptedPassphrase;
  bool _passphraseEdited = false;
  int _connectionGeneration = 0;
  Future<void> _passphraseWrite = Future.value();
  String? _passphraseError;
  late final _preferences =
      HudScreen.preferencesFactory?.call() ?? PortablePreferences();
  final _xInput = TextEditingController(text: '100');
  final _yInput = TextEditingController(text: '50');
  bool _overlay = false;
  bool _feet = false;
  int _overlayScalePercent = 100;
  bool _overlayScaleEdited = false;
  Future<void> _overlayScaleSave = Future.value();
  bool _audioEnabled = true;
  bool _audioReady = false;
  late final Future<void> _audioSettingsLoaded;
  double _audioVolume = 1;
  final Map<String, bool> _audioChannels = {
    'over_g': true,
    'pull_up': true,
    'altitude': true,
    'rwr': true,
    'death': true,
    'receipt': true,
  };
  Future<void> _audioSave = Future.value();
  double _positionX = 1;
  double _positionY = 0.5;
  Future<void> _positionSave = Future.value();
  bool _windowBusy = false;
  bool _windowReady = false;
  int _hotkey = 0x74; // Windows VK_F5.
  int _combatHotkey = 0x75; // Windows VK_F6.
  int _scriptHotkey = 0x76; // Windows VK_F7.
  bool _combat = false;
  String? _windowError;
  String? _settingsError;
  String? _appVersion;
  Future<void>? _pendingWindow;
  Future<void> _windowOperations = Future.value();
  Timer? _captureTimer;
  bool _capturing = false;
  bool _captureDirty = false;
  int _captureGeneration = 0;
  int? _lastRole;
  final _hunger = VitalsTracker();
  final _thirst = VitalsTracker();
  final _sampleClock = Stopwatch()..start();
  Timer? _vitalsTimer;
  Timer? _balanceTimer;
  Timer? _overlayBalanceTimer;
  BigInt? _balance;
  EarningsSession? _earnings;
  BigInt? _balanceChange;
  BigInt? _overlayBalanceChange;
  static final BigInt _scriptAmount = BigInt.from(90000000);
  bool _scriptOffset = false;
  bool _scriptRunning = false;
  BigInt? _scriptChange;
  Timer? _scriptChangeTimer;
  Timer? _scriptResetTimer;
  int? _lastCrimeRating;
  int _crimeOverride = 0; // 0 means actual telemetry.
  bool _crimeOverrideEdited = false;
  Future<void> _crimeOverrideSave = Future.value();
  int? _starsRating;
  double? _starsPixelRatio;
  Future<WantedStarsFrame?>? _starsFrame;

  // The native controller rejects overlapping operations. Failures must not
  // poison the queue; stale captures are checked inside their queued work.
  Future<T> _serializeWindow<T>(Future<T> Function() operation) {
    final result = Completer<T>();
    _windowOperations = _windowOperations.then((_) async {
      try {
        result.complete(await operation());
      } catch (error, stack) {
        result.completeError(error, stack);
      }
    });
    return result.future;
  }

  @override
  void initState() {
    super.initState();
    _telemetry = widget.telemetry ?? TelemetryService();
    _window = widget.window ?? HudWindowController();
    _passphraseStore = widget.passphraseStore ?? FilePassphraseStore();
    _alerts = AlertAudioController(
      sink: widget.audioSink,
      onError: () {
        if (mounted) setState(() => _windowError = '声音告警播放失败，请检查音频设备。');
      },
    );
    _receipts = ReceiptAudioController(
      sink: widget.receiptAudioSink,
      onError: () {
        if (mounted) setState(() => _windowError = '到账语音播放失败，请检查音频设备。');
      },
    );
    final initialData = _currentData;
    _lastRole = initialData?.actorStatePresent == true
        ? initialData?.role
        : null;
    _telemetry.addListener(_onTelemetry);
    _updatePersonalTelemetry();
    unawaited(_loadPassphrase());
    _audioSettingsLoaded = _loadAudioSetting();
    unawaited(_loadAppVersion());
    _pendingWindow = _initializeWindow();
  }

  Future<void> _loadAppVersion() async {
    try {
      final version = (await PackageInfo.fromPlatform()).version.trim();
      if (mounted && version.isNotEmpty) setState(() => _appVersion = version);
    } catch (_) {
      // The app remains usable when version metadata is unavailable.
    }
  }

  Future<void> _loadAudioSetting() async {
    bool? saved;
    double? volume;
    final channels = <String, bool>{};
    try {
      saved = await _preferences.getBool('audio_enabled');
      volume = await _preferences.getDouble('audio_volume');
      for (final key in _audioChannels.keys) {
        channels[key] =
            await _preferences.getBool('audio_${key}_enabled') ?? true;
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _settingsError =
              '无法读取或保存设置，请检查程序目录权限及 hud_settings.json 格式；现有文件不会被覆盖。',
        );
      }
    }
    if (!mounted) return;
    setState(() {
      _audioEnabled = saved ?? true;
      _audioVolume =
          volume != null && volume.isFinite && volume >= 0 && volume <= 1
          ? volume
          : 1;
      _audioChannels.addAll(channels);
      _audioReady = true;
    });
    _alerts.setVolume(_audioVolume);
    _receipts.setVolume(_audioVolume);
    _updateAlerts();
  }

  void _updateAlerts() {
    final audioEnabled = _audioReady && _audioEnabled;
    final frame = _telemetry.status == TelemetryStatus.connected
        ? _telemetry.frame
        : null;
    _receipts.setEnabled(
      audioEnabled &&
          _audioChannels['receipt']! &&
          frame?.actorStatePresent == true &&
          frame?.uecBalance != null,
    );
    if (!_deathAudioEnabled || frame == null) _alerts.clearDeath();
    _alerts.update(
      _currentData,
      enabled: audioEnabled,
      overGEnabled: _audioChannels['over_g']!,
      pullUpEnabled: _audioChannels['pull_up']!,
      altitudeEnabled: _audioChannels['altitude']!,
      rwrEnabled: _audioChannels['rwr']!,
    );
  }

  bool get _deathAudioEnabled =>
      _audioReady && _audioEnabled && _audioChannels['death']!;

  void _setAudioEnabled(bool value) {
    setState(() => _audioEnabled = value);
    _updateAlerts();
    _saveAudio(() => _preferences.setBool('audio_enabled', value));
  }

  void _setAudioChannel(String key, bool value) {
    setState(() => _audioChannels[key] = value);
    _updateAlerts();
    _saveAudio(() => _preferences.setBool('audio_${key}_enabled', value));
  }

  void _setAudioVolume(double value) {
    setState(() => _audioVolume = value);
    _alerts.setVolume(value);
    _receipts.setVolume(value);
    _saveAudio(() => _preferences.setDouble('audio_volume', value));
  }

  void _saveAudio(Future<void> Function() save) {
    // Serialize writes so rapid toggles cannot persist an older value last.
    _audioSave = _audioSave.then((_) async {
      try {
        await save();
      } catch (_) {
        if (mounted) {
          setState(
            () => _settingsError = '无法保存设置，请检查程序目录权限及 hud_settings.json 格式。',
          );
        }
      }
    });
  }

  void _onTelemetry() {
    if (!mounted) return;
    if (_telemetry.status == TelemetryStatus.connected &&
        _attemptedPassphrase != null) {
      final passphrase = _attemptedPassphrase!;
      _attemptedPassphrase = null;
      _passphraseWrite = _passphraseWrite.then((_) async {
        try {
          await _passphraseStore.write(passphrase);
          if (mounted && _passphraseError != null) {
            setState(() => _passphraseError = null);
          }
        } catch (_) {
          if (mounted) {
            setState(() => _passphraseError = '无法保存通行短语，请检查程序目录的写入权限。');
          }
        }
      });
    }
    final data = _currentData;
    final hadBalanceChange = _shownOverlayChange != null;
    _updateAlerts();
    if (_deathAudioEnabled &&
        _telemetry.status == TelemetryStatus.connected &&
        _telemetry.frame?.actorDied == true) {
      _alerts.playDeath();
    }
    _updatePersonalTelemetry();
    final crime = _crimeRating;
    if (_overlay && _lastCrimeRating != crime) {
      _invalidateCapture();
      _clearOverlay();
    }
    _lastCrimeRating = crime;
    final role = data?.actorStatePresent == true ? data?.role : null;
    if (_overlay &&
        (role != _lastRole ||
            (hadBalanceChange && _shownOverlayChange == null))) {
      _invalidateCapture();
      _clearOverlay();
    }
    _lastRole = role;
    setState(() {});
    if (_overlay && _hasOverlayContent(data)) _requestCapture();
  }

  int? get _crimeRating {
    if (_crimeOverride != 0) return _crimeOverride;
    return _currentData?.crimeStat?.clamp(0, 5);
  }

  bool _hasOverlayContent(HudData? data) =>
      data != null &&
      ((_crimeRating ?? 0) > 0 ||
          data.allowed ||
          data.personal ||
          _shownOverlayChange != null);

  BigInt? get _displayBalance => _balance == null
      ? null
      : _balance! + (_scriptOffset ? _scriptAmount : BigInt.zero);
  BigInt? get _shownBalanceChange => _scriptChange ?? _balanceChange;
  BigInt? get _shownOverlayChange => _scriptChange ?? _overlayBalanceChange;

  void _refreshOverlay() {
    if (!_overlay) return;
    _invalidateCapture();
    _clearOverlay();
    if (_hasOverlayContent(_currentData)) _requestCapture();
  }

  void _setCrimeOverride(int? value) {
    if (value == null || value < 0 || value > 5) return;
    setState(() {
      _crimeOverrideEdited = true;
      _crimeOverride = value;
      _lastCrimeRating = _crimeRating;
    });
    _refreshOverlay();
    _crimeOverrideSave = _crimeOverrideSave.then(
      (_) => _saveInt('crime_override', value),
    );
  }

  Future<void> _triggerScript() async {
    if (!_audioReady) await _audioSettingsLoaded;
    if (!mounted ||
        _telemetry.status != TelemetryStatus.connected ||
        _telemetry.frame?.actorStatePresent != true ||
        _balance == null) {
      return;
    }
    _scriptResetTimer?.cancel();
    _scriptChangeTimer?.cancel();
    _balanceTimer?.cancel();
    _overlayBalanceTimer?.cancel();
    setState(() {
      _balanceChange = null;
      _overlayBalanceChange = null;
      _scriptOffset = true;
      _scriptRunning = true;
      _scriptChange = _scriptAmount;
    });
    _receipts.announce(_scriptAmount, demo: true);
    _refreshOverlay();
    _scriptChangeTimer = Timer(const Duration(seconds: 5), () {
      if (!mounted) return;
      setState(() => _scriptChange = null);
      _refreshOverlay();
    });
    _scriptResetTimer = Timer(const Duration(seconds: 7), () {
      if (!mounted) return;
      setState(() {
        _scriptOffset = false;
        _scriptChange = -_scriptAmount;
      });
      _refreshOverlay();
      _scriptChangeTimer = Timer(const Duration(seconds: 5), () {
        if (!mounted) return;
        setState(() {
          _scriptChange = null;
          _scriptRunning = false;
        });
        _refreshOverlay();
      });
    });
  }

  Future<WantedStarsFrame?> _renderStars(int rating, double ratio) {
    if (rating <= 0) return Future.value(null);
    if (_starsRating == rating &&
        _starsPixelRatio == ratio &&
        _starsFrame != null) {
      return _starsFrame!;
    }
    _starsRating = rating;
    _starsPixelRatio = ratio;
    final pending = () async {
      final renderer = await WantedStarsRenderer.load();
      try {
        return await renderer.render(rating, ratio);
      } finally {
        renderer.dispose();
      }
    }();
    _starsFrame = pending;
    unawaited(
      pending.then<void>(
        (_) {},
        onError: (Object _, StackTrace _) {
          if (identical(_starsFrame, pending)) {
            _starsFrame = null;
            _starsPixelRatio = null;
          }
        },
      ),
    );
    return pending;
  }

  void _updatePersonalTelemetry() {
    final frame = _telemetry.status == TelemetryStatus.connected
        ? _telemetry.frame
        : null;
    if (_telemetry.status == TelemetryStatus.disconnected ||
        frame?.atMainMenu == true) {
      _earnings = null;
    }
    if (frame == null || frame.atMainMenu || !frame.actorStatePresent) {
      _scriptResetTimer?.cancel();
      _scriptChangeTimer?.cancel();
      _scriptOffset = false;
      _scriptRunning = false;
      _scriptChange = null;
      _receipts.setEnabled(false);
      _receipts.clearPending();
      _vitalsTimer?.cancel();
      _vitalsTimer = null;
      _hunger.reset();
      _thirst.reset();
      _balanceTimer?.cancel();
      _balanceTimer = null;
      _overlayBalanceTimer?.cancel();
      _overlayBalanceTimer = null;
      _balance = null;
      _balanceChange = null;
      _overlayBalanceChange = null;
      return;
    }
    if (_vitalsTimer == null) {
      _sampleVitals();
      _vitalsTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        _sampleVitals();
        setState(() {});
        if (_overlay && _currentData?.personal == true) _requestCapture();
      });
    }
    final next = frame.uecBalance;
    if (next != null) {
      final session = _earnings ??= EarningsSession(next);
      session.update(next, _sampleClock.elapsed);
    }
    if (next == null) {
      _scriptResetTimer?.cancel();
      _scriptChangeTimer?.cancel();
      _scriptOffset = false;
      _scriptRunning = false;
      _scriptChange = null;
      _receipts.setEnabled(false);
      _receipts.clearPending();
      _balanceTimer?.cancel();
      _balanceTimer = null;
      _overlayBalanceTimer?.cancel();
      _overlayBalanceTimer = null;
      _balanceChange = null;
      _overlayBalanceChange = null;
    } else if (_balance != null && _balance != next) {
      final change = next - _balance!;
      if (change > BigInt.zero) _receipts.announce(change);
      if (!_scriptRunning) {
        _balanceChange = change;
        _overlayBalanceChange = change;
        _balanceTimer?.cancel();
        _overlayBalanceTimer?.cancel();
        if (_overlay) _invalidateCapture();
        _balanceTimer = Timer(const Duration(seconds: 5), () {
          if (!mounted) return;
          setState(() => _balanceChange = null);
        });
        _overlayBalanceTimer = Timer(const Duration(seconds: 5), () {
          if (!mounted) return;
          setState(() => _overlayBalanceChange = null);
          if (_overlay) {
            _invalidateCapture();
            _clearOverlay();
            if (_hasOverlayContent(_currentData)) _requestCapture();
          }
        });
      }
    }
    _balance = next;
  }

  void _sampleVitals() {
    final frame = _telemetry.frame;
    final elapsed = _sampleClock.elapsed;
    _hunger.sample(frame?.hunger?.current, frame?.hunger?.max, elapsed);
    _thirst.sample(frame?.thirst?.current, frame?.thirst?.max, elapsed);
  }

  Widget _balancePanel({bool overlay = false}) {
    final balance = _balance;
    return BalancePanel(
      balance: _displayBalance,
      change: overlay ? _shownOverlayChange : _shownBalanceChange,
      net: balance == null ? null : _earnings?.net,
      perHour: balance == null ? null : _earnings?.lastHour,
      overlay: overlay,
    );
  }

  Widget _overlayPanels(HudData data) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (data.allowed)
        HudPanel(data: data, feet: _feet, overlay: true, combat: _combat),
      if (data.personal)
        PersonalPanel(
          hunger: _hunger.reading,
          thirst: _thirst.reading,
          overlay: true,
        ),
      if (_shownOverlayChange != null) _balancePanel(overlay: true),
    ],
  );

  void _invalidateCapture() {
    _captureGeneration++;
    _captureTimer?.cancel();
    _captureTimer = null;
    _captureDirty = false;
  }

  void _clearOverlay() {
    unawaited(
      _serializeWindow(
        () => _window.presentFrame(
          pixels: Uint8List(4),
          width: 1,
          height: 1,
          x: _positionX,
          y: _positionY,
        ),
      ).catchError((Object _) {
        if (mounted) setState(() => _windowError = '清除 Overlay 画面失败。');
      }),
    );
  }

  void _requestCapture() {
    if (!mounted || !_overlay) return;
    _captureDirty = true;
    if (_capturing || _captureTimer != null) return;
    _captureTimer = Timer(const Duration(milliseconds: 100), () {
      _captureTimer = null;
      if (!mounted || !_overlay || !_captureDirty) return;
      _captureDirty = false;
      _capturing = true;
      unawaited(
        _captureFrame().whenComplete(() {
          _capturing = false;
          if (mounted && _overlay && _captureDirty) _requestCapture();
        }),
      );
    });
  }

  Future<void> _captureFrame() async {
    final generation = _captureGeneration;
    final data = _currentData;
    if (data == null || !_hasOverlayContent(data)) return;
    bool valid() => mounted && _overlay && generation == _captureGeneration;
    ui.Image? image;
    RenderView? renderView;
    PipelineOwner? pipeline;
    BuildOwner? owner;
    RenderObjectToWidgetElement<RenderBox>? root;
    try {
      final display = await _serializeWindow(() => _window.getDisplayInfo());
      if (!mounted || !valid()) return;
      if (display.width <= 0 || display.height <= 0 || display.dpi <= 0) {
        throw StateError('Invalid display geometry');
      }
      final starRatio = math.min(
        display.devicePixelRatio,
        math.min(
          math.min(display.width, 4096) / wantedCardWidth,
          math.min(display.height, 4096) / wantedCardHeight,
        ),
      );
      final stars = await _renderStars(_crimeRating ?? 0, starRatio);
      if (!mounted || !valid()) return;
      Future<void> present(Uint8List pixels, int width, int height) =>
          _serializeWindow(() async {
            if (!valid()) return;
            await _window.presentFrame(
              pixels: pixels,
              width: width,
              height: height,
              x: _positionX,
              y: _positionY,
              starsPixels: stars?.pixels,
              starsWidth: stars?.width ?? 0,
              starsHeight: stars?.height ?? 0,
              starsRightInset:
                  (wantedStarsRightInset * display.devicePixelRatio).round(),
              starsTopInset: (wantedStarsTopInset * display.devicePixelRatio)
                  .round(),
            );
          });
      if ((!data.allowed && !data.personal && _shownOverlayChange == null) ||
          (data.personal &&
              _shownOverlayChange == null &&
              !PersonalPanel.hasOverlayContent(
                _hunger.reading,
                _thirst.reading,
              ))) {
        await present(Uint8List(4), 1, 1);
        return;
      }
      // Paint synchronously without relying on the hidden host receiving vsync.
      final view = View.of(context);
      final media = MediaQuery.of(context);
      final direction = Directionality.of(context);
      final child = InheritedTheme.captureAll(
        context,
        MediaQuery(
          data: media,
          child: Directionality(
            textDirection: direction,
            child: Material(
              type: MaterialType.transparency,
              child: SizedBox(width: 360, child: _overlayPanels(data)),
            ),
          ),
        ),
      );
      final boundary = RenderRepaintBoundary();
      pipeline = PipelineOwner();
      renderView = RenderView(
        view: view,
        configuration: const ViewConfiguration(
          logicalConstraints: BoxConstraints(maxWidth: 360, maxHeight: 4096),
          physicalConstraints: BoxConstraints(maxWidth: 360, maxHeight: 4096),
        ),
        child: boundary,
      );
      pipeline.rootNode = renderView;
      renderView.prepareInitialFrame();
      owner = BuildOwner(focusManager: FocusManager());
      root = RenderObjectToWidgetAdapter<RenderBox>(
        container: boundary,
        child: child,
      ).attachToRenderTree(owner);
      owner.buildScope(root);
      pipeline.flushLayout();
      pipeline.flushCompositingBits();
      pipeline.flushPaint();
      final size = boundary.size;
      if (size.isEmpty) return;
      final ratio = math.min(
        display.devicePixelRatio * _overlayScalePercent / 100,
        math.min(
          math.min(display.width, 4096) / size.width,
          math.min(display.height, 4096) / size.height,
        ),
      );
      image = await boundary.toImage(pixelRatio: ratio);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (bytes == null || !valid()) return;
      final pixels = bytes.buffer.asUint8List(
        bytes.offsetInBytes,
        bytes.lengthInBytes,
      );
      await present(pixels, image.width, image.height);
    } catch (error, stack) {
      debugPrint('Overlay rendering failed: $error\n$stack');
      if (valid()) setState(() => _windowError = '生成 Overlay 画面失败。');
    } finally {
      image?.dispose();
      if (root != null && owner != null) {
        root.update(
          RenderObjectToWidgetAdapter<RenderBox>(container: root.renderObject),
        );
        owner.buildScope(root);
        owner.finalizeTree();
        owner.focusManager.dispose();
      }
      pipeline?.rootNode = null;
    }
  }

  Future<void> _initializeWindow() async {
    try {
      final feet = await _preferences.getBool('altitude_feet');
      final hotkey = await _preferences.getInt('hotkey');
      final combatHotkey = await _preferences.getInt('combat_hotkey');
      final scriptHotkey = await _preferences.getInt('script_hotkey');
      final x = await _preferences.getDouble('hud_position_x');
      final y = await _preferences.getDouble('hud_position_y');
      final scale = await _preferences.getInt('overlay_scale_percent');
      final crime = await _preferences.getInt('crime_override');
      if (!mounted) return;
      setState(() {
        _feet = feet ?? false;
        if (hotkey != null && hotkey >= 0x70 && hotkey <= 0x7b) {
          _hotkey = hotkey;
        }
        if (combatHotkey != null &&
            combatHotkey >= 0x70 &&
            combatHotkey <= 0x7b &&
            combatHotkey != _hotkey) {
          _combatHotkey = combatHotkey;
        } else if (_combatHotkey == _hotkey) {
          _combatHotkey = 0x76;
        }
        final desiredScript =
            scriptHotkey != null && scriptHotkey >= 0x70 && scriptHotkey <= 0x7b
            ? scriptHotkey
            : 0x76;
        _scriptHotkey =
            desiredScript != _hotkey && desiredScript != _combatHotkey
            ? desiredScript
            : [
                0x76,
                0x74,
                0x75,
                0x77,
              ].firstWhere((key) => key != _hotkey && key != _combatHotkey);
        if (!_crimeOverrideEdited &&
            crime != null &&
            crime >= 0 &&
            crime <= 5) {
          _crimeOverride = crime;
        }
        _positionX = x != null && x.isFinite ? x.clamp(0, 1) : 1;
        _positionY = y != null && y.isFinite ? y.clamp(0, 1) : 0.5;
        if (!_overlayScaleEdited &&
            scale != null &&
            scale >= 50 &&
            scale <= 200 &&
            scale % 10 == 0) {
          _overlayScalePercent = scale;
        }
        _syncPositionInputs();
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => _settingsError =
              '无法读取或保存设置，请检查程序目录权限及 hud_settings.json 格式；现有文件不会被覆盖。',
        );
      }
    }
    try {
      await _serializeWindow(
        () => _window.initialize(
          onToggle: _requestToggle,
          onCombatToggle: _toggleCombat,
          onScriptTrigger: _triggerScript,
        ),
      );
      if (!mounted) return;
      await _serializeWindow(
        () => _window.setHotkeys(
          _hotkey,
          _combatHotkey,
          scriptKey: _scriptHotkey,
        ),
      );
      if (mounted) setState(() => _windowReady = true);
    } catch (_) {
      if (mounted) {
        setState(() => _windowError = '窗口功能不可用，仍可使用普通窗口。请检查平台支持及权限。');
      }
    }
  }

  void _requestToggle() {
    if (!mounted ||
        _windowBusy ||
        !_windowReady ||
        (!_overlay && _telemetry.status != TelemetryStatus.connected)) {
      return;
    }
    _pendingWindow = _toggleOverlay();
  }

  void _toggleCombat() {
    if (!mounted) return;
    setState(() => _combat = !_combat);
    if (_overlay) {
      _invalidateCapture();
      _clearOverlay();
      if (_hasOverlayContent(_currentData)) _requestCapture();
    }
  }

  void _requestHotkey(int? value) {
    if (!mounted || _windowBusy || !_windowReady) return;
    _pendingWindow = _changeHotkey(value);
  }

  Future<void> _toggleOverlay() async {
    if (_windowBusy || !_windowReady) return;
    final enabling = !_overlay;
    if (!enabling) {
      _invalidateCapture();
      _clearOverlay();
    }
    setState(() {
      _windowBusy = true;
      _windowError = null;
    });
    try {
      await _serializeWindow(() => _window.setOverlay(enabling));
      if (enabling &&
          (!mounted || _telemetry.status != TelemetryStatus.connected)) {
        await _serializeWindow(() => _window.setOverlay(false));
        return;
      }
      if (mounted) {
        setState(() => _overlay = enabling);
        if (enabling) {
          final data = _currentData;
          _lastRole = data?.actorStatePresent == true ? data?.role : null;
          _clearOverlay();
          _requestCapture();
        }
      }
    } catch (_) {
      if (mounted) setState(() => _windowError = '切换窗口模式失败，请检查平台支持及权限。');
      if (mounted && _overlay) _requestCapture();
    } finally {
      if (mounted) setState(() => _windowBusy = false);
    }
  }

  Future<void> _changeHotkey(int? value) async {
    if (value == null ||
        value == _hotkey ||
        value == _combatHotkey ||
        value == _scriptHotkey ||
        _windowBusy ||
        !_windowReady) {
      return;
    }
    setState(() {
      _windowBusy = true;
      _windowError = null;
    });
    try {
      await _serializeWindow(
        () =>
            _window.setHotkeys(value, _combatHotkey, scriptKey: _scriptHotkey),
      );
      if (mounted) {
        setState(() => _hotkey = value);
        unawaited(_saveInt('hotkey', value));
      }
    } catch (_) {
      if (mounted) setState(() => _windowError = '设置快捷键失败，仍使用原快捷键。');
    } finally {
      if (mounted) setState(() => _windowBusy = false);
    }
  }

  void _requestCombatHotkey(int? value) {
    if (value == null ||
        value == _combatHotkey ||
        value == _hotkey ||
        value == _scriptHotkey ||
        _windowBusy ||
        !_windowReady) {
      return;
    }
    _pendingWindow = _changeCombatHotkey(value);
  }

  Future<void> _changeCombatHotkey(int value) async {
    setState(() {
      _windowBusy = true;
      _windowError = null;
    });
    try {
      await _serializeWindow(
        () => _window.setHotkeys(_hotkey, value, scriptKey: _scriptHotkey),
      );
      if (mounted) {
        setState(() => _combatHotkey = value);
        unawaited(_saveInt('combat_hotkey', value));
      }
    } catch (_) {
      if (mounted) setState(() => _windowError = '设置快捷键失败，仍使用原快捷键。');
    } finally {
      if (mounted) setState(() => _windowBusy = false);
    }
  }

  void _requestScriptHotkey(int? value) {
    if (value == null ||
        value == _scriptHotkey ||
        value == _hotkey ||
        value == _combatHotkey ||
        _windowBusy ||
        !_windowReady) {
      return;
    }
    _pendingWindow = _changeScriptHotkey(value);
  }

  Future<void> _changeScriptHotkey(int value) async {
    setState(() {
      _windowBusy = true;
      _windowError = null;
    });
    try {
      await _serializeWindow(
        () => _window.setHotkeys(_hotkey, _combatHotkey, scriptKey: value),
      );
      if (mounted) {
        setState(() => _scriptHotkey = value);
        unawaited(_saveInt('script_hotkey', value));
      }
    } catch (_) {
      if (mounted) setState(() => _windowError = '设置快捷键失败，仍使用原快捷键。');
    } finally {
      if (mounted) setState(() => _windowBusy = false);
    }
  }

  Future<void> _saveInt(String key, int value) async {
    try {
      await _preferences.setInt(key, value);
    } catch (_) {
      if (mounted) {
        setState(
          () => _settingsError = '无法保存设置，请检查程序目录权限及 hud_settings.json 格式。',
        );
      }
    }
  }

  Future<void> _setFeet(bool value) async {
    setState(() => _feet = value);
    if (_overlay) _requestCapture();
    try {
      await _preferences.setBool('altitude_feet', value);
    } catch (_) {
      if (mounted) {
        setState(
          () => _settingsError = '无法保存设置，请检查程序目录权限及 hud_settings.json 格式。',
        );
      }
    }
  }

  void _setOverlayScale(int? value) {
    if (value == null || value < 50 || value > 200 || value % 10 != 0) return;
    setState(() {
      _overlayScaleEdited = true;
      _overlayScalePercent = value;
    });
    if (_overlay) {
      _invalidateCapture();
      _requestCapture();
    }
    _overlayScaleSave = _overlayScaleSave.then((_) async {
      try {
        await _preferences.setInt('overlay_scale_percent', value);
      } catch (_) {
        if (mounted) {
          setState(
            () => _settingsError = '无法保存设置，请检查程序目录权限及 hud_settings.json 格式。',
          );
        }
      }
    });
  }

  void _syncPositionInputs() {
    _xInput.text = (_positionX * 100).toStringAsFixed(1);
    _yInput.text = (_positionY * 100).toStringAsFixed(1);
  }

  void _setPosition(double x, double y, {bool save = false}) {
    if (!x.isFinite || !y.isFinite) return;
    setState(() {
      _positionX = x.clamp(0, 1);
      _positionY = y.clamp(0, 1);
      _syncPositionInputs();
    });
    if (_overlay) _requestCapture();
    if (save) _savePosition();
  }

  void _savePosition() {
    final x = _positionX;
    final y = _positionY;
    _positionSave = _positionSave.then((_) async {
      try {
        await _preferences.setDouble('hud_position_x', x);
        await _preferences.setDouble('hud_position_y', y);
      } catch (_) {
        if (mounted) {
          setState(
            () => _settingsError = '无法保存设置，请检查程序目录权限及 hud_settings.json 格式。',
          );
        }
      }
    });
  }

  void _submitPosition() {
    final x = double.tryParse(_xInput.text);
    final y = double.tryParse(_yInput.text);
    if (x == null || y == null || !x.isFinite || !y.isFinite) {
      _syncPositionInputs();
      return;
    }
    _setPosition(x / 100, y / 100, save: true);
  }

  Widget _positionEditor() => Column(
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
          void move(Offset delta) => _setPosition(
            _positionX + delta.dx / (width - markerWidth),
            _positionY + delta.dy / (height - markerHeight),
          );
          return Container(
            key: const ValueKey('position-preview'),
            width: width,
            height: height,
            decoration: BoxDecoration(border: Border.all(color: hudMuted)),
            child: Stack(
              children: [
                Align(
                  alignment: Alignment(_positionX * 2 - 1, _positionY * 2 - 1),
                  child: GestureDetector(
                    key: const ValueKey('position-marker'),
                    onPanUpdate: (details) => move(details.delta),
                    onPanEnd: (_) => _savePosition(),
                    onPanCancel: _savePosition,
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
        _positionX,
        _xInput,
        (value) => _setPosition(value, _positionY),
      ),
      _positionControl(
        '垂直',
        _positionY,
        _yInput,
        (value) => _setPosition(_positionX, value),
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
            onChangeEnd: (_) => _savePosition(),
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
          onSubmitted: (_) => _submitPosition(),
          onEditingComplete: _submitPosition,
        ),
      ),
    ],
  );

  Future<void> _connect() async {
    final passphrase = _passphrase.text;
    if (passphrase.trim().isEmpty) return;
    FocusManager.instance.primaryFocus?.unfocus();
    await _connectWithPassphrase(passphrase);
  }

  Future<void> _loadPassphrase() async {
    final generation = _connectionGeneration;
    try {
      final saved = await _passphraseStore.read();
      if (!mounted ||
          generation != _connectionGeneration ||
          _passphraseEdited ||
          _passphrase.text.isNotEmpty ||
          _telemetry.status != TelemetryStatus.disconnected ||
          saved == null) {
        return;
      }
      _passphrase.text = saved;
      await _connectWithPassphrase(saved);
    } catch (_) {
      if (mounted && generation == _connectionGeneration) {
        setState(() => _passphraseError = '无法读取已保存的通行短语，请检查程序目录。');
      }
    }
  }

  Future<void> _connectWithPassphrase(String passphrase) async {
    _earnings = null;
    final generation = ++_connectionGeneration;
    _attemptedPassphrase = passphrase;
    try {
      await _telemetry.connect(passphrase);
    } catch (_) {
      if (mounted && generation == _connectionGeneration) {
        _attemptedPassphrase = null;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('连接失败，请检查遥测服务及通行短语。')));
      }
    }
  }

  Future<void> _disconnect() async {
    ++_connectionGeneration;
    _attemptedPassphrase = null;
    try {
      await _telemetry.disconnect();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('断开连接失败，请重试。')));
      }
    }
  }

  @override
  void dispose() {
    ++_connectionGeneration;
    _vitalsTimer?.cancel();
    _balanceTimer?.cancel();
    _overlayBalanceTimer?.cancel();
    _scriptResetTimer?.cancel();
    _scriptChangeTimer?.cancel();
    _sampleClock.stop();
    _invalidateCapture();
    _telemetry.removeListener(_onTelemetry);
    unawaited(_alerts.dispose());
    unawaited(_receipts.dispose());
    _passphrase.dispose();
    _xInput.dispose();
    _yInput.dispose();
    if (widget.telemetry == null) {
      // The service owns its stream and must release it on disposal.
      _telemetry.dispose();
    }
    unawaited(_disposeWindow());
    super.dispose();
  }

  Future<void> _disposeWindow() async {
    try {
      await _pendingWindow;
    } catch (_) {
      // Still attempt cleanup after an unsuccessful operation.
    }
    try {
      if (widget.window == null) {
        await _serializeWindow(() => _window.dispose());
      } else if (_windowReady) {
        await _serializeWindow(() => _window.setOverlay(false));
      }
    } catch (_) {
      // The window may not exist when running without a platform plugin.
    }
  }

  HudData? get _currentData {
    if (_telemetry.status != TelemetryStatus.connected) return null;
    final frame = _telemetry.frame;
    if (frame == null) return null;
    return HudData.fromFrame(frame);
  }

  @override
  Widget build(BuildContext context) {
    final data = _currentData;
    if (_overlay) {
      return Scaffold(
        backgroundColor: Colors.transparent,
        body: LayoutBuilder(
          builder: (context, constraints) => Align(
            alignment: Alignment(_positionX * 2 - 1, _positionY * 2 - 1),
            child: SizedBox(
              width: constraints.maxWidth.clamp(
                0,
                360 * _overlayScalePercent / 100,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: constraints.maxHeight),
                child: SingleChildScrollView(
                  child: FittedBox(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: 360,
                      child: data == null
                          ? const SizedBox.shrink()
                          : _overlayPanels(data),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }
    final status = _telemetry.status;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1100),
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
              children: [
                Wrap(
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
                                style: TextStyle(
                                  fontSize: 28,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '实时遥测 · 飞行状态与航行信息${_appVersion == null ? '' : ' · v$_appVersion'}',
                                style: const TextStyle(color: hudMuted),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (status == TelemetryStatus.connected)
                      FilledButton.tonalIcon(
                        onPressed: _windowReady && !_windowBusy
                            ? _requestToggle
                            : null,
                        icon: const Icon(Icons.open_in_full, size: 18),
                        label: const Text('进入 Overlay'),
                      ),
                  ],
                ),
                const SizedBox(height: 28),
                _Section(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.cell_tower,
                            color: hudCyan,
                            size: 20,
                          ),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Text(
                              '遥测连接',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 17,
                              ),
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
                            controller: _passphrase,
                            onChanged: (_) => _passphraseEdited = true,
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
                            onSubmitted: (_) => _connect(),
                          );
                          final actions = Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              FilledButton(
                                onPressed: status == TelemetryStatus.connecting
                                    ? null
                                    : _connect,
                                child: const Text('连接'),
                              ),
                              if (status != TelemetryStatus.disconnected &&
                                  status != TelemetryStatus.unauthenticated &&
                                  !(status == TelemetryStatus.error &&
                                      _attemptedPassphrase != null))
                                OutlinedButton(
                                  onPressed:
                                      status == TelemetryStatus.disconnected
                                      ? null
                                      : _disconnect,
                                  child: const Text('断开'),
                                ),
                            ],
                          );
                          return constraints.maxWidth < 500
                              ? Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    input,
                                    const SizedBox(height: 12),
                                    actions,
                                  ],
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
                      if (_telemetry.errorMessage != null &&
                          _telemetry.errorMessage!.trim().isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Text(
                          '连接说明：${_telemetry.errorMessage}',
                          style: const TextStyle(color: hudRed),
                        ),
                      ],
                      if (_passphraseError != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          _passphraseError!,
                          style: const TextStyle(color: hudRed),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                if (data != null && data.allowed)
                  HudPanel(data: data, feet: _feet, combat: _combat)
                else if (data != null && data.personal)
                  PersonalPanel(
                    hunger: _hunger.reading,
                    thirst: _thirst.reading,
                  )
                else
                  _Section(
                    child: Row(
                      children: [
                        const Icon(Icons.info_outline, color: hudMuted),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            data != null
                                ? '当前角色不支持显示飞行或个人状态。'
                                : status == TelemetryStatus.connected
                                ? '已连接，等待有效遥测数据。'
                                : '等待遥测连接，连接后显示飞行数据。',
                            style: const TextStyle(color: hudMuted),
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 16),
                _balancePanel(),
                if (_crimeRating case final int rating) ...[
                  const SizedBox(height: 16),
                  WantedStars(rating: rating),
                ],
                const SizedBox(height: 16),
                _Section(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.tune, color: hudCyan, size: 20),
                          SizedBox(width: 10),
                          Text(
                            '显示设置',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 17,
                            ),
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
                                selected: {_feet},
                                onSelectionChanged: (value) =>
                                    unawaited(_setFeet(value.first)),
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
                                value: _audioEnabled,
                                onChanged: _audioReady
                                    ? _setAudioEnabled
                                    : null,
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
                                value: _crimeOverride,
                                onChanged: _setCrimeOverride,
                                items: [
                                  const DropdownMenuItem(
                                    value: 0,
                                    child: Text('真实'),
                                  ),
                                  for (var level = 1; level <= 5; level++)
                                    DropdownMenuItem(
                                      value: level,
                                      child: Text('$level 级'),
                                    ),
                                ],
                              ),
                            ],
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text('切换快捷键'),
                              const SizedBox(width: 14),
                              DropdownButton<int>(
                                key: const ValueKey('overlay-hotkey'),
                                value: _hotkey,
                                onChanged: _windowReady && !_windowBusy
                                    ? _requestHotkey
                                    : null,
                                items: [
                                  for (var i = 1; i <= 12; i++)
                                    DropdownMenuItem(
                                      value: 0x6F + i,
                                      enabled:
                                          0x6F + i != _combatHotkey &&
                                          0x6F + i != _scriptHotkey,
                                      child: Text('F$i'),
                                    ),
                                ],
                              ),
                            ],
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text('战斗模式快捷键'),
                              const SizedBox(width: 14),
                              DropdownButton<int>(
                                key: const ValueKey('combat-hotkey'),
                                value: _combatHotkey,
                                onChanged: _windowReady && !_windowBusy
                                    ? _requestCombatHotkey
                                    : null,
                                items: [
                                  for (var i = 1; i <= 12; i++)
                                    DropdownMenuItem(
                                      value: 0x6F + i,
                                      enabled:
                                          0x6F + i != _hotkey &&
                                          0x6F + i != _scriptHotkey,
                                      child: Text('F$i'),
                                    ),
                                ],
                              ),
                            ],
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text('惊喜?'),
                              const SizedBox(width: 14),
                              DropdownButton<int>(
                                key: const ValueKey('script-hotkey'),
                                value: _scriptHotkey,
                                onChanged: _windowReady && !_windowBusy
                                    ? _requestScriptHotkey
                                    : null,
                                items: [
                                  for (var i = 1; i <= 12; i++)
                                    DropdownMenuItem(
                                      value: 0x6F + i,
                                      enabled:
                                          0x6F + i != _hotkey &&
                                          0x6F + i != _combatHotkey,
                                      child: Text('F$i'),
                                    ),
                                ],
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
                                value: _combat,
                                onChanged: (_) => _toggleCombat(),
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
                                value: _overlayScalePercent,
                                onChanged: _setOverlayScale,
                                items: [
                                  for (
                                    var scale = 50;
                                    scale <= 200;
                                    scale += 10
                                  )
                                    DropdownMenuItem(
                                      value: scale,
                                      child: Text('$scale%'),
                                    ),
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
                                value: _audioVolume,
                                onChanged: _audioReady ? _setAudioVolume : null,
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 42,
                            child: Text('${(_audioVolume * 100).round()}%'),
                          ),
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
                                  value: _audioChannels[key]!,
                                  onChanged: _audioReady
                                      ? (value) => _setAudioChannel(key, value)
                                      : null,
                                ),
                              ],
                            ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      _positionEditor(),
                      const SizedBox(height: 10),
                      const Text(
                        '快捷键会同时传递给游戏，也可能触发游戏内绑定；Overlay 在部分游戏或权限环境下可能不可用。',
                        style: TextStyle(
                          color: hudMuted,
                          fontSize: 12,
                          height: 1.5,
                        ),
                      ),
                      if (_settingsError != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          _settingsError!,
                          style: const TextStyle(color: hudRed),
                        ),
                      ],
                      if (_windowError != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          _windowError!,
                          style: const TextStyle(color: hudRed),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.child});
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
