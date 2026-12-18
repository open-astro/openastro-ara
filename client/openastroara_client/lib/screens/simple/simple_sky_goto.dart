import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../state/equipment/mount_state.dart';
import '../../state/sky_atlas/planetarium_selection_state.dart';
import '../../state/sky_atlas/sky_goto_state.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../widgets/equipment/mount_home_question.dart';

/// Go to on the sky's object card (ADR 0027, gap 8): greyed out while the
/// mount may not go there, with the reason under the card.
class SimpleSkyGoToButton extends ConsumerWidget {
  const SimpleSkyGoToButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final why = ref.watch(skyGoToRefusalProvider);
    final busy = ref.watch(skyGoToProvider)?.phase == SkyGoToPhase.going;
    return OutlinedButton(
      key: const Key('simple-sky-goto'),
      onPressed: why != null || busy
          ? null
          : () => ref.read(skyGoToProvider.notifier).ask(),
      child: Text(context.l10n.skyGoTo),
    );
  }
}

/// Under the card's row: why Go to is greyed out, its question, how far the
/// mount still has to go with its own Stop, or why the rig said no.
class SimpleSkyGoToPart extends ConsumerWidget {
  const SimpleSkyGoToPart({super.key, required this.selection});

  final PlanetariumSelection selection;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final goTo = ref.watch(skyGoToProvider);
    final caption = kSimpleText.copyWith(
      fontSize: AraFontSize.simpleCaption,
      color: AraColors.textSecondary,
    );
    if (goTo == null || goTo.name != selection.name) {
      final why = ref.watch(skyGoToRefusalProvider);
      // Below the horizon the card's own line says so already.
      if (why == null || selection.belowHorizon) return const SizedBox.shrink();
      return _box(
        Text(why, key: const Key('simple-sky-goto-why'), style: caption),
      );
    }
    final notifier = ref.read(skyGoToProvider.notifier);
    switch (goTo.phase) {
      case SkyGoToPhase.refused:
        return _box(
          Text(
            goTo.why ?? '',
            key: const Key('simple-sky-goto-why'),
            style: caption.copyWith(color: AraColors.errorText),
          ),
        );
      case SkyGoToPhase.asking:
        final turn = skyGoToDegrees(ref.watch(mountProvider).value, goTo);
        return _box(
          Column(
            key: const Key('simple-sky-goto-ask'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AraSpace.s8,
            children: [
              Text(
                l10n.skyGoToAsk(goTo.name),
                style: kSimpleText.copyWith(fontWeight: FontWeight.w600),
              ),
              Text(
                turn == null
                    ? l10n.skyGoToTracks(goTo.name)
                    : l10n.skyGoToTurns(turn.round(), goTo.name),
                style: caption,
              ),
              if (goTo.planRuns)
                Text(
                  l10n.skyGoToPlanPauses,
                  key: const Key('simple-sky-goto-plan'),
                  style: caption.copyWith(color: AraColors.accentWarning),
                ),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: AraSpace.s8,
                runSpacing: AraSpace.s8,
                children: [
                  TextButton(
                    key: const Key('simple-sky-goto-cancel'),
                    onPressed: notifier.cancel,
                    child: Text(l10n.planCancel),
                  ),
                  FilledButton(
                    key: const Key('simple-sky-goto-move'),
                    // Item L — an unverified mount asks "Is the mount at Home?" here.
                    onPressed: () => notifier.go(
                      askHome: mountHomeAsk(context, MountHomeAction.goTo),
                    ),
                    child: Text(l10n.skyGoToMove),
                  ),
                ],
              ),
            ],
          ),
        );
      case SkyGoToPhase.going:
        final left = skyGoToDegrees(ref.watch(mountProvider).value, goTo);
        return _box(
          Column(
            key: const Key('simple-sky-goto-going'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AraSpace.s8,
            children: [
              Row(
                spacing: AraSpace.s8,
                children: [
                  Expanded(
                    child: Text(
                      l10n.skyGoToGoing(goTo.name),
                      style: kSimpleText.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (left != null)
                    Text(l10n.skyGoToLeft(left.round()), style: caption),
                ],
              ),
              Text(l10n.skyGoToTracksThere(goTo.name), style: caption),
              OutlinedButton(
                key: const Key('simple-sky-goto-stop'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AraColors.errorText,
                  side: const BorderSide(
                    color: AraColors.accentError,
                    width: 2,
                  ),
                  minimumSize: const Size(0, 48),
                ),
                onPressed: notifier.stop,
                child: Text(l10n.skyGoToStop),
              ),
            ],
          ),
        );
    }
  }

  // The card's own width at most: a question that wraps does not stretch it.
  Widget _box(Widget child) => Padding(
    padding: const EdgeInsets.only(top: AraSpace.s8, right: 6),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: child,
    ),
  );
}
