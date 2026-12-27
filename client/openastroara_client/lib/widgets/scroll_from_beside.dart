import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// [child] at [alignment] in a room wider than it: the mouse wheel, the
/// trackpad and a finger in the empty room beside it scroll the list that is
/// nearest at their height.
class ScrollFromBeside extends StatefulWidget {
  const ScrollFromBeside({
    super.key,
    required this.alignment,
    required this.child,
  });

  final AlignmentGeometry alignment;
  final Widget child;

  @override
  State<ScrollFromBeside> createState() => _ScrollFromBesideState();
}

class _ScrollFromBesideState extends State<ScrollFromBeside> {
  final _child = GlobalKey(debugLabel: 'scrolled from beside');
  Drag? _drag;
  ScrollHoldController? _hold;

  /// The innermost list that goes up and down at the height of [global], at the
  /// child's nearest edge or a margin further in.
  ScrollPosition? _at(Offset global) {
    final box = _child.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    final lists = <(RenderObject?, ScrollPosition)>[];
    void look(Element e) {
      if (e case StatefulElement(state: final ScrollableState list)
          when list.axisDirection == AxisDirection.down &&
              list.position.physics.shouldAcceptUserOffset(list.position)) {
        lists.add((e.renderObject, list.position));
      }
      e.visitChildren(look);
    }

    _child.currentContext!.visitChildElements(look);
    if (lists.isEmpty) return null;
    final here = box.globalToLocal(global);
    final left = here.dx < box.size.width / 2;
    for (var margin = 1.0; margin < 80; margin += 8) {
      final hit = BoxHitTestResult();
      box.hitTest(
        hit,
        position: Offset(left ? margin : box.size.width - margin, here.dy),
      );
      final under = {for (final entry in hit.path) entry.target};
      for (final (at, list) in lists.reversed) {
        if (under.contains(at)) return list;
      }
    }
    return null;
  }

  void _wheel(PointerSignalEvent event) {
    if (event is PointerScrollInertiaCancelEvent) {
      _at(event.position)?.pointerScroll(0);
    } else if (event is PointerScrollEvent && event.scrollDelta.dy != 0) {
      final list = _at(event.position);
      if (list == null) return;
      GestureBinding.instance.pointerSignalResolver.register(
        event,
        (_) => list.pointerScroll(event.scrollDelta.dy),
      );
    }
  }

  void _letGo() {
    _hold?.cancel();
    _drag?.cancel();
  }

  @override
  void dispose() {
    _letGo();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned.fill(
        child: Listener(
          onPointerSignal: _wheel,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            supportedDevices: ScrollConfiguration.of(context).dragDevices,
            onVerticalDragDown: (d) => _hold = _at(
              d.globalPosition,
            )?.hold(() => _hold = null),
            onVerticalDragStart: (d) => _drag = _at(
              d.globalPosition,
            )?.drag(d, () => _drag = null),
            onVerticalDragUpdate: (d) => _drag?.update(d),
            onVerticalDragEnd: (d) => _drag?.end(d),
            onVerticalDragCancel: _letGo,
          ),
        ),
      ),
      Align(
        alignment: widget.alignment,
        child: KeyedSubtree(key: _child, child: widget.child),
      ),
    ],
  );
}
