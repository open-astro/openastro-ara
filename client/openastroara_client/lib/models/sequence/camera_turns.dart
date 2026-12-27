import 'instruction_catalog.dart';
import 'nina_dom.dart';

/// A target of a plan with a framing angle: on a rig without a rotator the
/// camera has to stand at [angleDeg] for it.
typedef CameraTurnTo = ({String name, double angleDeg});

/// Closer than this two targets need no turn between them. The rig decides
/// during the run, with the tolerance of the profile.
const double _kSameAngleDeg = 1;

/// Whether the camera has to be turned between two framing angles. A frame
/// turned by half a circle is the same framing.
bool _differs(double a, double b) {
  final off = (a - b).abs() % 180;
  return (off > 90 ? 180 - off : off) > _kSameAngleDeg;
}

/// Which of [anglesDeg], one per target in the order of the plan and null for a
/// target without an angle, need the camera at another angle than the framed
/// target before it. The first one counts: nobody knows how the camera stands.
Set<int> cameraTurnsAt(List<double?> anglesDeg) {
  final turns = <int>{};
  double? stands;
  for (final (i, angle) in anglesDeg.indexed) {
    if (angle == null || stands != null && !_differs(angle, stands)) continue;
    turns.add(i);
    stands = angle;
  }
  return turns;
}

/// The same, read from a sequence's body: each Center and Rotate step with an
/// angle somebody chose. NINA writes 0° on every step that takes the angle of
/// its target, so that one only centers, on the rig as well.
List<CameraTurnTo> cameraTurnsIn(Map<String, dynamic> root) {
  final found = <CameraTurnTo>[];
  void walk(Map<String, dynamic> node, String name) {
    for (final c in childrenOf(node)) {
      if (c[r'$type'] == centerAndRotateType) {
        final angle = (c['PositionAngle'] as num?)?.toDouble() ?? 0;
        if (c['Inherited'] != true || angle != 0) {
          found.add((name: name, angleDeg: angle));
        }
        continue;
      }
      final target = c['Target'];
      walk(
        c,
        (target is Map ? _text(target['TargetName']) : null) ??
            _text(c['Name']) ??
            name,
      );
    }
  }

  walk(root, '');
  final turns = cameraTurnsAt([for (final f in found) f.angleDeg]);
  return [for (final i in turns) found[i]];
}

String? _text(Object? v) =>
    v is String && v.trim().isNotEmpty ? v.trim() : null;
