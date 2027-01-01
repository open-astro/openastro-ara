/// The target of a Deep Sky Object block, and which steps in the block go to it:
/// the rule the rig has too (`BlockTarget`). Pure — unit-tested.
library;

import '../../util/input_coordinates.dart';
import 'instruction_catalog.dart';
import 'nina_dom.dart';
import 'node_display.dart';

/// A place on the sky, J2000 degrees.
typedef SkyPosition = ({double raDeg, double decDeg});

/// The place in an `InputCoordinates` value; null while nobody filled it in. A
/// new node holds RA 0h Dec 0°, and no deep-sky object is there.
SkyPosition? positionIn(Object? coordinates) {
  final at = degFromInputCoordinates(coordinates);
  return at == null || at.raDeg == 0 && at.decDeg == 0 ? null : at;
}

/// The coordinates of the target of [block], also of one that is not filled in.
Object? blockTargetCoordinates(Map<String, dynamic> block) {
  final target = block['Target'];
  return target is Map ? target['InputCoordinates'] : null;
}

/// The Deep Sky Object block nearest to the container at [path] of [body],
/// itself included. Null outside any.
Map<String, dynamic>? deepSkyBlockAt(Map<String, dynamic> body, NodePath path) {
  for (var depth = path.length; depth >= 0; depth--) {
    final node = nodeAt(body, path.sublist(0, depth));
    if (node?[r'$type'] == deepSkyObjectContainerType) return node;
  }
  return null;
}

/// Whether [step], a go-to in a block, goes to the target of the block: it takes
/// it over, or has no coordinates of its own.
bool goesToBlockTarget(Map<String, dynamic> step) =>
    step['Inherited'] == true || positionIn(step['Coordinates']) == null;

/// Where [step], a go-to in [block], goes; null while nobody filled that in.
/// Outside any block ([block] null) its own coordinates count.
SkyPosition? goToPosition(
  Map<String, dynamic> step,
  Map<String, dynamic>? block,
) => positionIn(
  block != null && goesToBlockTarget(step)
      ? blockTargetCoordinates(block)
      : step['Coordinates'],
);

/// What the app calls the target of [block].
String blockTargetName(Map<String, dynamic> block) {
  final target = block['Target'];
  final name = target is Map ? target['TargetName'] : null;
  return name is String && name.trim().isNotEmpty
      ? name.trim()
      : nodeLabel(block);
}
