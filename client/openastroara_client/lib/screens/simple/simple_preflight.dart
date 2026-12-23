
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
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../state/simple_mode_state.dart' show companionModeProvider;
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
    if (ref.watch(companionModeProvider)) {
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
            TextButton(
              key: const Key('preflight-skip'),
              style: TextButton.styleFrom(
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
    // Between a phone's edges, or its rails, only the current step has room for
    // its name; the others keep their number or mark.
    return LayoutBuilder(
      builder: (context, room) {
        final short =
            room.maxWidth < _kFullWidth * MediaQuery.textScalerOf(context).scale(1);
        final button = short
            ? TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: AraSpace.s8),
                minimumSize: const Size(48, 48),
              )
            : null;
        // The last few pixels (a long name, large text) by scaling.
        return FittedBox(
          fit: BoxFit.scaleDown,
          child: SimplePanel(
            key: const Key('preflight-strip'),
            padding: const EdgeInsets.symmetric(horizontal: AraSpace.s8),
            child: SizedBox(
              height: 48,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final s in SimplePreflightStep.values) ...[
                    if (s.index > 0 && !short)
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 2),
                        child: Icon(
                          Icons.chevron_right,
                          size: 16,
                          color: AraColors.textDisabled,
                        ),
                      ),
                    _Step(
                      step: s,
                      current: step,
                      named: !short || s == step,
                      done: switch (s) {
                        SimplePreflightStep.focus => focused,
                        SimplePreflightStep.polarAlign => aligned,
                        SimplePreflightStep.plan => planned,
                        SimplePreflightStep.guide => guiding,
                      },
                    ),
                  ],
                  const SizedBox(width: AraSpace.s8),
                  TextButton(
                    key: const Key('preflight-back'),
                    style: button,
                    onPressed: step.index > 0 ? pilot.back : null,
                    child: Text(context.l10n.simplePreflightBack),
                  ),
                  TextButton(
                    key: const Key('preflight-skip'),
                    style: button,
                    onPressed: pilot.next,
                    child: Text(context.l10n.simplePreflightSkip),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The room the strip takes with every step named (548 px at 1x text), less
/// what scaling may take off unseen.
const double _kFullWidth = 520;

class _Step extends StatelessWidget {
  const _Step({
    required this.step,
    required this.current,
    required this.done,
    required this.named,
  });

  final SimplePreflightStep step;
  final SimplePreflightStep current;

  /// Done tonight; a step behind the current one that isn't was skipped.
  final bool done;

  /// Without the room for its name, the number or mark alone.
  final bool named;

  @override
  Widget build(BuildContext context) {
    final behind = step.index < current.index;
    final on = step == current;
    final l10n = context.l10n;
    final label = step.label(l10n);
    // The tick and skip mark are icons: screen readers get the state in words.
    return Semantics(
      label: behind && done
          ? l10n.simplePreflightStepDone(label)
          : behind
          ? l10n.simplePreflightStepSkipped(label)
          : on
          ? l10n.simplePreflightStepCurrent(label)
          : l10n.simplePreflightStepNext(label),
      excludeSemantics: true,
      child: Container(
        height: 36,
        padding: EdgeInsets.symmetric(horizontal: named ? 10 : 6),
        decoration: BoxDecoration(
          color: on ? AraColors.selectionTint : null,
          borderRadius: BorderRadius.circular(AraRadius.container),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            behind && done
                ? const Icon(
                    Icons.check_circle,
                    size: 20,
                    color: AraColors.accentConnected,
                  )
                : behind
                ? const Icon(
                    Icons.skip_next,
                    size: 20,
                    color: AraColors.accentBusy,
                  )
                : Container(
                    width: 20,
                    height: 20,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: on
                            ? AraColors.accentInfo
                            : AraColors.textDisabled,
                        width: 1.5,
                      ),
                    ),
                    child: Text(
                      '${step.index + 1}',
                      style: kSimpleText.copyWith(
                        fontSize: 11,
                        // textPrimary: accentInfo reads 3.9:1 on the tint
                        // over a bright frame; the ring keeps accentInfo.
                        color: on
                            ? AraColors.textPrimary
                            : AraColors.textSecondary,
                      ),
                    ),
                  ),
            if (named)
              Text(
                label,
                style: kSimpleText.copyWith(
                  color: on ? AraColors.textPrimary : AraColors.textSecondary,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
