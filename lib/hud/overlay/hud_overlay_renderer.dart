import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../platform/window_controller.dart';
import '../widgets/wanted_stars.dart';

/// Position within the screen space available after subtracting the panel size.
/// Increasing x moves right, increasing y moves down.
const overlayBalanceX = 0.50;
const overlayBalanceY = 0.20;
const overlayBalanceWidth = 360.0;
const overlayBalanceScale = 1.2;
const overlayWarningsY = 0.34;
const overlayWarningsWidth = 900.0;

typedef OverlayContent = ({
  Widget? Function() panels,
  Widget? Function() balance,
  Widget? Function() warnings,
  int crimeRating,
});

typedef _PanelImage = ({Uint8List pixels, int width, int height});

/// Coalesces HUD updates and paints frames for the native overlay window.
class HudOverlayRenderer {
  HudOverlayRenderer({
    required this._window,
    required this._serializeWindow,
    required this._context,
    required this._isActive,
    required this._content,
    required this._position,
    required this._scale,
    required this._onError,
  });

  final HudWindowController _window;
  final Future<T> Function<T>(Future<T> Function()) _serializeWindow;
  final BuildContext Function() _context;
  final bool Function() _isActive;
  final OverlayContent? Function() _content;
  final Offset Function() _position;
  final double Function() _scale;
  final ValueChanged<String> _onError;
  Timer? _captureTimer;
  bool _capturing = false;
  bool _captureDirty = false;
  int _captureGeneration = 0;
  int? _starsRating;
  double? _starsPixelRatio;
  Future<WantedStarsFrame?>? _starsFrame;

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

  void invalidate() {
    _captureGeneration++;
    _captureTimer?.cancel();
    _captureTimer = null;
    _captureDirty = false;
  }

  void clear() {
    unawaited(
      _serializeWindow(() {
        final position = _position();
        return _window.presentFrame(
          pixels: Uint8List(4),
          width: 1,
          height: 1,
          x: position.dx,
          y: position.dy,
        );
      }).catchError((Object _) {
        _onError('清除 Overlay 画面失败。');
      }),
    );
  }

  void requestCapture() {
    if (!_isActive()) return;
    _captureDirty = true;
    if (_capturing || _captureTimer != null) return;
    _captureTimer = Timer(const Duration(milliseconds: 100), () {
      _captureTimer = null;
      if (!_isActive() || !_captureDirty) return;
      _captureDirty = false;
      _capturing = true;
      unawaited(
        _captureFrame().whenComplete(() {
          _capturing = false;
          if (_isActive() && _captureDirty) requestCapture();
        }),
      );
    });
  }

  Future<void> _captureFrame() async {
    final generation = _captureGeneration;
    final content = _content();
    if (content == null) return;
    bool valid() => _isActive() && generation == _captureGeneration;
    try {
      final display = await _serializeWindow(() => _window.getDisplayInfo());
      if (!valid()) return;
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
      final stars = await _renderStars(content.crimeRating, starRatio);
      if (!valid()) return;
      final main = await _paint(content.panels(), display, 360, _scale());
      if (!valid()) return;
      final balance = await _paint(
        content.balance(),
        display,
        overlayBalanceWidth,
        overlayBalanceScale,
      );
      if (!valid()) return;
      final warnings = await _paint(
        content.warnings(),
        display,
        math.min(
          overlayWarningsWidth,
          display.width / display.devicePixelRatio,
        ),
        1,
      );
      await _serializeWindow(() async {
        if (!valid()) return;
        final position = _position();
        await _window.presentFrame(
          pixels: main?.pixels ?? Uint8List(4),
          width: main?.width ?? 1,
          height: main?.height ?? 1,
          x: position.dx,
          y: position.dy,
          starsPixels: stars?.pixels,
          starsWidth: stars?.width ?? 0,
          starsHeight: stars?.height ?? 0,
          starsRightInset: (wantedStarsRightInset * display.devicePixelRatio)
              .round(),
          starsTopInset: (wantedStarsTopInset * display.devicePixelRatio)
              .round(),
          balance: balance == null
              ? null
              : (
                  pixels: balance.pixels,
                  width: balance.width,
                  height: balance.height,
                  x: overlayBalanceX,
                  y: overlayBalanceY,
                ),
          warnings: warnings == null
              ? null
              : (
                  pixels: warnings.pixels,
                  width: warnings.width,
                  height: warnings.height,
                  x: overlayBalanceX,
                  y: overlayWarningsY,
                ),
        );
      });
    } catch (error, stack) {
      debugPrint('Overlay rendering failed: $error\n$stack');
      if (valid()) _onError('生成 Overlay 画面失败。');
    }
  }

  Future<_PanelImage?> _paint(
    Widget? panel,
    HudDisplayInfo display,
    double width,
    double scale,
  ) async {
    if (panel == null) return null;
    ui.Image? image;
    PipelineOwner? pipeline;
    BuildOwner? owner;
    RenderObjectToWidgetElement<RenderBox>? root;
    try {
      // Paint synchronously without relying on the hidden host receiving vsync.
      final context = _context();
      if (!context.mounted) return null;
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
              child: SizedBox(width: width, child: panel),
            ),
          ),
        ),
      );
      final boundary = RenderRepaintBoundary();
      pipeline = PipelineOwner();
      final renderView = RenderView(
        view: view,
        configuration: ViewConfiguration(
          logicalConstraints: BoxConstraints(maxWidth: width, maxHeight: 4096),
          physicalConstraints: BoxConstraints(maxWidth: width, maxHeight: 4096),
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
      if (size.isEmpty) return null;
      final ratio = math.min(
        display.devicePixelRatio * scale,
        math.min(
          math.min(display.width, 4096) / size.width,
          math.min(display.height, 4096) / size.height,
        ),
      );
      image = await boundary.toImage(pixelRatio: ratio);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (bytes == null) return null;
      final pixels = bytes.buffer.asUint8List(
        bytes.offsetInBytes,
        bytes.lengthInBytes,
      );
      return (pixels: pixels, width: image.width, height: image.height);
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
}
