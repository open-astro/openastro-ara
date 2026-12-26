import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../models/sequence/nina_dom.dart';
import '../../models/sequence/run_start_body.dart' show isLightExposure;
import '../../state/planning/suggested_sub.dart';
import '../../state/sequencer/sequence_editor_state.dart';
import '../../state/sequencer/sequence_list_state.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../util/optimal_sub_local.dart' show OptimalSubGap;
import 'optimal_sub_advisor.dart';
import 'sub_length_notes.dart';
import 'target_plan_dialog.dart' show planOptionsAvailable;

/// A light frame of a sequence: where it is, and its sub.
typedef PlacedSub = ({NodePath path, SubLengthRow row});

/// The light frames of [body], in run order.
List<PlacedSub> _lightFrames(
  Map<String, dynamic> body,
  SuggestedSubInputs inputs,
) {
  final found = <PlacedSub>[];
  void walk(Map<String, dynamic> node, NodePath path) {
    for (final (i, child) in childrenOf(node).indexed) {
      final at = [...path, i];
      walk(child, at);
      final taken = child['ExposureTime'];
      if (!isLightExposure(child) || taken is! num) continue;
      final target = targetPositionForExposure(body, at);
      final filter = filterNameForExposure(body, at) ?? '';
      found.add((
        path: at,
        row: (
          filterName: filter,
          seconds: taken.toDouble(),
          suggested: inputs.of(
            filterName: filter,
            raDeg: target?.raDeg,
            decDeg: target?.decDeg,
          ),
        ),
      ));
    }
  }

  walk(body, const []);
  return found;
}

/// The light frames of [body] with a length to look at, in run order: outside
/// the useful range for their filter, sky and target, or the default exposure
/// for want of a filter or of the telescope and the camera. A step that names no
/// filter on a rig with several is not judged: nobody knows which one is in.
/// Pure — unit-tested.
List<PlacedSub> subsToCheck(
  Map<String, dynamic> body,
  SuggestedSubInputs inputs,
) => [
  for (final sub in _lightFrames(body, inputs))
    if (switch (sub.row) {
      (:final seconds, :final suggested, :final filterName) =>
        suggested.isFallback(seconds)
            // Not loaded: soon it is, or there is no rig, so nothing the user
            // has to do.
            ? suggested.missing?.gap != OptimalSubGap.notLoaded
            : (filterName.isNotEmpty || inputs.oneFilter) &&
                  suggested.fitOf(seconds) != null,
    })
      sub,
];

/// The light frames of [body] at the length suggested for a typical camera, on
/// a rig with no filters to choose from: the plan chooser, which says it for the
/// others ([typicalCameraNote]), was never there. Pure — unit-tested.
List<PlacedSub> subsForTypicalCamera(
  Map<String, dynamic> body,
  SuggestedSubInputs inputs,
) => switch (inputs.filterSet) {
  final set? when !planOptionsAvailable(set.filters) => [
    for (final sub in _lightFrames(body, inputs))
      if (sub.row.suggested.typicalCamera &&
          sub.row.seconds == sub.row.suggested.seconds)
        sub,
  ],
  _ => const [],
};

/// The Run tab's short line about subs that are too short or too long for the
/// sky, or only the default exposure, or for a typical camera (#1532): it asks
/// nothing and changes nothing. Show selects the first such step, whose advisor
/// has the suggested length with Apply, or the way to what is missing. Not
/// during a run, and nothing for a plan that is fine.
class SubLengthStrip extends ConsumerWidget {
  const SubLengthStrip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final body = ref.watch(sequenceEditorProvider.select((e) => e?.body));
    final running = ref.watch(
      sequenceRunStateProvider.select((r) => r.value?.state?.isActive ?? false),
    );
    if (body == null || running) return const SizedBox.shrink();
    // Nothing until the settings are read: with a part of them a line would say
    // what is not so.
    if (!ref.watch(planSettingsReadProvider).hasValue) {
      return const SizedBox.shrink();
    }
    final inputs = ref.watch(suggestedSubInputsProvider);
    final found = subsToCheck(body, inputs);
    final typical = subsForTypicalCamera(body, inputs);
    final first = found.firstOrNull ?? typical.firstOrNull;
    if (first == null) return const SizedBox.shrink();
    final l10n = context.l10n;
    final notes = [
      ...subLengthNotes(l10n, found.map((s) => s.row)),
      ?typicalCameraNote(l10n, typical.map((s) => s.row)),
    ];
    return Container(
      key: const Key('sub-length-strip'),
      padding: const EdgeInsets.symmetric(horizontal: AraSpace.s12),
      decoration: const BoxDecoration(
        color: AraColors.bgPanel,
        border: Border(bottom: BorderSide(color: AraColors.border)),
      ),
      child: Row(
        spacing: AraSpace.s8,
        children: [
          const Icon(Icons.timelapse, size: 16, color: AraColors.accentBusy),
          Expanded(
            child: Text(
              [for (final note in notes) note.text].join(' '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: AraColors.textPrimary,
                fontSize: 12,
              ),
            ),
          ),
          TextButton(
            key: const Key('sub-length-show'),
            onPressed: () => ref
                .read(sequenceEditorProvider.notifier)
                .select(first.path),
            child: Text(l10n.subNoteShow),
          ),
        ],
      ),
    );
  }
}
