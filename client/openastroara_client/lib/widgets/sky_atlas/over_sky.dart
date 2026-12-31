import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Marks what lies over the sky, in both looks. Linux draws the sky in a native
/// window above everything Flutter paints, so there the window is laid out
/// around every [OverSky] on screen: the sky hides none and takes no tap meant
/// for one. Elsewhere this does nothing.
class OverSky extends SingleChildRenderObjectWidget {
  const OverSky({super.key, this.slide, required Widget super.child});

  /// How far [child] has slid in. It counts once it is all there, so the sky
  /// moves once for it, not with every frame of the slide.
  final Animation<double>? slide;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderOverSky(slide);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderOverSky).slide = slide;
}

class _RenderOverSky extends RenderProxyBox {
  _RenderOverSky(this.slide);

  Animation<double>? slide;

  static final _onScreen = <_RenderOverSky>{};

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _onScreen.add(this);
  }

  @override
  void detach() {
    _onScreen.remove(this);
    super.detach();
  }
}

/// The largest part of [room] with nothing over the sky within [gap] of it;
/// null when what is left is too small to show a sky.
Rect? clearSky(Rect room, {double gap = 8, Size smallest = const Size(160, 120)}) {
  final clear = largestClear(room, [
    for (final box in _RenderOverSky._onScreen)
      if (box.hasSize &&
          !box.size.isEmpty &&
          (box.slide?.isCompleted ?? true))
        (box.localToGlobal(Offset.zero) & box.size).inflate(gap),
  ]);
  return clear.width < smallest.width || clear.height < smallest.height
      ? null
      : clear;
}

/// The largest rectangle in [room] that overlaps none of [taken].
@visibleForTesting
Rect largestClear(Rect room, Iterable<Rect> taken) {
  // Every rectangle that can't grow: each taken one splits those it overlaps
  // into what is left beside, above and under it.
  var free = [room];
  for (final t in taken) {
    final parts = {
      for (final f in free)
        if (!f.overlaps(t))
          f
        else ...[
          if (t.left > f.left) Rect.fromLTRB(f.left, f.top, t.left, f.bottom),
          if (t.right < f.right) Rect.fromLTRB(t.right, f.top, f.right, f.bottom),
          if (t.top > f.top) Rect.fromLTRB(f.left, f.top, f.right, t.top),
          if (t.bottom < f.bottom) Rect.fromLTRB(f.left, t.bottom, f.right, f.bottom),
        ],
    };
    free = [
      for (final p in parts)
        if (!parts.any((o) => o != p && o.expandToInclude(p) == o)) p,
    ];
  }
  return free.fold(
    Rect.zero,
    (best, f) => f.width * f.height > best.width * best.height ? f : best,
  );
}
