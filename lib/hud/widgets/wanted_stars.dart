import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'hud_theme.dart';

/// Position is relative to the upper-right of the game monitor, in logical px.
const wantedStarsRightInset = 40.0;
const wantedStarsTopInset = 24.0;
const wantedStarSize = 32.0;
const wantedStarGap = 2.0;
const _horizontalPadding = 14.0;
const _verticalPadding = 10.0;
const wantedCardWidth =
    5 * wantedStarSize + 4 * wantedStarGap + 2 * _horizontalPadding;
const wantedCardHeight = wantedStarSize + 2 * _verticalPadding;

/// The normal window shows five hollow stars at level zero.
class WantedStars extends StatelessWidget {
  const WantedStars({super.key, required this.rating});
  final int? rating;

  @override
  Widget build(BuildContext context) {
    final count = rating?.clamp(0, 5);
    if (count == null) return const SizedBox.shrink();
    return Container(
      key: const ValueKey('wanted-card'),
      padding: const EdgeInsets.all(20),
      decoration: hudCardDecoration,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 8,
        children: [
          const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.local_police_outlined, color: hudCyan, size: 19),
              SizedBox(width: 9),
              Text(
                '通缉等级',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 17,
                ),
              ),
            ],
          ),
          Semantics(
            label: '$count 级',
            child: Row(
              key: const ValueKey('wanted-stars'),
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var index = 0; index < 5; index++)
                  SvgPicture.asset(
                    index < count
                        ? WantedStarsRenderer.filledAsset
                        : WantedStarsRenderer.hollowAsset,
                    key: ValueKey(
                      index < count
                          ? 'star-filled-$index'
                          : 'star-hollow-$index',
                    ),
                    width: 25,
                    height: 25,
                    excludeFromSemantics: true,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class WantedStarsFrame {
  const WantedStarsFrame(this.pixels, this.width, this.height);
  final Uint8List pixels;
  final int width;
  final int height;
}

/// Loads the provided artwork once and produces premultiplied RGBA frames.
class WantedStarsRenderer {
  WantedStarsRenderer(this._filled, this._hollow);

  static const filledAsset = 'asset/img/gta-wanted-star.svg';
  static const hollowAsset = 'asset/img/gta-wanted-star-hollow.svg';
  final PictureInfo _filled;
  final PictureInfo _hollow;

  static Future<WantedStarsRenderer> load() async {
    final filled = await vg.loadPicture(
      const SvgAssetLoader(filledAsset),
      null,
    );
    try {
      final hollow = await vg.loadPicture(
        const SvgAssetLoader(hollowAsset),
        null,
      );
      return WantedStarsRenderer(filled, hollow);
    } catch (_) {
      filled.picture.dispose();
      rethrow;
    }
  }

  Future<WantedStarsFrame?> render(int rating, double pixelRatio) async {
    if (rating <= 0) return null;
    if (!pixelRatio.isFinite || pixelRatio <= 0) {
      throw ArgumentError.value(pixelRatio, 'pixelRatio');
    }
    final filled = rating.clamp(0, 5);
    final width = (wantedCardWidth * pixelRatio).ceil();
    final height = (wantedCardHeight * pixelRatio).ceil();
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder)..scale(pixelRatio);
    final card = RRect.fromRectAndRadius(
      const Rect.fromLTWH(0, 0, wantedCardWidth, wantedCardHeight),
      hudCardRadius,
    );
    canvas.drawRRect(card, Paint()..color = hudCardColor);
    canvas.drawRRect(
      card.deflate(0.5),
      Paint()
        ..color = hudCardBorder
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
    canvas.translate(_horizontalPadding, _verticalPadding);
    for (var index = 0; index < 5; index++) {
      final star = index < filled ? _filled : _hollow;
      canvas.save();
      canvas.translate(index * (wantedStarSize + wantedStarGap), 0);
      canvas.scale(
        wantedStarSize / star.size.width,
        wantedStarSize / star.size.height,
      );
      canvas.drawPicture(star.picture);
      canvas.restore();
    }
    final picture = recorder.endRecording();
    ui.Image? image;
    try {
      image = await picture.toImage(width, height);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (bytes == null) throw StateError('Unable to render wanted stars');
      return WantedStarsFrame(
        bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
        width,
        height,
      );
    } finally {
      image?.dispose();
      picture.dispose();
    }
  }

  void dispose() {
    _filled.picture.dispose();
    _hollow.picture.dispose();
  }
}
