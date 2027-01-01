import 'condition_catalog.dart';
import 'imaging_run_body.dart';
import 'instruction_catalog.dart';
import 'nina_dom.dart';

/// How a run starts and ends, as the full UI's Run asks it, read from and
/// written into the plan's body. Pure. The choices are steps of the saved plan,
/// not of one run: the rig runs what is saved, and Simple Mode's plans hold the
/// same steps.

bool _isDawn(Map<String, dynamic> condition) => dawnLabel(condition) != null;

bool _isExposure(Map<String, dynamic> step) => isType(step, takeExposureType);

/// A step that has to run after dawn too: the gear is put away, or the frames
/// need no dark sky. A block that holds one gets no dawn stop.
bool _isEndOfNight(Map<String, dynamic> step) =>
    const [
      warmCameraType,
      parkScopeType,
      flatPanelFlatsType,
      skyFlatsType,
      closeFlatPanelCoverType,
    ].any((type) => isType(step, type)) ||
    _isDome(step) ||
    (_isExposure(step) && !isLightFrame(step));

bool _isDome(Map<String, dynamic> step) =>
    '${step[r'$type']}'.contains('.SequenceItem.Dome.');

bool _any(Map<String, dynamic> node, bool Function(Map<String, dynamic>) test) =>
    childrenOf(node).any((c) => test(c) || _any(c, test));

/// Whether [root] takes light frames: without, there is nothing to stop at
/// dawn.
bool takesLights(Map<String, dynamic> root) => _any(root, isLightFrame);

/// Whether [root] sends the mount to a target.
bool goesToATarget(Map<String, dynamic> root) => _any(root, isGoTo);

/// Whether [root] unparks the mount before its first target, so it can run
/// again after it parked.
bool unparksFirst(Map<String, dynamic> root) => stepsIn(
  root,
).takeWhile((step) => !isTargetStep(step)).any(_isUnpark);

/// A dawn stop: the label of its dawn, and the minutes after it (negative:
/// before it) that the editor calls Offset.
typedef PlanDawn = ({String label, int offset});

PlanDawn? _dawnIn(Map<String, dynamic> condition) =>
    switch ((dawnLabel(condition), condition['MinutesOffset'])) {
      (null, _) => null,
      (final label?, final num offset) => (label: label, offset: offset.toInt()),
      (final label?, _) => (label: label, offset: 0),
    };

/// The dawn stops in [root].
Set<PlanDawn> dawnStopsIn(Map<String, dynamic> root) => {
  for (final c in conditionsOf(root)) ?_dawnIn(c),
  for (final c in childrenOf(root)) ...dawnStopsIn(c),
};

/// Whether a light frame of [root] has no dawn stop over it.
bool _lightsPastDawn(Map<String, dynamic> node) =>
    dawnOf(node) == null &&
    childrenOf(node).any(
      (c) => isLightFrame(c) || (isContainer(c) && _lightsPastDawn(c)),
    );

/// [root] with its light frames ending at [dawn], and whether
/// all of them do. One condition on the outermost block is enough: the rig
/// checks the conditions of every block around a step before it runs it. A dawn
/// stop the plan already has stays as it is. A light frame right in the plan,
/// or in a block that also ends the night, has no block to stop.
/// The plan's stops of [insteadOf] move to [dawn].
({Map<String, dynamic> body, bool all}) withDawnStops(
  Map<String, dynamic> root,
  PlanDawn dawn, {
  Set<PlanDawn> insteadOf = const {},
}) {
  if (insteadOf.isNotEmpty) root = _dawnsMoved(root, insteadOf, dawn);
  Map<String, dynamic> stop(Map<String, dynamic> node) {
    if (!isContainer(node) || !_lightsPastDawn(node)) return node;
    // The steps of a parallel block do not look at its conditions.
    if (_any(node, _isEndOfNight) || isType(node, _parallelType)) {
      return withChildren(node, [for (final c in childrenOf(node)) stop(c)]);
    }
    final conditions = conditionsOf(node);
    return withConditions(node, [
      // A block repeats while its conditions hold: a dawn stop alone would
      // take its frames again until dawn.
      if (conditions.isEmpty)
        conditionForType(loopConditionType)!.build()..['Iterations'] = 1,
      ...conditions,
      _stopAt(dawn),
    ]);
  }

  if (!_lightsPastDawn(root)) return (body: root, all: true);
  final body = withChildren(root, [for (final c in childrenOf(root)) stop(c)]);
  return (body: body, all: !_lightsPastDawn(body));
}

Map<String, dynamic> _stopAt(PlanDawn dawn) =>
    dawnCondition(dawn.label)..['MinutesOffset'] = dawn.offset;

Map<String, dynamic> _dawnsMoved(
  Map<String, dynamic> node,
  Set<PlanDawn> from,
  PlanDawn to,
) {
  final conditions = conditionsOf(node);
  final kids = childrenOf(node);
  final out = kids.isEmpty
      ? node
      : withChildren(node, [for (final c in kids) _dawnsMoved(c, from, to)]);
  return !conditions.any((c) => from.contains(_dawnIn(c)))
      ? out
      : withConditions(out, [
          for (final c in conditions)
            from.contains(_dawnIn(c)) ? _stopAt(to) : c,
        ]);
}

const _parallelType =
    'OpenAstroAra.Sequencer.Container.ParallelContainer, OpenAstroAra.Sequencer';

/// [root] without its dawn stops. A block with no other condition keeps its
/// own: "until dawn" is then how long it repeats, not a stop.
Map<String, dynamic> withoutDawnStops(Map<String, dynamic> node) {
  if (dawnStopsIn(node).isEmpty) return node;
  final conditions = conditionsOf(node);
  final kept = [for (final c in conditions) if (!_isDawn(c)) c];
  final stopsHere = kept.isNotEmpty && kept.length < conditions.length;
  final kids = childrenOf(node);
  final out = kids.isEmpty
      ? node
      : withChildren(node, [for (final c in kids) withoutDawnStops(c)]);
  return stopsHere ? withConditions(out, kept) : out;
}

/// Whether [root] itself waits for the dark or an hour before its first light
/// frame, so it can start by day and still stop at the next dawn. The waits a
/// scheduled start writes are not its own.
bool waitsForTheNight(Map<String, dynamic> root) {
  bool? walk(Map<String, dynamic> node) {
    for (final c in childrenOf(node)) {
      if (isLightFrame(c)) return false;
      if (isType(c, _waitForSunType) || isType(c, waitForTimeType)) return true;
      if (walk(c) case final found?) return found;
    }
    return null;
  }

  // Scheduling nothing takes the start's own waits out.
  return walk(scheduleRunBody(root, null, now: DateTime(2000))) ?? false;
}

const _waitForSunType =
    'OpenAstroAra.Sequencer.SequenceItem.Utility.WaitForSunAltitude, OpenAstroAra.Sequencer';

/// Whether a loose step of [root] parks the mount after its last target, and
/// nothing unparks it again.
bool parksAtEnd(Map<String, dynamic> root) =>
    childrenOf(root).skip(_endOf(root)).any(_isPark);

/// The index in [root] after the last child that images a target or unparks
/// the mount.
int _endOf(Map<String, dynamic> root) {
  bool goesOn(Map<String, dynamic> n) => isTargetStep(n) || _isUnpark(n);
  return childrenOf(root).lastIndexWhere((c) => goesOn(c) || _any(c, goesOn)) +
      1;
}

/// Whether a step inside a block parks the mount: that one is the plan's, not
/// the box's to take out.
bool parksInABlock(Map<String, dynamic> root) =>
    childrenOf(root).any((c) => _any(c, _isPark));

bool _isPark(Map<String, dynamic> step) => isType(step, parkScopeType);

bool _isUnpark(Map<String, dynamic> step) => isType(step, unparkScopeType);

/// A step that can put the rig away (a switch can be the mount's power), or a
/// block of nothing else: after it the mount can be without power or
/// connection, or under a closed roof.
bool _putsAway(Map<String, dynamic> step) =>
    childrenOf(step).isNotEmpty && childrenOf(step).every(_putsAway) ||
    const [
      warmCameraType,
      'SetSwitchValue',
      'DisconnectEquipment',
      'DisconnectAllEquipment',
    ].any((type) => isType(step, type)) ||
    _isDome(step);

/// [root] parking the mount at its end, before the steps that put the rig
/// away, or without that step.
Map<String, dynamic> withParkAtEnd(Map<String, dynamic> root, bool park) {
  if (park == parksAtEnd(root)) return root;
  final kids = childrenOf(root);
  if (park) {
    final at = kids.lastIndexWhere((c) => !_putsAway(c)) + 1;
    return withChildren(
      root,
      kids..insert(at, instructionForType(parkScopeType)!.build()),
    );
  }
  final end = _endOf(root);
  return withChildren(root, [
    for (final (i, c) in kids.indexed)
      if (i < end || !_isPark(c)) c,
  ]);
}
