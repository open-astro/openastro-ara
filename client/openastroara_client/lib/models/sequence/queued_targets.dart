import '../../util/input_coordinates.dart';
import 'block_target.dart';
import 'camera_turns.dart' show hasFramingAngle;
import 'condition_catalog.dart';
import 'imaging_run_body.dart';
import 'instruction_catalog.dart';
import 'nina_dom.dart';

/// One entry of a queue read back from its sequence: a target block as
/// [buildTargetBlock] writes it, or the Flats / Calibration block.
class QueuedBlock {
  const QueuedBlock({
    required this.name,
    this.raDeg = 0,
    this.decDeg = 0,
    this.positionAngleDeg,
    this.angleChosen = true,
    this.gain,
    this.steps = const [],
    this.flatsAfter = false,
    this.flatsAtNightEnd = false,
    this.guide = true,
    this.calibration = false,
  });

  final String name;

  /// J2000; the framing centre when [positionAngleDeg] is set.
  final double raDeg;
  final double decDeg;
  final double? positionAngleDeg;

  /// False: that angle is a 0° nobody chose ([hasFramingAngle]).
  final bool angleChosen;

  /// Null: the profile's default.
  final int? gain;

  /// A row per filter, the filter name empty where the block changes none.
  final List<FilterPlanStep> steps;
  final bool flatsAfter;
  final bool flatsAtNightEnd;

  /// False: imaged without guiding. A block made for a rig with no guider has
  /// the Tracking Probe instead, and is not one the user took guiding off.
  final bool guide;

  /// The Flats or Calibration block: no position.
  final bool calibration;
}

/// The queue in the sequence [root], in its order: the other way round from
/// [buildTargetBlock]. A child without a name, a position or a frame to take
/// is no target and is left out, as is a second block of the same name (the
/// rig finds a block by its name). Pure — unit-tested.
List<QueuedBlock> queuedBlocksOf(Map<String, dynamic> root) {
  final seen = <String>{};
  return [
    if (isContainer(root))
      for (final c in childrenOf(root))
        if (isContainer(c))
          if (_blockOf(c) case final b?)
            if (seen.add(b.name.toLowerCase())) b,
  ];
}

QueuedBlock? _blockOf(Map<String, dynamic> block) {
  final raw = block['Name'];
  final name = raw is String ? raw.trim() : '';
  if (name.isEmpty) return null;
  final children = childrenOf(block);
  if (name == kEndFlatsBlockName) {
    return QueuedBlock(
      name: name,
      calibration: true,
      steps: _flatRows(children),
    );
  }
  if (name == kCalibrationBlockName) {
    return QueuedBlock(name: name, calibration: true);
  }
  final at = _positionOf(block);
  final rows = <FilterPlanStep>[];
  final gains = <int>[];
  _frameRows(children, null, rows, gains);
  if (at == null || rows.isEmpty) return null;
  final goTo = children
      .where(
        (c) => c[r'$type'] == centerAndRotateType && c['PositionAngle'] is num,
      )
      .firstOrNull;
  return QueuedBlock(
    name: name,
    raDeg: at.raDeg,
    decDeg: at.decDeg,
    positionAngleDeg: (goTo?['PositionAngle'] as num?)?.toDouble(),
    angleChosen: goTo == null || hasFramingAngle(goTo),
    gain: gains.isEmpty || gains.first < 0 ? null : gains.first,
    steps: rows,
    guide: children.any(
      (c) =>
          c[r'$type'] == startGuidingType || c[r'$type'] == trackingProbeType,
    ),
    flatsAfter: children.any((c) => c[r'$type'] == flatPanelFlatsType),
    flatsAtNightEnd: children.any(
      (c) =>
          c[r'$type'] == annotationType && c['Text'] == kFlatsAtNightEndNote,
    ),
  );
}

({double raDeg, double decDeg})? _positionOf(Map<String, dynamic> block) {
  for (final c in conditionsOf(block)) {
    if (c[r'$type'] != aboveHorizonConditionType) continue;
    // Its condition has a copy of the target, which can be an old one.
    if (block[r'$type'] == deepSkyObjectContainerType) {
      return positionIn(blockTargetCoordinates(block));
    }
    final data = c['Data'];
    return degFromInputCoordinates(data is Map ? data['Coordinates'] : null);
  }
  return null;
}

/// A row per loop that takes frames, the Imaging group's loops included; gives
/// the filter in place after [nodes]. A rig without a wheel changes none: the
/// loop's own name tells its filter then.
String? _frameRows(
  List<Map<String, dynamic>> nodes,
  String? filter,
  List<FilterPlanStep> rows,
  List<int> gains,
) {
  var now = filter;
  for (final n in nodes) {
    if (n[r'$type'] == switchFilterType) {
      now = filterInfoName(n['Filter']) ?? now;
      continue;
    }
    if (!isContainer(n)) continue;
    final inner = childrenOf(n);
    final shot = inner.where((c) => c[r'$type'] == takeExposureType).firstOrNull;
    if (shot == null) {
      now = _frameRows(inner, now, rows, gains);
      continue;
    }
    final count = conditionsOf(n)
        .where((c) => c[r'$type'] == loopConditionType)
        .map((c) => c['Iterations'])
        .whereType<num>()
        .firstOrNull;
    final seconds = shot['ExposureTime'];
    if (count == null || count < 1 || seconds is! num || seconds <= 0) continue;
    rows.add(
      FilterPlanStep(
        filterName: now ?? _filterInName(n['Name']),
        exposureSeconds: seconds.toDouble(),
        frameCount: count.toInt(),
      ),
    );
    if (shot['Gain'] case final num g) gains.add(g.toInt());
  }
  return now;
}

String _filterInName(Object? name) {
  const tail = ' $kImagingGroupName';
  return name is String && name.endsWith(tail)
      ? name.substring(0, name.length - tail.length).trim()
      : '';
}

List<FilterPlanStep> _flatRows(List<Map<String, dynamic>> nodes) {
  String? filter;
  final rows = <FilterPlanStep>[];
  for (final n in nodes) {
    if (n[r'$type'] == switchFilterType) {
      filter = filterInfoName(n['Filter']);
    } else if (n[r'$type'] == flatPanelFlatsType) {
      rows.add(
        FilterPlanStep(
          filterName: filter ?? '',
          exposureSeconds: 1,
          frameCount: (n['FrameCount'] as num?)?.toInt() ?? kSimpleFlatFrames,
        ),
      );
    }
  }
  return rows;
}
