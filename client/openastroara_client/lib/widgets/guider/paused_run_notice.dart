import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/sequencer/sequence_list_state.dart';
import '../../state/simple_mode_state.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';

/// #1589 — the guider panels' line for a run that waits for Resume, with the
/// button. Guiding started by hand does not resume a run, and on the rig night
/// of 2026-12-15 no guider panel said so. Nothing while no run waits.
class PausedRunNotice extends ConsumerWidget {
  const PausedRunNotice({
    super.key,
    required this.onResume,
    this.busy = false,
    this.padding = EdgeInsets.zero,
  });

  /// The shell's own Resume: each asks or re-centers as its other buttons do.
  final Future<void> Function() onResume;

  /// A Simple Mode plan command is on its way.
  final bool busy;

  final EdgeInsets padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final waits = ref.watch(
      sequenceRunStateProvider.select((s) => s.value?.waitsForResume ?? false),
    );
    if (!waits) return const SizedBox.shrink();
    final simple = ref.watch(simpleModeActiveProvider);
    final busy = this.busy || ref.watch(sequenceCommandBusyProvider);
    return Padding(
      padding: padding,
      // The button goes under the words where both don't fit on one line.
      child: Wrap(
        spacing: AraSpace.s12,
        runSpacing: AraSpace.s4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            context.l10n.guidePausedRun,
            style: AraText.body.copyWith(color: AraColors.accentWarning),
          ),
          OutlinedButton(
            key: const Key('paused-run-resume'),
            // In Simple the grey of its quiet buttons, from the theme.
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(88, 44),
              foregroundColor: simple ? null : AraColors.textPrimary,
              side: simple ? null : const BorderSide(color: AraColors.border),
            ),
            onPressed: busy ? null : () => unawaited(onResume()),
            child: Text(context.l10n.planResume),
          ),
        ],
      ),
    );
  }
}
