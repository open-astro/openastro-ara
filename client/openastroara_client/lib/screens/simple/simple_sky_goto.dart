import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../models/mount_status.dart' show MountStatus;
import '../../services/dso_catalog_service.dart' show isCatalogDesignation;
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

/// The sky's pick on a phone, a sheet over the upright deck and a card beside
/// the sideways bar: the object with Go to and Image this, then the Go to's
/// question, then how far the mount has to go, each in the same place.
/// Sideways it also says when the mount is there.
class PhoneSkyPick extends ConsumerStatefulWidget {
  const PhoneSkyPick({
    super.key,
    required this.selection,
    required this.onImage,
    this.onFrame,
  });

  final PlanetariumSelection selection;
  final VoidCallback onImage;

  /// Opens Preview from "there"; null: no such button.
  final VoidCallback? onFrame;

  @override
  ConsumerState<PhoneSkyPick> createState() => _PhoneSkyPickState();
}

class _PhoneSkyPickState extends ConsumerState<PhoneSkyPick> {
  PlanetariumSelection get selection => widget.selection;
  VoidCallback get onImage => widget.onImage;

  /// The Go to under way, and the farthest that the mount was from its end.
  SkyGoTo? _going;
  double _most = 0;

  /// The object that a Go to from this card has brought the mount to, until
  /// the mount is known to be elsewhere.
  String? _there;

  /// The mount is there within this many degrees.
  static const _near = 0.25;

  void _follow(SkyGoTo? was, SkyGoTo? now) {
    if (now?.phase == SkyGoToPhase.going) {
      if (now!.name != _going?.name) _most = 0;
      _going = now;
      _there = null;
      return;
    }
    // It ends the same way when it was stopped: only the mount's own place
    // tells the two apart.
    final done = _going;
    _going = null;
    if (now != null || done == null) return;
    final left = skyGoToDegrees(ref.read(mountProvider).value, done);
    if (left != null && left < _near) setState(() => _there = done.name);
  }

  @override
  void didUpdateWidget(PhoneSkyPick old) {
    super.didUpdateWidget(old);
    if (old.selection.name != selection.name) _there = null;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    ref.listen<SkyGoTo?>(skyGoToProvider, _follow);
    final sideways = phoneIsSideways(context);
    // Sideways the buttons are as high as its rows.
    ButtonStyle low(ButtonStyle style) => sideways
        ? style.copyWith(
            minimumSize: const WidgetStatePropertyAll(Size(44, 44)),
          )
        : style;
    final asked = ref.watch(skyGoToProvider);
    final goTo = asked?.name == selection.name ? asked : null;
    final notifier = ref.read(skyGoToProvider.notifier);
    final mount = ref.watch(mountProvider).value;
    final off = skyGoToDegrees(
      mount,
      SkyGoTo(
        name: selection.name,
        raHours: selection.raHours,
        decDeg: selection.decDeg,
        phase: SkyGoToPhase.going,
      ),
    );
    // Something else moved it: the object is one to go to again.
    if (off != null && off >= _near) _there = null;
    void close() {
      if (goTo?.phase == SkyGoToPhase.asking) return notifier.cancel();
      ref.read(planetariumSelectionProvider.notifier).set(null);
    }

    switch (goTo?.phase) {
      case SkyGoToPhase.asking:
        final turn = skyGoToDegrees(mount, goTo!);
        final planPauses = PhoneNote(
          l10n.skyGoToPlanPauses,
          key: const Key('simple-sky-goto-plan'),
          color: AraColors.accentWarning,
        );
        return PhoneSheet(
          title: l10n.phoneMoveMount,
          onClose: close,
          child: PhoneSheetBody(
            key: const Key('simple-sky-goto-ask'),
            foot: PhoneFoot(
              children: [
                FilledButton(
                  key: const Key('simple-sky-goto-cancel'),
                  style: low(PhoneFoot.quiet),
                  onPressed: notifier.cancel,
                  child: Text(l10n.planCancel),
                ),
                FilledButton(
                  key: const Key('simple-sky-goto-move'),
                  style: low(PhoneFoot.main),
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
                  // Sideways, first: large text scrolls the rest out of sight.
                  if (goTo.planRuns && sideways) planPauses,
                  if (sideways)
                    _object(
                      turn == null
                          ? l10n.skyGoToTracksShort
                          : l10n.skyGoToTurnsShort(turn.round()),
                      AraColors.textSecondary,
                      label: selection.name,
                      size: 64,
                    )
                  else
                  _object(
                    turn == null
                        ? l10n.skyGoToTracks(selection.name)
                        : l10n.skyGoToTurns(turn.round(), selection.name),
                    AraColors.textSecondary,
                  ),
                  if (goTo.planRuns && !sideways) planPauses,
                ],
              ),
            ],
          ),
        );
      case SkyGoToPhase.going:
        final left = skyGoToDegrees(mount, goTo!);
        _going = goTo;
        if (left != null && left > _most) _most = left;
        return PhoneSheet(
          title: l10n.skyGoToGoing(selection.name),
          child: PhoneSheetBody(
            key: const Key('simple-sky-goto-going'),
            foot: FilledButton(
              key: const Key('simple-sky-goto-stop'),
              style: low(PhoneFoot.quiet).copyWith(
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
              if (sideways)
                PhoneGroup(
                  rows: [
                    if (left != null)
                      PhoneFacts(
                        columns: 2,
                        big: true,
                        facts: [
                          ('${left.round()}°', l10n.skyGoToLeftFact),
                          (
                            '${_most.round() - left.round()}°',
                            l10n.skyGoToDoneFact,
                          ),
                        ],
                      ),
                    PhoneNote(l10n.skyGoToTracksThere(selection.name)),
                  ],
                )
              else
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
        final up = sideways && !selection.belowHorizon
            ? l10n.planAltitudeUp((selection.altDeg ?? 0).round())
            : null;
        if (sideways && goTo == null && _there == selection.name) {
          return _arrived(l10n, mount, off, up, close, low);
        }
        final known = selection.designations
            .where((d) => isCatalogDesignation(d) && d != selection.name)
            .firstOrNull;
        return PhoneSheet(
          title: selection.name,
          about: sideways && known != null ? Text(known) : null,
          onClose: close,
          child: PhoneSheetBody(
            foot: PhoneFoot(
              children: [
                SimpleSkyGoToButton(style: low(PhoneFoot.quiet)),
                FilledButton(
                  key: const Key('simple-sky-image-this'),
                  style: low(PhoneFoot.main),
                  onPressed: onImage,
                  child: Text(l10n.shellImageThis),
                ),
              ],
            ),
            children: [
              PhoneGroup(
                rows: [
                  _object(
                    up == null
                        ? simpleTargetStatus(selection, l10n)
                        : l10n.bestHighest(selection.maxAltDeg.round()),
                    selection.belowHorizon
                        ? AraColors.accentBusy
                        : AraColors.textSecondary,
                    label: selection.kind.isEmpty ? null : selection.kind,
                    value: up,
                    under: up == null ? null : l10n.skyHeightNow,
                    size: sideways ? 64 : 60,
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

  /// Sideways, after the Go to: what the mount says of itself, and what to do
  /// there.
  Widget _arrived(
    AppLocalizations l10n,
    MountStatus? mount,
    double? off,
    String? up,
    VoidCallback close,
    ButtonStyle Function(ButtonStyle) low,
  ) {
    final image = FilledButton(
      key: const Key('simple-sky-image-this'),
      style: low(widget.onFrame == null ? PhoneFoot.main : PhoneFoot.quiet),
      onPressed: onImage,
      child: Text(l10n.shellImageThis),
    );
    return PhoneSheet(
      title: l10n.skyThereTitle(selection.name),
      onClose: close,
      child: PhoneSheetBody(
        key: const Key('simple-sky-goto-there'),
        foot: PhoneFoot(
          children: [
            image,
            if (widget.onFrame != null)
              FilledButton(
                key: const Key('simple-sky-take-frame'),
                style: low(PhoneFoot.main),
                onPressed: widget.onFrame,
                child: Text(l10n.previewTakeFrame),
              ),
          ],
        ),
        children: [
          PhoneGroup(
            rows: [
              _object(
                off == null
                    ? l10n.skyGoToArrived(selection.name)
                    : l10n.skyThereOff((off * 60).toStringAsFixed(1)),
                AraColors.textSecondary,
                label: mount?.tracking ?? false
                    ? l10n.skyThereTracking
                    : l10n.skyThereNotTracking,
                value: up,
                under: up == null ? null : l10n.skyHeightNow,
                size: 64,
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// The object's picture and [words] about it, under [label].
  Widget _object(
    String words,
    Color color, {
    String? label,
    String? value,
    String? under,
    double size = 60,
  }) =>
      Padding(
        padding: size > 60
            ? const EdgeInsets.fromLTRB(7, 7, 10, 7)
            : const EdgeInsets.fromLTRB(10, 10, 14, 10),
        child: Row(
          spacing: size > 60 ? 10 : AraSpace.s12,
          children: [
            SimpleTargetPicture(sel: selection, size: size, id: 'simple-sky'),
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
            if (value != null && under != null)
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    value,
                    style: kPhoneText.copyWith(fontWeight: FontWeight.w700),
                  ),
                  Text(under, style: kSimpleUnit),
                ],
              )
            else if (value != null)
              Text(
                value,
                style: kPhoneText.copyWith(fontWeight: FontWeight.w600),
              ),
          ],
        ),
      );
}
