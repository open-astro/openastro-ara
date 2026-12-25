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

/// The light frames of [body] with a length to look at, in run order: outside
/// the useful range for their filter, sky and target, or the default exposure
/// for want of a filter or of the telescope and the camera. A step that names no
/// filter on a rig with several is not judged: nobody knows which one is in.
/// Pure — unit-tested.
List<({NodePath path, SubLengthRow row})> subsToCheck(
  Map<String, dynamic> body,
  SuggestedSubInputs inputs,
) {
  final found = <({NodePath path, SubLengthRow row})>[];
  void walk(Map<String, dynamic> node, NodePath path) {
    for (final (i, child) in childrenOf(node).indexed) {
      final at = [...path, i];
      walk(child, at);
      final taken = child['ExposureTime'];
      if (!isLightExposure(child) || taken is! num) continue;
      final seconds = taken.toDouble();
      final target = targetPositionForExposure(body, at);
      final filter = filterNameForExposure(body, at) ?? '';
      final suggested = inputs.of(
        filterName: filter,
        raDeg: target?.raDeg,
        decDeg: target?.decDeg,
      );
      final fallback =
          suggested.isFallback(seconds) &&
          switch (suggested.missing?.gap) {
            OptimalSubGap.filter || OptimalSubGap.optics => true,
            // Soon loaded, or no rig: nothing the user has to do.
            OptimalSubGap.notLoaded || null => false,
          };
      final judged = filter.isNotEmpty || inputs.oneFilter;
      if (!fallback && (!judged || suggested.fitOf(seconds) == null)) continue;
      found.add((
        path: at,
        row: (filterName: filter, seconds: seconds, suggested: suggested),
      ));
    }
  }

  walk(body, const []);
  return found;
}

/// The Run tab's short line about subs that are too short or too long for the
/// sky, or only the default exposure (#1532): it asks nothing and changes
/// nothing. Show selects the first such step, whose advisor has the suggested
/// length with Apply, or the way to what is missing. Not during a run, and
/// nothing for a plan that is fine.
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
    final found = subsToCheck(body, ref.watch(suggestedSubInputsProvider));
    if (found.isEmpty) return const SizedBox.shrink();
    final l10n = context.l10n;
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
              [
                for (final note in subLengthNotes(
                  l10n,
                  found.map((s) => s.row),
                ))
                  note.text,
              ].join(' '),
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
                .select(found.first.path),
            child: Text(l10n.subNoteShow),
          ),
        ],
      ),
    );
  }
}
