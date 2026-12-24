import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../platform/window_controller.dart';
import '../widgets/wanted_stars.dart';

typedef OverlayContent = ({Widget? Function() panels, int crimeRating});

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
    ui.Image? image;
    RenderView? renderView;
    PipelineOwner? pipeline;
    BuildOwner? owner;
    RenderObjectToWidgetElement<RenderBox>? root;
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
      Future<void> present(Uint8List pixels, int width, int height) =>
          _serializeWindow(() async {
            if (!valid()) return;
            final position = _position();
            await _window.presentFrame(
              pixels: pixels,
              width: width,
              height: height,
              x: position.dx,
              y: position.dy,
              starsPixels: stars?.pixels,
              starsWidth: stars?.width ?? 0,
              starsHeight: stars?.height ?? 0,
              starsRightInset:
                  (wantedStarsRightInset * display.devicePixelRatio).round(),
              starsTopInset: (wantedStarsTopInset * display.devicePixelRatio)
                  .round(),
            );
          });
      final panels = content.panels();
      if (panels == null) {
        await present(Uint8List(4), 1, 1);
        return;
      }
      // Paint synchronously without relying on the hidden host receiving vsync.
      final context = _context();
      if (!context.mounted) return;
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
              child: SizedBox(width: 360, child: panels),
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
        display.devicePixelRatio * _scale(),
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
      if (valid()) _onError('生成 Overlay 画面失败。');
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
