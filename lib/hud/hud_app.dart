import 'dart:async';

import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../platform/portable_preferences.dart';
import '../platform/window_controller.dart';
import '../telemetry/passphrase_store.dart';
import '../telemetry/telemetry_service.dart';
import 'audio/alert_audio.dart';
import 'audio/receipt_audio.dart';
import 'mining/mining_endpoints.dart';
import 'mining/overlay_mining_state.dart';
import 'mining/wiki_mining_api.dart';
import 'overlay/hud_overlay_renderer.dart';
import 'state/hud_balance_state.dart';
import 'state/hud_data.dart';
import 'state/stopping_tracker.dart';
import 'state/vitals_tracker.dart';
import 'widgets/hud_panel.dart';
import 'widgets/hud_settings_card.dart';
import 'widgets/hud_theme.dart';
import 'widgets/hud_window_components.dart';
import 'widgets/mining_endpoint_dialog.dart';
import 'widgets/mining_panel.dart';
import 'widgets/overlay_mining_panel.dart';
import 'widgets/personal_panel.dart';
import 'widgets/vehicle_warning_strip.dart';
import 'widgets/wanted_stars.dart';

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
  WikiMiningApi? _miningApi;
  final _overlayMining = OverlayMiningState();
  WikiMiningApi get _activeMiningApi =>
      _miningApi ??= WikiMiningApi(endpoints: _miningEndpoints);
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
  bool _pressureKpa = false;
  bool _pressureUnitEdited = false;
  bool _miningEnabled = false;
  bool _miningSettingEdited = false;
  Future<void> _miningSettingSave = Future.value();
  MiningEndpoints _miningEndpoints = MiningEndpoints.defaults;
  bool _miningEndpointsEdited = false;
  Future<void> _pressureUnitSave = Future.value();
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
  int _panelHotkey = 0x77; // Windows VK_F8.
  int _miningHotkey = 0x78; // Windows VK_F9.
  bool _scriptEnabled = true;
  bool _scriptSettingEdited = false;
  Future<void> _scriptSettingSave = Future.value();
  bool? _showPersonalOverride;
  bool _combat = false;
  String? _windowError;
  String? _settingsError;
  String? _appVersion;
  Future<void>? _pendingWindow;
  Future<void> _windowOperations = Future.value();
  late final HudOverlayRenderer _overlayRenderer;
  ({int role, ActorLocomotion locomotion, String? seat})? _lastActorContext;
  final _hunger = VitalsTracker();
  final _thirst = VitalsTracker();
  final _sampleClock = Stopwatch()..start();
  final _stoppingTracker = StoppingTracker();
  Timer? _stoppingExpiry;
  Timer? _vitalsTimer;
  late final HudBalanceState _balanceState;
  int? _lastCrimeRating;
  bool _hadVehicleWarnings = false;
  int _crimeOverride = 0; // 0 means actual telemetry.
  bool _crimeOverrideEdited = false;
  Future<void> _crimeOverrideSave = Future.value();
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
    _overlayRenderer = HudOverlayRenderer(
      window: _window,
      serializeWindow: _serializeWindow,
      context: () => context,
      isActive: () => mounted && _overlay,
      content: _overlayContent,
      position: () => Offset(_positionX, _positionY),
      scale: () => _overlayScalePercent / 100,
      onError: (message) {
        if (mounted) setState(() => _windowError = message);
      },
    );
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
    _balanceState = HudBalanceState(
      announce: _receipts.announce,
      onChanged: () {
        if (mounted) setState(() {});
      },
      onOverlayChanged: _refreshOverlay,
      invalidateOverlay: () {
        if (_overlay) _overlayRenderer.invalidate();
      },
    );
    _lastActorContext = _actorContext;
    _overlayMining.addListener(_onOverlayMiningUpdated);
    _hadVehicleWarnings = _currentData?.vehicleWarnings.isNotEmpty == true;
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
    if (_overlay && _overlayMining.method != null) {
      _overlayMining.update(data?.location, () => _activeMiningApi);
    }
    final hasVehicleWarnings = data?.vehicleWarnings.isNotEmpty == true;
    final hadBalanceChange = _balanceState.change != null;
    _updateAlerts();
    if (_deathAudioEnabled &&
        _telemetry.status == TelemetryStatus.connected &&
        _telemetry.frame?.actorDied == true) {
      _alerts.playDeath();
    }
    _updatePersonalTelemetry();
    final crime = _crimeRating;
    if (_overlay && _lastCrimeRating != crime) {
      _overlayRenderer.invalidate();
      _overlayRenderer.clear();
    }
    _lastCrimeRating = crime;
    final actorContext = _actorContext;
    final actorContextChanged =
        actorContext != _lastActorContext ||
        _telemetry.frame?.actorChangedSeat == true;
    final hadStoppingEstimate = _stoppingTracker.estimate != null;
    _sampleStopping(reset: actorContextChanged);
    if (actorContextChanged || actorContext == null) {
      _showPersonalOverride = null;
    }
    if (_overlay &&
        (actorContextChanged ||
            (_hadVehicleWarnings && !hasVehicleWarnings) ||
            (hadStoppingEstimate && _stoppingTracker.estimate == null) ||
            (hadBalanceChange && _balanceState.change == null))) {
      _overlayRenderer.invalidate();
      _overlayRenderer.clear();
    }
    _lastActorContext = actorContext;
    _hadVehicleWarnings = hasVehicleWarnings;
    setState(() {});
    if (_overlay && _hasOverlayContent(data)) _overlayRenderer.requestCapture();
  }

  void _sampleStopping({required bool reset}) {
    final frame = _telemetry.frame;
    _stoppingExpiry?.cancel();
    if (reset) _stoppingTracker.reset();
    if (_telemetry.status != TelemetryStatus.connected ||
        frame == null ||
        !frame.actorStatePresent ||
        frame.actorDied ||
        frame.atMainMenu ||
        frame.role != 1 ||
        frame.locomotion == ActorLocomotion.onFoot ||
        frame.locomotion == ActorLocomotion.eva ||
        frame.quantumTraveling) {
      _stoppingTracker.reset();
      return;
    }
    _stoppingTracker.sample(_sampleClock.elapsed, frame.speedMetersPerSecond);
    if (_stoppingTracker.estimate != null) {
      _stoppingExpiry = Timer(StoppingTracker.maxSampleGap, () {
        if (!mounted) return;
        setState(_stoppingTracker.reset);
        _refreshOverlay();
      });
    }
  }

  ({int role, ActorLocomotion locomotion, String? seat})? get _actorContext {
    if (_telemetry.status != TelemetryStatus.connected) return null;
    final frame = _telemetry.frame;
    if (frame == null || !frame.actorStatePresent || frame.atMainMenu) {
      return null;
    }
    return (
      role: frame.role,
      locomotion: frame.locomotion,
      seat: frame.seatName,
    );
  }

  int? get _crimeRating {
    if (_crimeOverride != 0) return _crimeOverride;
    return _currentData?.crimeStat?.clamp(0, 5);
  }

  bool _hasOverlayContent(HudData? data) =>
      data != null &&
      ((_crimeRating ?? 0) > 0 ||
          _overlayMining.method != null ||
          _showFlight(data) ||
          _showPersonal(data) ||
          data.vehicleWarnings.isNotEmpty ||
          _balanceState.change != null);

  bool _showPersonal(HudData data) =>
      data.actorStatePresent && (_showPersonalOverride ?? data.personal);

  bool _showFlight(HudData data) => _showPersonalOverride == null
      ? data.allowed
      : data.actorStatePresent && !_showPersonalOverride!;

  void _togglePanel() {
    final data = _currentData;
    if (!mounted || data == null || _actorContext == null) return;
    if (_overlayMining.method != null) {
      setState(_overlayMining.clear);
    } else {
      setState(() => _showPersonalOverride = !_showPersonal(data));
    }
    _refreshOverlay();
  }

  void _cycleOverlayMining() {
    final data = _currentData;
    if (!mounted || !_overlay || _windowBusy || data == null) return;
    setState(() {
      _overlayMining.cycle();
      _overlayMining.update(data.location, () => _activeMiningApi);
    });
    _refreshOverlay();
  }

  void _onOverlayMiningUpdated() {
    if (!mounted || !_overlay) return;
    setState(() {});
    _overlayRenderer.requestCapture();
  }

  void _refreshOverlay() {
    if (!_overlay) return;
    _overlayRenderer.invalidate();
    _overlayRenderer.clear();
    if (_hasOverlayContent(_currentData)) _overlayRenderer.requestCapture();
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
        !_scriptEnabled ||
        _telemetry.status != TelemetryStatus.connected ||
        _telemetry.frame?.actorStatePresent != true) {
      return;
    }
    _balanceState.triggerDemo();
  }

  void _setScriptEnabled(bool enabled) {
    setState(() {
      _scriptSettingEdited = true;
      _scriptEnabled = enabled;
      if (!enabled) _balanceState.cancelDemo();
    });
    if (!enabled) {
      _receipts.clearPendingDemos();
      _refreshOverlay();
    }
    _scriptSettingSave = _scriptSettingSave.then((_) async {
      try {
        await _preferences.setBool('script_enabled', enabled);
      } catch (_) {
        if (mounted) {
          setState(
            () => _settingsError = '无法保存设置，请检查程序目录权限及 hud_settings.json 格式。',
          );
        }
      }
    });
  }

  void _updatePersonalTelemetry() {
    final frame = _telemetry.status == TelemetryStatus.connected
        ? _telemetry.frame
        : null;
    if (_telemetry.status == TelemetryStatus.disconnected ||
        frame?.atMainMenu == true) {
      _balanceState.resetSession();
    }
    if (frame == null || frame.atMainMenu || !frame.actorStatePresent) {
      _receipts.setEnabled(false);
      _receipts.clearPending();
      _vitalsTimer?.cancel();
      _vitalsTimer = null;
      _hunger.reset();
      _thirst.reset();
      _balanceState.update(null, _sampleClock.elapsed);
      return;
    }
    if (_vitalsTimer == null) {
      _sampleVitals();
      _vitalsTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        _sampleVitals();
        setState(() {});
        final data = _currentData;
        if (_overlay && data != null && _showPersonal(data)) {
          _overlayRenderer.requestCapture();
        }
      });
    }
    if (frame.uecBalance == null) {
      _receipts.setEnabled(false);
      _receipts.clearPending();
    }
    _balanceState.update(frame.uecBalance, _sampleClock.elapsed);
  }

  void _sampleVitals() {
    final frame = _telemetry.frame;
    final elapsed = _sampleClock.elapsed;
    _hunger.sample(frame?.hunger?.current, frame?.hunger?.max, elapsed);
    _thirst.sample(frame?.thirst?.current, frame?.thirst?.max, elapsed);
  }

  Widget _balancePanel({bool overlay = false}) {
    return BalancePanel(
      balance: _balanceState.displayBalance,
      change: _balanceState.change,
      net: _balanceState.net,
      perHour: _balanceState.lastHour,
      overlay: overlay,
    );
  }

  Widget _overlayPanels(HudData data) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_overlayMining.method case final method?)
        OverlayMiningPanel(
          method: method,
          location: data.location?.displayHierarchy.join(' / ') ?? '',
          minerals: _overlayMining.minerals,
          status: _overlayMining.status,
        )
      else ...[
        if (_showFlight(data))
          HudPanel(
            data: data,
            feet: _feet,
            overlay: true,
            combat: _combat,
            showForAnyRole: true,
            stoppingEstimate: _stoppingTracker.estimate,
          ),
        if (_showPersonal(data))
          PersonalPanel(
            hunger: _hunger.reading,
            thirst: _thirst.reading,
            environment: data.personalEnvironment,
            pressureKpa: _pressureKpa,
            overlay: true,
          ),
      ],
    ],
  );

  OverlayContent? _overlayContent() {
    final data = _currentData;
    if (data == null || !_hasOverlayContent(data)) return null;
    final warnings = data.vehicleWarnings;
    return (
      panels: () {
        final showPanels =
            _overlayMining.method != null ||
            _showFlight(data) ||
            (_showPersonal(data) &&
                PersonalPanel.hasOverlayContent(
                  _hunger.reading,
                  _thirst.reading,
                  environment: data.personalEnvironment,
                ));
        return showPanels ? _overlayPanels(data) : null;
      },
      balance: () =>
          _balanceState.change == null ? null : _balancePanel(overlay: true),
      warnings: () =>
          warnings.isEmpty ? null : VehicleWarningStrip(warnings: warnings),
      crimeRating: _crimeRating ?? 0,
    );
  }

  Future<void> _initializeWindow() async {
    try {
      final feet = await _preferences.getBool('altitude_feet');
      final pressureKpa = await _preferences.getBool('pressure_kpa');
      final miningEnabled = await _preferences.getBool('mining_enabled');
      final miningEndpoints = MiningEndpoints.fromSettings(
        await _preferences.getStringList('mining_endpoints'),
      );
      final hotkey = await _preferences.getInt('hotkey');
      final combatHotkey = await _preferences.getInt('combat_hotkey');
      final scriptHotkey = await _preferences.getInt('script_hotkey');
      final panelHotkey = await _preferences.getInt('panel_hotkey');
      final miningHotkey = await _preferences.getInt('mining_hotkey');
      final scriptEnabled = await _preferences.getBool('script_enabled');
      final x = await _preferences.getDouble('hud_position_x');
      final y = await _preferences.getDouble('hud_position_y');
      final scale = await _preferences.getInt('overlay_scale_percent');
      final crime = await _preferences.getInt('crime_override');
      if (!mounted) return;
      if (!_miningEndpointsEdited &&
          (_miningEndpoints.primary != miningEndpoints.primary ||
              _miningEndpoints.backup != miningEndpoints.backup)) {
        _closeMiningApi();
      }
      setState(() {
        _feet = feet ?? false;
        if (!_pressureUnitEdited) _pressureKpa = pressureKpa ?? false;
        if (!_miningSettingEdited) _miningEnabled = miningEnabled ?? false;
        if (!_miningEndpointsEdited) _miningEndpoints = miningEndpoints;
        if (!_scriptSettingEdited) _scriptEnabled = scriptEnabled ?? true;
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
        final taken = {_hotkey, _combatHotkey, _scriptHotkey};
        final desiredPanel = panelHotkey ?? 0x77;
        _panelHotkey =
            desiredPanel >= 0x70 &&
                desiredPanel <= 0x7b &&
                !taken.contains(desiredPanel)
            ? desiredPanel
            : [
                0x77,
                for (var key = 0x70; key <= 0x7b; key++) key,
              ].firstWhere((key) => !taken.contains(key));
        taken.add(_panelHotkey);
        final desiredMining = miningHotkey ?? 0x78;
        _miningHotkey =
            [
              desiredMining,
              0x78,
              for (var key = 0x70; key <= 0x7b; key++) key,
            ].firstWhere(
              (key) => key >= 0x70 && key <= 0x7b && !taken.contains(key),
            );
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
          onPanelToggle: _togglePanel,
          onMiningToggle: _cycleOverlayMining,
        ),
      );
      if (!mounted) return;
      await _serializeWindow(
        () => _window.setHotkeys(
          _hotkey,
          _combatHotkey,
          scriptKey: _scriptHotkey,
          panelKey: _panelHotkey,
          miningKey: _miningHotkey,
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
      _overlayRenderer.invalidate();
      _overlayRenderer.clear();
      if (_hasOverlayContent(_currentData)) _overlayRenderer.requestCapture();
    }
  }

  Future<void> _toggleOverlay() async {
    if (_windowBusy || !_windowReady) return;
    final enabling = !_overlay;
    if (!enabling) {
      _overlayRenderer.invalidate();
      _overlayRenderer.clear();
    }
    setState(() {
      _windowBusy = true;
      _windowError = null;
    });
    try {
      // The native controller hides the Flutter host when entering Overlay.
      if (enabling && widget.window == null && _deathAudioEnabled) {
        await _alerts.prepareDeath();
        if (!mounted || _telemetry.status != TelemetryStatus.connected) return;
      }
      await _serializeWindow(() => _window.setOverlay(enabling));
      if (enabling &&
          (!mounted || _telemetry.status != TelemetryStatus.connected)) {
        await _serializeWindow(() => _window.setOverlay(false));
        return;
      }
      if (mounted) {
        _overlayMining.clear();
        _closeMiningApi();
        setState(() => _overlay = enabling);
        if (enabling) {
          _overlayRenderer.clear();
          _overlayRenderer.requestCapture();
        }
      }
    } catch (_) {
      if (mounted) setState(() => _windowError = '切换窗口模式失败，请检查平台支持及权限。');
      if (mounted && _overlay) _overlayRenderer.requestCapture();
    } finally {
      if (mounted) setState(() => _windowBusy = false);
    }
  }

  void _requestHotkey(int? value) => _requestKey('hotkey', value);

  void _requestCombatHotkey(int? value) => _requestKey('combat_hotkey', value);

  void _requestScriptHotkey(int? value) => _requestKey('script_hotkey', value);

  void _requestPanelHotkey(int? value) => _requestKey('panel_hotkey', value);

  void _requestMiningHotkey(int? value) => _requestKey('mining_hotkey', value);

  void _requestKey(String setting, int? value) {
    if (value == null || !mounted || _windowBusy || !_windowReady) return;
    if ({
      _hotkey,
      _combatHotkey,
      _scriptHotkey,
      _panelHotkey,
      _miningHotkey,
    }.contains(value)) {
      return;
    }
    _pendingWindow = _changeKey(setting, value);
  }

  Future<void> _changeKey(String setting, int value) async {
    final overlayKey = setting == 'hotkey' ? value : _hotkey;
    final combatKey = setting == 'combat_hotkey' ? value : _combatHotkey;
    final scriptKey = setting == 'script_hotkey' ? value : _scriptHotkey;
    final panelKey = setting == 'panel_hotkey' ? value : _panelHotkey;
    final miningKey = setting == 'mining_hotkey' ? value : _miningHotkey;
    setState(() {
      _windowBusy = true;
      _windowError = null;
    });
    try {
      await _serializeWindow(
        () => _window.setHotkeys(
          overlayKey,
          combatKey,
          scriptKey: scriptKey,
          panelKey: panelKey,
          miningKey: miningKey,
        ),
      );
      if (mounted) {
        setState(() {
          _hotkey = overlayKey;
          _combatHotkey = combatKey;
          _scriptHotkey = scriptKey;
          _panelHotkey = panelKey;
          _miningHotkey = miningKey;
        });
        unawaited(_saveInt(setting, value));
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
    if (_overlay) _overlayRenderer.requestCapture();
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

  void _setPressureKpa(bool value) {
    setState(() {
      _pressureUnitEdited = true;
      _pressureKpa = value;
    });
    if (_overlay) _overlayRenderer.requestCapture();
    _pressureUnitSave = _pressureUnitSave.then((_) async {
      try {
        await _preferences.setBool('pressure_kpa', value);
      } catch (_) {
        if (mounted) {
          setState(
            () => _settingsError = '无法保存设置，请检查程序目录权限及 hud_settings.json 格式。',
          );
        }
      }
    });
  }

  void _closeMiningApi() {
    _miningApi?.close();
    _miningApi = null;
  }

  void _setMiningEnabled(bool value) {
    if (!value) _closeMiningApi();
    setState(() {
      _miningSettingEdited = true;
      _miningEnabled = value;
    });
    _miningSettingSave = _miningSettingSave.then((_) async {
      try {
        await _preferences.setBool('mining_enabled', value);
      } catch (_) {
        if (mounted) {
          setState(
            () => _settingsError = '无法保存设置，请检查程序目录权限及 hud_settings.json 格式。',
          );
        }
      }
    });
  }

  Future<void> _editMiningEndpoints() async {
    final endpoints = await showDialog<MiningEndpoints>(
      context: context,
      builder: (_) => MiningEndpointDialog(endpoints: _miningEndpoints),
    );
    if (!mounted || endpoints == null) return;
    if (endpoints.primary != _miningEndpoints.primary ||
        endpoints.backup != _miningEndpoints.backup) {
      _closeMiningApi();
    }
    setState(() {
      _miningEndpointsEdited = true;
      _miningEndpoints = endpoints;
    });
    _miningSettingSave = _miningSettingSave.then((_) async {
      try {
        await _preferences.setStringList(
          'mining_endpoints',
          endpoints.toSettings(),
        );
      } catch (_) {
        if (mounted) {
          setState(
            () => _settingsError = '无法保存设置，请检查程序目录权限及 hud_settings.json 格式。',
          );
        }
      }
    });
  }

  void _setOverlayScale(int? value) {
    if (value == null || value < 50 || value > 200 || value % 10 != 0) return;
    setState(() {
      _overlayScaleEdited = true;
      _overlayScalePercent = value;
    });
    if (_overlay) {
      _overlayRenderer.invalidate();
      _overlayRenderer.requestCapture();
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
    if (_overlay) _overlayRenderer.requestCapture();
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
    _balanceState.resetSession();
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
    _overlayMining.dispose();
    _closeMiningApi();
    _stoppingExpiry?.cancel();
    ++_connectionGeneration;
    _vitalsTimer?.cancel();
    _balanceState.dispose();
    _sampleClock.stop();
    _overlayRenderer.invalidate();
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
      final warnings = data?.vehicleWarnings;
      return Scaffold(
        backgroundColor: Colors.transparent,
        body: Stack(
          fit: StackFit.expand,
          children: [
            LayoutBuilder(
              builder: (context, constraints) => Align(
                alignment: Alignment(_positionX * 2 - 1, _positionY * 2 - 1),
                child: SizedBox(
                  width: constraints.maxWidth.clamp(
                    0,
                    360 * _overlayScalePercent / 100,
                  ),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: constraints.maxHeight,
                    ),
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
            if (warnings != null && warnings.isNotEmpty)
              Align(
                alignment: const Alignment(0, overlayWarningsY * 2 - 1),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: overlayWarningsWidth,
                  ),
                  child: VehicleWarningStrip(warnings: warnings),
                ),
              ),
            if (data != null && _balanceState.change != null)
              Align(
                alignment: const Alignment(
                  overlayBalanceX * 2 - 1,
                  overlayBalanceY * 2 - 1,
                ),
                child: SizedBox(
                  width: overlayBalanceWidth * overlayBalanceScale,
                  child: FittedBox(
                    child: SizedBox(
                      width: overlayBalanceWidth,
                      child: _balancePanel(overlay: true),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    }
    final status = _telemetry.status;
    final miningLocation = _miningEnabled && status == TelemetryStatus.connected
        ? _telemetry.frame?.location
        : null;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1100),
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
              children: [
                HudWindowHeader(
                  appVersion: _appVersion,
                  connected: status == TelemetryStatus.connected,
                  onEnterOverlay: _windowReady && !_windowBusy
                      ? _requestToggle
                      : null,
                ),
                const SizedBox(height: 28),
                TelemetryConnectionCard(
                  status: status,
                  passphrase: _passphrase,
                  onPassphraseChanged: (_) => _passphraseEdited = true,
                  onConnect: _connect,
                  onDisconnect:
                      status != TelemetryStatus.disconnected &&
                          status != TelemetryStatus.unauthenticated &&
                          !(status == TelemetryStatus.error &&
                              _attemptedPassphrase != null)
                      ? _disconnect
                      : null,
                  connectionError: _telemetry.errorMessage,
                  passphraseError: _passphraseError,
                ),
                const SizedBox(height: 16),
                if (data != null && _showFlight(data))
                  HudPanel(
                    data: data,
                    feet: _feet,
                    combat: _combat,
                    showForAnyRole: true,
                    stoppingEstimate: _stoppingTracker.estimate,
                  )
                else if (data != null && _showPersonal(data))
                  PersonalPanel(
                    hunger: _hunger.reading,
                    thirst: _thirst.reading,
                    environment: data.personalEnvironment,
                    pressureKpa: _pressureKpa,
                  )
                else
                  HudWindowSection(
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
                if (miningLocation != null &&
                    WikiMiningApi.hasLocalLocation(miningLocation)) ...[
                  const SizedBox(height: 16),
                  MiningPanel(location: miningLocation, api: _activeMiningApi),
                ],
                const SizedBox(height: 16),
                HudSettingsCard(
                  feet: _feet,
                  onFeetChanged: _setFeet,
                  pressureKpa: _pressureKpa,
                  onPressureKpaChanged: _setPressureKpa,
                  miningEnabled: _miningEnabled,
                  onEditMiningEndpoints: _editMiningEndpoints,
                  onMiningEnabled: _setMiningEnabled,
                  audioEnabled: _audioEnabled,
                  audioReady: _audioReady,
                  onAudioEnabled: _setAudioEnabled,
                  audioVolume: _audioVolume,
                  onAudioVolume: _setAudioVolume,
                  audioChannels: _audioChannels,
                  onAudioChannel: _setAudioChannel,
                  crimeOverride: _crimeOverride,
                  onCrimeOverride: _setCrimeOverride,
                  windowControlsEnabled: _windowReady && !_windowBusy,
                  hotkey: _hotkey,
                  combatHotkey: _combatHotkey,
                  scriptHotkey: _scriptHotkey,
                  panelHotkey: _panelHotkey,
                  miningHotkey: _miningHotkey,
                  scriptEnabled: _scriptEnabled,
                  onScriptEnabled: _setScriptEnabled,
                  onHotkey: _requestHotkey,
                  onCombatHotkey: _requestCombatHotkey,
                  onScriptHotkey: _requestScriptHotkey,
                  onPanelHotkey: _requestPanelHotkey,
                  onMiningHotkey: _requestMiningHotkey,
                  combat: _combat,
                  onCombatChanged: (_) => _toggleCombat(),
                  overlayScalePercent: _overlayScalePercent,
                  onOverlayScale: _setOverlayScale,
                  positionEditor: HudPositionEditor(
                    positionX: _positionX,
                    positionY: _positionY,
                    xInput: _xInput,
                    yInput: _yInput,
                    onMove: _setPosition,
                    onSave: _savePosition,
                    onSubmit: _submitPosition,
                  ),
                  settingsError: _settingsError,
                  windowError: _windowError,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
