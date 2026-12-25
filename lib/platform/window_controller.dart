import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Game monitor bounds in physical pixels, relative to the virtual desktop.
/// If the game is absent, the monitor containing the settings window is used.
typedef OverlayLayer = ({
  Uint8List pixels,
  int width,
  int height,
  double x,
  double y,
});

class HudDisplayInfo {
  const HudDisplayInfo({
    required this.left,
    required this.top,
    required this.width,
    required this.height,
    required this.dpi,
    required this.gameFound,
  });

  final int left, top, width, height, dpi;
  final bool gameFound;
  double get devicePixelRatio => dpi / 96.0;
}

/// Native Windows overlay and pass-through global function-key listener.
///
/// The separate overlay does not display the Flutter window. The caller must
/// submit HUD-only transparent pixels with [presentFrame] and update them
/// whenever the content changes. No colour key or game injection is used.
/// The callback only requests a toggle: the caller controls [setOverlay] and
/// must handle its errors. There may be only one initialized controller.
class HudWindowController {
  HudWindowController({this.onStatus, this.onError});

  static const MethodChannel _channel = MethodChannel('sc_better_hud/window');
  static HudWindowController? _owner;

  /// `visible`, `game_not_focused`, or `game_not_found` while in overlay mode.
  final void Function(String status)? onStatus;

  /// Reports errors from background window tracking; if absent, Flutter's
  /// error handler receives them instead. Method failures throw normally.
  final void Function(PlatformException error)? onError;

  void Function()? _onToggle;
  void Function()? _onCombatToggle;
  void Function()? _onScriptTrigger;
  void Function()? _onPanelToggle;
  void Function()? _onMiningToggle;
  bool _initialized = false;
  bool _busy = false;

  /// Listen globally without consuming keys. The script key defaults to F7
  /// and invokes [onScriptTrigger] on key-down edges.
  /// Reinitializing replaces all callbacks; omitting one clears it.
  Future<void> initialize({
    void Function()? onToggle,
    void Function()? onCombatToggle,
    void Function()? onScriptTrigger,
    void Function()? onPanelToggle,
    void Function()? onMiningToggle,
  }) async {
    if (_busy) throw StateError('A window controller operation is in progress');
    if (_initialized) {
      _onToggle = onToggle;
      _onCombatToggle = onCombatToggle;
      _onScriptTrigger = onScriptTrigger;
      _onPanelToggle = onPanelToggle;
      _onMiningToggle = onMiningToggle;
      return;
    }
    if (_owner != null && _owner != this) {
      throw StateError('Another HudWindowController is already initialized');
    }
    _busy = true;
    _owner = this;
    _onToggle = onToggle;
    _onCombatToggle = onCombatToggle;
    _onScriptTrigger = onScriptTrigger;
    _onPanelToggle = onPanelToggle;
    _onMiningToggle = onMiningToggle;
    _channel.setMethodCallHandler(_handleEvent);
    try {
      await _channel.invokeMethod<void>('initialize');
      _initialized = true;
    } catch (_) {
      _channel.setMethodCallHandler(null);
      _owner = null;
      _onToggle = null;
      _onCombatToggle = null;
      _onScriptTrigger = null;
      _onPanelToggle = null;
      _onMiningToggle = null;
      rethrow;
    } finally {
      _busy = false;
    }
  }

  /// Switch window modes; must be initialized. A failed operation throws a
  /// [PlatformException] and native code attempts to restore the prior window.
  Future<void> setOverlay(bool enabled) => _invoke('setOverlay', enabled);

  /// Set a Windows virtual-key code, from 0x70 (F1) through 0x7b (F12).
  /// Changes only the overlay key. It must differ from the current combat and
  /// script keys. The key is passed on and is not persisted here.
  Future<void> setHotkey(int virtualKey) => _invoke('setHotkey', virtualKey);

  /// Atomically configure the distinct F1–F12 keys. The HUD supplies [panelKey]
  /// for its panel toggle. Older callers can omit it.
  Future<void> setHotkeys(
    int overlayKey,
    int combatKey, {
    int scriptKey = 0x76,
    int? panelKey,
    int? miningKey,
  }) => _invokeHotkeys(overlayKey, combatKey, scriptKey, panelKey, miningKey);

  Future<void> _invokeHotkeys(
    int overlayKey,
    int combatKey,
    int scriptKey,
    int? panelKey,
    int? miningKey,
  ) async {
    if (!_initialized || _busy) {
      throw StateError('Window controller is not initialized or is busy');
    }
    final keys = [overlayKey, combatKey, scriptKey, ?panelKey, ?miningKey];
    if (keys.any((key) => key < 0x70 || key > 0x7b) ||
        keys.toSet().length != keys.length) {
      throw PlatformException(
        code: 'invalid_hotkey',
        message: 'Keys must be distinct F1 through F12',
      );
    }
    await _invoke('setHotkeys', {
      'overlay': overlayKey,
      'combat': combatKey,
      'script': scriptKey,
      'panel': ?panelKey,
      'mining': ?miningKey,
    });
  }

  /// Target monitor geometry. Query again after display or game changes.
  Future<HudDisplayInfo> getDisplayInfo() async {
    if (!_initialized || _busy) {
      throw StateError('Window controller is not initialized or is busy');
    }
    _busy = true;
    try {
      final map = await _channel.invokeMapMethod<String, Object>(
        'getDisplayInfo',
      );
      if (map == null) throw StateError('Missing display information');
      return HudDisplayInfo(
        left: map['left'] as int,
        top: map['top'] as int,
        width: map['width'] as int,
        height: map['height'] as int,
        dpi: map['dpi'] as int,
        gameFound: map['gameFound'] as bool,
      );
    } finally {
      _busy = false;
    }
  }

  /// Submit a tightly packed, premultiplied RGBA8 HUD image in physical
  /// pixels (e.g. `ui.Image.toByteData(format: ui.ImageByteFormat.rawRgba)`).
  /// The remainder of the monitor is transparent. [x] and [y] specify the
  /// image's normalized position within the available space: (1, .5) is
  /// right-center, (0, 0) top-left, and (1, 1) bottom-right. Persist these
  /// coordinates in the settings UI, not in the native window.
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
    OverlayLayer? balance,
    OverlayLayer? warnings,
  }) {
    if (width <= 0 ||
        height <= 0 ||
        width > 4096 ||
        height > 4096 ||
        pixels.length != width * height * 4 ||
        !x.isFinite ||
        !y.isFinite ||
        x < 0 ||
        x > 1 ||
        y < 0 ||
        y > 1 ||
        starsRightInset < 0 ||
        starsTopInset < 0 ||
        starsRightInset > 16384 ||
        starsTopInset > 16384 ||
        (starsPixels == null
            ? starsWidth != 0 || starsHeight != 0
            : starsWidth <= 0 ||
                  starsHeight <= 0 ||
                  starsWidth > 4096 ||
                  starsHeight > 4096 ||
                  starsPixels.length != starsWidth * starsHeight * 4)) {
      throw ArgumentError('Invalid HUD frame or normalized position');
    }
    return _invoke('presentFrame', {
      'pixels': pixels,
      'width': width,
      'height': height,
      'x': x,
      'y': y,
      if (starsPixels != null) ...{
        'starsPixels': starsPixels,
        'starsWidth': starsWidth,
        'starsHeight': starsHeight,
        'starsRightInset': starsRightInset,
        'starsTopInset': starsTopInset,
      },
      if (balance != null) 'balance': _encodeLayer(balance),
      if (warnings != null) 'warnings': _encodeLayer(warnings),
    });
  }

  Map<String, Object> _encodeLayer(OverlayLayer layer) {
    if (layer.width <= 0 ||
        layer.height <= 0 ||
        layer.width > 4096 ||
        layer.height > 4096 ||
        layer.pixels.length != layer.width * layer.height * 4 ||
        !layer.x.isFinite ||
        !layer.y.isFinite ||
        layer.x < 0 ||
        layer.x > 1 ||
        layer.y < 0 ||
        layer.y > 1) {
      throw ArgumentError('Invalid overlay layer or normalized position');
    }
    return {
      'pixels': layer.pixels,
      'width': layer.width,
      'height': layer.height,
      'x': layer.x,
      'y': layer.y,
    };
  }

  Future<void> _invoke(String method, Object argument) async {
    if (!_initialized || _busy) {
      throw StateError('Window controller is not initialized or is busy');
    }
    _busy = true;
    try {
      await _channel.invokeMethod<void>(method, argument);
    } finally {
      _busy = false;
    }
  }

  /// Restore the window and release the hook. A failure throws, and the
  /// controller remains initialized so the caller can retry.
  Future<void> dispose() async {
    if (_busy) throw StateError('A window controller operation is in progress');
    if (!_initialized) return;
    _busy = true;
    try {
      await _channel.invokeMethod<void>('dispose');
      _initialized = false;
      _onToggle = null;
      _onCombatToggle = null;
      _onScriptTrigger = null;
      _onPanelToggle = null;
      _onMiningToggle = null;
      _channel.setMethodCallHandler(null);
      _owner = null;
    } finally {
      _busy = false;
    }
  }

  Future<void> _handleEvent(MethodCall call) async {
    switch (call.method) {
      case 'onToggle':
        _onToggle?.call();
      case 'onCombatToggle':
        _onCombatToggle?.call();
      case 'onScriptTrigger':
        _onScriptTrigger?.call();
      case 'onPanelToggle':
        _onPanelToggle?.call();
      case 'onMiningToggle':
        _onMiningToggle?.call();
      case 'onStatus':
        onStatus?.call(call.arguments as String);
      case 'onError':
        final error = PlatformException(
          code: 'overlay_tracking_failed',
          message: call.arguments as String,
        );
        if (onError case final handler?) {
          handler(error);
        } else {
          FlutterError.reportError(
            FlutterErrorDetails(
              exception: error,
              library: 'HUD window controller',
            ),
          );
        }
      default:
        throw MissingPluginException('Unknown HUD event: ${call.method}');
    }
  }
}
