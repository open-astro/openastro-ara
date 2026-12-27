
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/setup/setup_readiness.dart';
import '../../state/simple_mode_state.dart';
import '../../state/guider/guider_state.dart';
import '../../state/simple_preflight_state.dart';
import 'simple_plan_panel.dart' show simpleRunProvider;
export '../../state/simple_preflight_state.dart'
    show
        SimplePreflightStep,
        SimplePreflightStepLabel,
        preflightNextStep,
        simplePreflightNext,
        SimplePreflightNotifier,
        simplePreflightProvider;
import '../../theme/ara_metrics.dart';
import 'phone_sheet.dart';
import 'simple_shell.dart' show SimplePanel;


/// Preflight's step strip, centred under the status strip: the steps behind
/// ticked green when done tonight and amber when skipped, the current one
/// lit, then Back and Skip.
class SimplePreflightStrip extends ConsumerWidget {
  const SimplePreflightStrip({super.key, this.bare = false});

  /// In the header of a sideways panel, so without a panel of its own.
  final bool bare;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final step = ref.watch(simplePreflightProvider);
    if (step == null) return const SizedBox.shrink();
    final pilot = ref.read(simplePreflightProvider.notifier);
    final l10n = context.l10n;
    final focused = ref.watch(nightFocusStateProvider) == SetupStepState.done;
    final aligned =
        ref.watch(nightPolarAlignStateProvider) == SetupStepState.done ||
        (ref.watch(simplePermanentPierProvider).value ?? false);
    final planned = ref.watch(simpleRunProvider).sequenceId != null;
    final guiding = ref.watch(
      guiderStatusProvider.select((g) => g.value?.isCorrecting ?? false),
    );
      final row = Row(
          spacing: AraSpace.s4,
          children: [
            Expanded(
              // In a panel's header large text would touch its edge.
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: bare ? AraSpace.s4 : 0),
                child: PhoneSteps(
                steps: [
                  for (final s in SimplePreflightStep.values) s.label(l10n),
                ],
                current: step.index,
                skipped: {
                  if (!planned) SimplePreflightStep.plan.index,
                  if (!focused) SimplePreflightStep.focus.index,
                  if (!aligned) SimplePreflightStep.polarAlign.index,
                  if (!guiding) SimplePreflightStep.guide.index,
                },
              ),
              ),
            ),
            // Sideways Plan's own panel has Skip, beside the way on.
            if (!bare || step != SimplePreflightStep.plan) ...[
            if (step.index > 0)
              IconButton(
                key: const Key('preflight-back'),
                tooltip: l10n.simplePreflightBack,
                onPressed: pilot.back,
                icon: const Icon(Icons.chevron_left),
              ),
            OutlinedButton(
              key: const Key('preflight-skip'),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: AraSpace.s8),
                minimumSize: const Size(48, 48),
              ),
              onPressed: pilot.next,
              child: Text(l10n.simplePreflightSkip),
            ),
            ],
          ],
        );
      if (bare) {
        return KeyedSubtree(key: const Key('preflight-strip'), child: row);
      }
      return SimplePanel(
        key: const Key('preflight-strip'),
        padding: const EdgeInsets.fromLTRB(AraSpace.s12, 6, AraSpace.s4, 6),
        child: row,
      );
  }
}
