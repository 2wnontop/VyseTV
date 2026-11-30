import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'platform/platform_detector.dart' show PlatformDetector;

/// A box filled with [gradient]. On a TV it is painted from a picture of the gradient made once
/// ([BakedGradient]); elsewhere it is the BoxDecoration it always was.
///
/// A gradient is a little arithmetic for every pixel it covers, on every frame (a radial one
/// more, and the gradient is dithered too). A TV's graphics chip is a phone's from years back
/// behind a screen of two million pixels, and Flutter on Android draws the whole screen again
/// for every frame: upstream measured, on a Mali-G31 box, the two scrims over its spotlight at
/// about 20 ms of a 27 ms frame, where a stretched picture costs about what a flat fill does.
/// Home's hero has more than a screen of them.
class GradientBox extends StatelessWidget {
  const GradientBox({super.key, required this.gradient, this.shape = BoxShape.rectangle, this.child});
  final Gradient gradient;

  /// As BoxDecoration has it. A circle filled with a gradient that is clear at its edge (a soft
  /// glow) looks the same as its square, which is what the picture fills.
  final BoxShape shape;
  final Widget? child;

  @override
  Widget build(BuildContext context) => BakedGradient.on
      ? BakedGradient(gradient: gradient, child: child)
      : DecoratedBox(decoration: BoxDecoration(gradient: gradient, shape: shape), child: child);
}

/// [gradient] painted, behind [child], from a picture of itself ([GradientBox]).
///
/// A gradient along one side (a scrim) becomes a strip 1024 pixels long and one wide, drawn
/// stretched over the box: the same colours at every pixel, give or take one level, and the
/// same strip for a box of any size. Any other gradient (a round glow) becomes a picture of at
/// most 512 pixels on its longer side, in the box's shape, stretched with smoothing: a soft
/// glow loses nothing by it. Gradients that repeat, are turned, or have a focal point keep the
/// shader. (Measured against the shader at a TV's size: no pixel more than 2 levels of 255
/// apart, most of them none or one, which is the shader's own dithering.)
///
/// The pictures are made by the graphics chip in the frame that first needs them (no waiting:
/// the first frame already has them) and kept for the next boxes that want the same gradient.
class BakedGradient extends SingleChildRenderObjectWidget {
  const BakedGradient({super.key, required this.gradient, super.child});
  final Gradient gradient;

  /// Whether gradients are painted from pictures: on a TV.
  static bool get on => debugOn ?? PlatformDetector.isTV();

  /// Tests: stands in for [on].
  @visibleForTesting
  static bool? debugOn;

  /// Whether [image] is one of the pictures (the tests' cost meter counts those as gradients
  /// drawn from a picture, not as photos).
  @visibleForTesting
  static bool debugIsBaked(ui.Image image) => _Bakes.cache.values.any(image.isCloneOf);

  @override
  RenderBakedGradient createRenderObject(BuildContext context) =>
      RenderBakedGradient(gradient: gradient, textDirection: Directionality.maybeOf(context));

  @override
  void updateRenderObject(BuildContext context, RenderBakedGradient renderObject) => renderObject
    ..gradient = gradient
    ..textDirection = Directionality.maybeOf(context);
}

class RenderBakedGradient extends RenderProxyBox {
  RenderBakedGradient({required Gradient gradient, TextDirection? textDirection})
    : _gradient = gradient,
      _textDirection = textDirection;

  Gradient get gradient => _gradient;
  Gradient _gradient;
  set gradient(Gradient v) {
    if (v == _gradient) return;
    _gradient = v;
    markNeedsPaint();
  }

  TextDirection? get textDirection => _textDirection;
  TextDirection? _textDirection;
  set textDirection(TextDirection? v) {
    if (v == _textDirection) return;
    _textDirection = v;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final rect = offset & size;
    if (!rect.isEmpty) {
      final canvas = context.canvas;
      final picture = _Bakes.of(_gradient, size, _textDirection);
      if (picture == null) {
        canvas.drawRect(rect, Paint()..shader = _gradient.createShader(rect, textDirection: _textDirection));
      } else {
        final src = Rect.fromLTWH(0, 0, picture.width.toDouble(), picture.height.toDouble());
        canvas.drawImageRect(picture, src, rect, Paint()..filterQuality = FilterQuality.low);
      }
    }
    super.paint(context, offset);
  }
}

/// The pictures, the most recently used last. Strips are 4 KB; a glow's picture is at most
/// 1 MB, and only the few on screen are wanted at a time.
abstract final class _Bakes {
  static final cache = <_Key, ui.Image>{}; // (in the order used)
  static int _bytes = 0;
  static const _most = 48, _mostBytes = 4 << 20;
  static const _strip = 1024;
  static const _side = 512;

  static ui.Image? of(Gradient g, Size size, TextDirection? td) {
    final shape = _shape(g, size, td);
    if (shape == null) return null;
    final key = _Key(g, shape.width.round(), shape.height.round(), td);
    var image = cache.remove(key);
    if (image == null) {
      try {
        image = _make(g, key.width, key.height, td);
      } catch (_) {
        return null; // (the shader, then)
      }
      _bytes += key.bytes;
    }
    cache[key] = image;
    while (cache.length > 1 && (cache.length > _most || _bytes > _mostBytes)) {
      // (a picture already drawn stays alive in what drew it: only this handle goes)
      final oldest = cache.keys.first;
      cache.remove(oldest)!.dispose();
      _bytes -= oldest.bytes;
    }
    return image;
  }

  /// The picture's size, or null where the shader stays.
  static Size? _shape(Gradient g, Size box, TextDirection? td) {
    if (box.width < 1 || box.height < 1 || !box.isFinite) return null;
    if (g is LinearGradient) {
      if (g.tileMode != TileMode.clamp || g.transform != null) return null;
      final a = g.begin.resolve(td), b = g.end.resolve(td);
      if (a.y == b.y) return const Size(_strip * 1.0, 1); // across
      if (a.x == b.x) return const Size(1, _strip * 1.0); // up and down
    } else if (g is RadialGradient) {
      if (g.tileMode != TileMode.clamp || g.transform != null || g.focal != null) return null;
    } else {
      return null;
    }
    // (a glow, or a slanted gradient: the box's shape, smaller)
    final long = box.longestSide;
    final scale = long > _side ? _side / long : 1.0;
    return Size(
      (box.width * scale).roundToDouble().clamp(1, _side * 1.0),
      (box.height * scale).roundToDouble().clamp(1, _side * 1.0),
    );
  }

  static ui.Image _make(Gradient g, int w, int h, TextDirection? td) {
    final recorder = ui.PictureRecorder();
    final r = Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
    Canvas(recorder).drawRect(r, Paint()..shader = g.createShader(r, textDirection: td));
    final picture = recorder.endRecording();
    try {
      return picture.toImageSync(w, h);
    } finally {
      picture.dispose();
    }
  }
}

@immutable
class _Key {
  const _Key(this.gradient, this.width, this.height, this.textDirection);
  final Gradient gradient;
  final int width, height;
  final TextDirection? textDirection;

  int get bytes => width * height * 4;

  @override
  bool operator ==(Object other) =>
      other is _Key && other.gradient == gradient && other.width == width && other.height == height && other.textDirection == textDirection;

  @override
  int get hashCode => Object.hash(gradient, width, height, textDirection);
}
