import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../state/equipment/mount_state.dart';
import '../../state/sky_atlas/planetarium_selection_state.dart';
import '../../state/sky_atlas/sky_goto_state.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../widgets/equipment/mount_home_question.dart';
import 'phone_sheet.dart';
import 'simple_plan_panel.dart' show SimpleTargetPicture, simpleTargetStatus;

/// Go to on the sky's object card (ADR 0027, gap 8): greyed out while the
/// mount may not go there, with the reason under the card.
class SimpleSkyGoToButton extends ConsumerWidget {
  const SimpleSkyGoToButton({super.key, this.style});

  /// A phone sheet's own; null for the card's.
  final ButtonStyle? style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final why = ref.watch(skyGoToRefusalProvider);
    final busy = ref.watch(skyGoToProvider)?.phase == SkyGoToPhase.going;
    return OutlinedButton(
      key: const Key('simple-sky-goto'),
      style: style,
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

/// The sky's pick on a phone held upright, a sheet over the deck: the object
/// with Go to and Image this, then the Go to's question, then how far the mount
/// has to go, each in the same place.
class PhoneSkyPick extends ConsumerWidget {
  const PhoneSkyPick({
    super.key,
    required this.selection,
    required this.onImage,
  });

  final PlanetariumSelection selection;
  final VoidCallback onImage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final asked = ref.watch(skyGoToProvider);
    final goTo = asked?.name == selection.name ? asked : null;
    final notifier = ref.read(skyGoToProvider.notifier);
    final mount = ref.watch(mountProvider).value;
    void close() {
      if (goTo?.phase == SkyGoToPhase.asking) return notifier.cancel();
      ref.read(planetariumSelectionProvider.notifier).set(null);
    }

    switch (goTo?.phase) {
      case SkyGoToPhase.asking:
        final turn = skyGoToDegrees(mount, goTo!);
        return PhoneSheet(
          title: l10n.phoneMoveMount,
          onClose: close,
          child: PhoneSheetBody(
            key: const Key('simple-sky-goto-ask'),
            foot: PhoneFoot(
              children: [
                FilledButton(
                  key: const Key('simple-sky-goto-cancel'),
                  style: PhoneFoot.quiet,
                  onPressed: notifier.cancel,
                  child: Text(l10n.planCancel),
                ),
                FilledButton(
                  key: const Key('simple-sky-goto-move'),
                  style: PhoneFoot.main,
                  onPressed: () => notifier.go(
                    askHome: mountHomeAsk(context, MountHomeAction.goTo),
                  ),
                  child: Text(l10n.skyGoToMove),
                ),
              ],
            ),
            children: [
              PhoneGroup(
                rows: [
                  _object(
                    turn == null
                        ? l10n.skyGoToTracks(selection.name)
                        : l10n.skyGoToTurns(turn.round(), selection.name),
                    AraColors.textSecondary,
                  ),
                  if (goTo.planRuns)
                    PhoneNote(
                      l10n.skyGoToPlanPauses,
                      key: const Key('simple-sky-goto-plan'),
                      color: AraColors.accentWarning,
                    ),
                ],
              ),
            ],
          ),
        );
      case SkyGoToPhase.going:
        final left = skyGoToDegrees(mount, goTo!);
        return PhoneSheet(
          title: l10n.skyGoToGoing(selection.name),
          child: PhoneSheetBody(
            key: const Key('simple-sky-goto-going'),
            foot: FilledButton(
              key: const Key('simple-sky-goto-stop'),
              style: PhoneFoot.quiet.copyWith(
                foregroundColor: const WidgetStatePropertyAll(
                  AraColors.errorText,
                ),
                side: const WidgetStatePropertyAll(
                  BorderSide(color: AraColors.accentError, width: 2),
                ),
              ),
              onPressed: notifier.stop,
              child: Text(l10n.skyGoToStop),
            ),
            children: [
              PhoneGroup(
                rows: [
                  _object(
                    l10n.skyGoToTracksThere(selection.name),
                    AraColors.textSecondary,
                    value: left == null
                        ? null
                        : l10n.skyGoToLeft(left.round()),
                  ),
                ],
              ),
            ],
          ),
        );
      case SkyGoToPhase.refused || null:
        final why = goTo == null
            ? ref.watch(skyGoToRefusalProvider)
            : goTo.why ?? '';
        return PhoneSheet(
          title: selection.name,
          onClose: close,
          child: PhoneSheetBody(
            foot: PhoneFoot(
              children: [
                SimpleSkyGoToButton(style: PhoneFoot.quiet),
                FilledButton(
                  key: const Key('simple-sky-image-this'),
                  style: PhoneFoot.main,
                  onPressed: onImage,
                  child: Text(l10n.shellImageThis),
                ),
              ],
            ),
            children: [
              PhoneGroup(
                rows: [
                  _object(
                    simpleTargetStatus(selection, l10n),
                    selection.belowHorizon
                        ? AraColors.accentBusy
                        : AraColors.textSecondary,
                    label: selection.kind.isEmpty ? null : selection.kind,
                  ),
                  // Below the horizon the row's own line says so already.
                  if (why != null && (goTo != null || !selection.belowHorizon))
                    PhoneNote(
                      why,
                      key: const Key('simple-sky-goto-why'),
                      color: goTo == null ? null : AraColors.errorText,
                    ),
                ],
              ),
            ],
          ),
        );
    }
  }

  /// The object's picture and [words] about it, under [label].
  Widget _object(String words, Color color, {String? label, String? value}) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(10, 10, 14, 10),
        child: Row(
          spacing: AraSpace.s12,
          children: [
            SimpleTargetPicture(sel: selection, size: 60, id: 'simple-sky'),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (label != null)
                    Text(
                      label,
                      style: kPhoneText.copyWith(fontWeight: FontWeight.w600),
                    ),
                  Text(words, style: kSimpleUnit.copyWith(color: color)),
                ],
              ),
            ),
            if (value != null)
              Text(
                value,
                style: kPhoneText.copyWith(fontWeight: FontWeight.w600),
              ),
          ],
        ),
      );
}
