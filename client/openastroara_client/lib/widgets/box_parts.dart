import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../services/box_api.dart';
import '../state/box_state.dart';
import '../theme/ara_colors.dart';
import '../theme/ara_metrics.dart';
import 'status_indicator.dart';

/// What the set-up of a new SBC and the update of a rig share on the screen:
/// how far it is, why it did not work, and the room they are laid out in.

/// Why it did not work, and what to do, in the app's own words, or in those of
/// the SBC where only it knows. [update]: of a rig, which has everything already,
/// and not of a new SBC.
String boxProblemWords(
  AppLocalizations l10n,
  BoxTrouble trouble, {
  bool update = false,
}) => switch (trouble.problem) {
      BoxProblem.aptRefused || BoxProblem.internal || BoxProblem.unknown
          when trouble.words != null =>
        l10n.boxProblemUnknown(trouble.words!),
      BoxProblem.startFailed when update => l10n.softwareStartFailed,
      BoxProblem.interrupted when update => l10n.softwareInterrupted,
      BoxProblem.bridgeTooOld when update => l10n.softwareTooOld,
      BoxProblem.cannotInstall when update => l10n.softwareCannot,
      BoxProblem.busy => l10n.boxProblemBusy,
      BoxProblem.tracking => l10n.boxProblemTracking,
      BoxProblem.otherUpdateRunning => l10n.boxProblemOtherUpdate,
      BoxProblem.notOnServer => l10n.boxProblemNotOnServer,
      BoxProblem.noInternet => l10n.boxProblemNoInternet,
      BoxProblem.serverUnreachable => l10n.boxProblemUnreachable,
      BoxProblem.clockWrong => l10n.boxProblemClock,
      BoxProblem.notEnoughSpace => l10n.boxProblemSpace,
      BoxProblem.aptRefused => l10n.boxProblemApt,
      // Only Tailscale's installation sends these two.
      BoxProblem.aptFailed => l10n.remoteProblemApt,
      BoxProblem.notSupported => l10n.remoteNotSupported,
      BoxProblem.startFailed => l10n.boxProblemStart,
      BoxProblem.interrupted => l10n.boxProblemInterrupted,
      BoxProblem.internal ||
      BoxProblem.unknown => l10n.boxProblemInternal,
      BoxProblem.noAnswer => l10n.boxProblemNoAnswer,
      BoxProblem.bridgeTooOld => l10n.boxProblemBridgeOld,
      BoxProblem.bridgeUpdateFailed => l10n.boxProblemBridgeUpdate,
      BoxProblem.bridgeRefused => l10n.boxProblemBridgeRefused,
      BoxProblem.cannotInstall => l10n.boxProblemCannot,
      BoxProblem.rigUnclear => l10n.boxProblemRigUnclear,
      BoxProblem.notStarted => l10n.boxProblemNotStarted,
      BoxProblem.araSilent ||
      BoxProblem.nothingMissing => l10n.boxProblemSilent,
    };

/// The sizes of the look on screen (DESIGN.md, the Two Densities Rule).
class BoxLook {
  BoxLook({required bool simple})
    : heading = simple ? kSimpleHeading : AraText.title,
      body = simple ? kSimpleText : AraText.body,
      caption = simple ? kSimpleCaption : AraText.caption,
      button = FilledButton.styleFrom(minimumSize: Size(0, simple ? 44 : 40));

  final TextStyle heading;
  final TextStyle body;
  final TextStyle caption;
  final ButtonStyle button;

  TextStyle get quiet => body.copyWith(color: AraColors.textSecondary);
}

/// What the person can do for the SBC, or has to know, with its picture.
class BoxHint extends StatelessWidget {
  const BoxHint({
    super.key,
    required this.look,
    required this.icon,
    required this.text,
  });

  final BoxLook look;
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: AraSpace.s12,
    children: [
      Icon(icon, size: 20, color: AraColors.textSecondary),
      Expanded(child: Text(text, style: look.quiet)),
    ],
  );
}

/// How it ended: icon, colour and words together.
class BoxTitle extends StatelessWidget {
  const BoxTitle({
    super.key,
    required this.look,
    this.level,
    required this.icon,
    required this.text,
  });

  final BoxLook look;

  /// Null: a state that is neither good nor bad.
  final StatusLevel? level;
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Row(
      spacing: AraSpace.s12,
      children: [
        Icon(icon, size: 24, color: level?.color ?? AraColors.textSecondary),
        Expanded(child: Text(text, style: look.heading)),
      ],
    ),
  );
}

/// How far a run is: green done, a blue ring now, grey to come. No percentage,
/// because the SBC gives none.
class BoxSteps extends StatelessWidget {
  const BoxSteps({super.key, required this.look, required this.setup});

  final BoxLook look;
  final BoxSetup setup;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final now = setup.updatingBridge
        ? 0
        : setup.step == null
        ? 1
        : setup.step!.index + 1;
    final steps = [
      l10n.boxStepBridge,
      l10n.boxStepCheck,
      l10n.boxStepDownload,
      setup.update ? l10n.softwareStepSave : l10n.boxStepPrepare,
      l10n.boxStepInstall,
      l10n.boxStepStart,
      l10n.boxStepVerify,
    ];
    return Column(
      spacing: AraSpace.s8,
      children: [
        for (final (i, name) in steps.indexed)
          if (i > 0 || setup.bridgeFirst)
            _Step(look: look, name: name, done: i < now, runs: i == now),
      ],
    );
  }
}

/// One column, up to 480 px wide. On a phone held sideways two halves, [left]
/// what it is and [right] what to do, so nothing needs a scroll.
class BoxHalves extends StatelessWidget {
  const BoxHalves({
    super.key,
    required this.left,
    this.right = const [],
    this.alignment = Alignment.topCenter,
  });

  final List<Widget> left;
  final List<Widget> right;

  /// Where the column stands in a room that is wider.
  final Alignment alignment;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      Widget column(List<Widget> parts) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AraSpace.s12,
        children: parts,
      );
      final beside =
          right.isNotEmpty &&
          room.maxWidth > room.maxHeight &&
          room.maxHeight < 480 &&
          room.maxWidth >= MediaQuery.textScalerOf(context).scale(560);
      return SingleChildScrollView(
        padding: const EdgeInsets.all(AraSpace.s16),
        child: Align(
          alignment: alignment,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: beside ? 840 : 480),
            child: beside
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: AraSpace.s24,
                    children: [
                      Expanded(child: column(left)),
                      Expanded(child: column(right)),
                    ],
                  )
                : column([...left, ...right]),
          ),
        ),
      );
    },
  );
}

/// One line of the list of steps: grey to come, a blue ring now, green done.
class _Step extends StatelessWidget {
  const _Step({
    required this.look,
    required this.name,
    required this.done,
    required this.runs,
  });

  final BoxLook look;
  final String name;
  final bool done;
  final bool runs;

  @override
  Widget build(BuildContext context) => Semantics(
    value: done
        ? context.l10n.boxStepDone
        : runs
        ? context.l10n.boxStepNow
        : null,
    child: MergeSemantics(
      child: Row(
        spacing: AraSpace.s12,
        children: [
          StatusDot.of(
            done
                ? StatusLevel.connected
                : runs
                ? StatusLevel.changing
                : StatusLevel.disconnected,
          ),
          Expanded(
            child: Text(
              name,
              style: runs
                  ? look.body.copyWith(fontWeight: FontWeight.w600)
                  : done
                  ? look.body
                  : look.quiet,
            ),
          ),
        ],
      ),
    ),
  );
}
