import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../models/plate_solve_result.dart';
import '../../services/plate_solve_api.dart' show PlateSolveException;
import '../../state/imaging/last_frame_state.dart';
import '../../state/imaging/solve_state.dart';
import '../../state/saved_server_state.dart';
import '../../state/sequencer/sequence_list_state.dart'
    show sequenceRunStateProvider;
import '../../state/simple_run_state.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../util/coord_format.dart';
import '../../util/dedupe_catalog.dart' show separationArcmin;
import '../../util/friendly_error.dart';
import '../../widgets/adaptive_controls.dart';
import 'phone_pick.dart';
import 'phone_sheet.dart';
import 'simple_mount_controls.dart' show simpleSeparation;
import 'simple_preview_panel.dart' show SimpleFactTiles;
import 'simple_shell.dart' show simpleFrost;

/// What Solve frame shows for the frame on screen: nothing yet, the solve on
/// its way, a figure set, or why not. Only a result for the frame shown
/// counts: the next frame starts again from nothing.
enum _SolveShows { idle, solving, solved, noSolution, failed, noFrame }

/// The queued target the solve is measured against: the one the run is on,
/// else the first.
SimpleTarget? _planTarget(WidgetRef ref) {
  final targets = ref
      .watch(simpleRunProvider.select((r) => r.targets))
      .where((t) => !t.calibration);
  final block = ref.watch(
    sequenceRunStateProvider.select((s) => s.value?.currentBlockName),
  );
  return targets.where((t) => t.name == block).firstOrNull ??
      targets.firstOrNull;
}

/// Plate-solve the frame on screen, beside its numbers (Info): the same rig
/// call as the full UI's Solve frame ([solveResultProvider]), on the frame
/// shown, not a new one. No Sync and no move here: the mount window has them.
/// On a desktop the tiles and the button sit in a row with the result above;
/// on a phone all of it is one card ([phone]).
class SimpleSolvePanel extends ConsumerStatefulWidget {
  const SimpleSolvePanel({
    super.key,
    required this.facts,
    this.phone = false,
    this.onClose,
  });

  /// The frame's numbers (HFR, stars, exposure…), as Info's tiles show them.
  final List<(String, String)> facts;
  final bool phone;

  /// Given on a phone held upright: the numbers are a sheet above the deck,
  /// closed by this.
  final VoidCallback? onClose;

  @override
  ConsumerState<SimpleSolvePanel> createState() => _SimpleSolvePanelState();
}

class _SimpleSolvePanelState extends ConsumerState<SimpleSolvePanel> {
  /// Solve frame was pressed with no frame to solve.
  bool _askedWithoutFrame = false;

  Future<void> _solve() async {
    final id = ref.read(lastCapturedFrameIdProvider);
    final server = ref.read(activeServerProvider);
    if (id == null || server == null) {
      setState(() => _askedWithoutFrame = true);
      return;
    }
    setState(() => _askedWithoutFrame = false);
    await ref.read(solveResultProvider.notifier).solve(server, id);
  }

  @override
  Widget build(BuildContext context) {
    final id = ref.watch(lastCapturedFrameIdProvider);
    final result = ref.watch(solveResultProvider);
    final solver = ref.read(solveResultProvider.notifier);
    final mine = id != null && solver.frameId == id;
    final shows = switch (result) {
      _ when id == null && _askedWithoutFrame => _SolveShows.noFrame,
      _ when !mine => _SolveShows.idle,
      AsyncLoading() => _SolveShows.solving,
      AsyncError() => _SolveShows.failed,
      AsyncData(value: final r?) when r.success => _SolveShows.solved,
      AsyncData(value: _?) => _SolveShows.noSolution,
      _ => _SolveShows.idle,
    };
    final l10n = context.l10n;
    final solving = shows == _SolveShows.solving;
    final again =
        shows == _SolveShows.solved ||
        shows == _SolveShows.noSolution ||
        shows == _SolveShows.failed;
    final label = solving
        ? l10n.solveFrameSolving
        : again
        ? l10n.solveFrameAgain
        : l10n.solveFrameButton;
    final outcome = shows == _SolveShows.idle
        ? null
        : _Outcome(
            shows: shows,
            result: result,
            took: solver.took,
            target: _planTarget(ref),
          );
    if (widget.onClose case final close?) {
      final sideways = phoneIsSideways(context);
      return PhoneSheet(
        key: const Key('simple-solve-panel'),
        title: phoneWords(l10n.solveFrameLastFrame),
        // Sideways the figures need the height.
        about: sideways && shows == _SolveShows.solved
            ? _solvedLine(l10n, solver.took)
            : null,
        onClose: close,
        child: PhoneSheetBody(
          foot: FilledButton.icon(
            key: const Key('simple-solve-frame'),
            style: sideways ? phoneFootButton() : PhoneFoot.main,
            onPressed: solving ? null : _solve,
            icon: sideways && !solving ? null : _icon(solving),
            label: Text(label),
          ),
          children: [
            // Sideways above the numbers: under them it would be out of sight.
            if (outcome != null && sideways)
              PhoneGroup(
                rows: [
                  shows == _SolveShows.solved
                      ? outcome
                      : PhoneCell(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          child: outcome,
                        ),
                ],
              ),
            PhoneGroup(
              rows: [
                PhoneFacts(
                  facts: [for (final f in widget.facts) (f.$2, f.$1)],
                ),
              ],
            ),
            if (outcome != null && !sideways)
              PhoneGroup(
                rows: [
                  PhoneCell(
                    padding: const EdgeInsets.all(14),
                    child: outcome,
                  ),
                ],
              ),
          ],
        ),
      );
    }
    if (widget.phone) {
      return Container(
        key: const Key('simple-solve-panel'),
        // Clear of the status strip above, whatever the text size.
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.5,
        ),
        padding: const EdgeInsets.all(AraSpace.s12),
        decoration: BoxDecoration(
          color: AraColors.overlayScrim,
          border: Border.all(color: AraColors.border),
          borderRadius: BorderRadius.circular(AraRadius.simplePanel),
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AraSpace.s8,
            children: [
              Text(l10n.solveFrameLastFrame, style: AraText.caption),
              SimpleFactTiles(facts: widget.facts, expand: true),
              if (outcome != null) ...[
                const Divider(height: 1, color: AraColors.border),
                outcome,
              ],
              FilledButton.icon(
                key: const Key('simple-solve-frame'),
                onPressed: solving ? null : _solve,
                icon: _icon(solving),
                label: Text(label),
              ),
            ],
          ),
        ),
      );
    }
    return Column(
      key: const Key('simple-solve-panel'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: AraSpace.s8,
      children: [
        if (outcome != null)
          simpleFrost(
            Container(
              width: 520,
              padding: const EdgeInsets.all(AraSpace.s16),
              color: AraColors.overlayScrim,
              foregroundDecoration: BoxDecoration(
                border: Border.all(color: AraColors.border),
                borderRadius: BorderRadius.circular(AraRadius.simplePanel),
              ),
              child: outcome,
            ),
          ),
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: AraSpace.s8,
          children: [
            SimpleFactTiles(facts: widget.facts),
            SizedBox(
              height: 56,
              child: FilledButton.icon(
                key: const Key('simple-solve-frame'),
                onPressed: solving ? null : _solve,
                icon: _icon(solving),
                label: Text(label),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _solvedLine(AppLocalizations l10n, Duration? took) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: AraSpace.s4,
    children: [
      const Icon(
        Icons.check_circle,
        size: 16,
        color: AraColors.accentConnected,
      ),
      Flexible(child: Text(_solvedWords(l10n, took))),
    ],
  );

  Widget _icon(bool solving) => solving
      ? const SizedBox(
          width: 16,
          height: 16,
          child: AdaptiveProgressIndicator(strokeWidth: 2),
        )
      : const Icon(Icons.my_location, size: 18);
}

String _solvedWords(AppLocalizations l10n, Duration? took) => took == null
    ? l10n.solveFrameSolved
    : l10n.solveFrameSolvedIn((took.inMilliseconds / 1000).toStringAsFixed(1));

/// The solve's outcome in words: the figures with how long it took and how
/// far from the plan's target, or why there are none.
class _Outcome extends StatelessWidget {
  const _Outcome({
    required this.shows,
    required this.result,
    required this.took,
    required this.target,
  });

  final _SolveShows shows;
  final AsyncValue<PlateSolveResult?> result;
  final Duration? took;
  final SimpleTarget? target;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    Widget line(String text, {Color? color}) => Text(
      text,
      key: const Key('simple-solve-outcome'),
      style: kSimpleText.copyWith(color: color ?? AraColors.textSecondary),
    );
    switch (shows) {
      case _SolveShows.solving:
        return line(l10n.solveFrameSolving);
      case _SolveShows.noFrame:
        return line(l10n.solveFrameNoFrame, color: AraColors.accentBusy);
      case _SolveShows.noSolution:
        return line(l10n.solveFrameNoSolution, color: AraColors.accentBusy);
      case _SolveShows.failed:
        final e = result.error;
        return line(
          e is PlateSolveException
              ? e.message
              : friendlyError(l10n, e ?? '', action: l10n.actionSolveFrame),
          color: AraColors.errorText,
        );
      case _SolveShows.idle:
        return const SizedBox.shrink();
      case _SolveShows.solved:
        break;
    }
    final r = result.value!;
    String? from;
    if (target case final t? when r.ra != null && r.dec != null) {
      final off = separationArcmin(
        r.ra! * 15,
        r.dec!,
        t.framingRaDeg ?? t.raDeg,
        t.framingDecDeg ?? t.decDeg,
      );
      from = l10n.solveFrameFromTarget(simpleSeparation(off), t.name);
    }
    final cells = [
      (l10n.shellRa, r.ra == null ? '—' : formatRaHms(r.ra!)),
      (l10n.shellDec, r.dec == null ? '—' : formatDecDms(r.dec!)),
      (
        l10n.solveFrameAngle,
        r.orientation == null ? '—' : '${r.orientation!.toStringAsFixed(1)}°',
      ),
      (
        l10n.solveFrameScale,
        r.pixelScale == null ? '—' : '${r.pixelScale!.toStringAsFixed(2)}″/px',
      ),
    ];
    if (PhoneLook.sidewaysOf(context)) {
      return PhoneLines(
        key: const Key('simple-solve-result'),
        line: true,
        children: [
          PhoneFacts(columns: 2, facts: [for (final c in cells) (c.$2, c.$1)]),
          if (from != null)
            PhoneNote(from, key: const Key('simple-solve-from-target')),
        ],
      );
    }
    return Column(
      key: const Key('simple-solve-result'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s8,
      children: [
        Row(
          spacing: AraSpace.s8,
          children: [
            const Icon(
              Icons.check_circle,
              size: 20,
              color: AraColors.accentConnected,
            ),
            Expanded(
              child: Text(
                _solvedWords(l10n, took),
                style: kSimpleText.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        // Two by two on a narrow card, four in a row on a wide one.
        LayoutBuilder(
          builder: (context, box) {
            final perRow = box.maxWidth < 400 ? 2 : 4;
            final width = (box.maxWidth - AraSpace.s8 * (perRow - 1)) / perRow;
            return Wrap(
              spacing: AraSpace.s8,
              runSpacing: AraSpace.s8,
              children: [
                for (final (label, value) in cells)
                  Container(
                    width: width,
                    padding: const EdgeInsets.symmetric(
                      horizontal: AraSpace.s8,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: AraColors.tileFill,
                      borderRadius: BorderRadius.circular(AraRadius.container),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(label, style: AraText.caption),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            value,
                            maxLines: 1,
                            style: kSimpleText.copyWith(
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
        if (from != null)
          Text(
            from,
            key: const Key('simple-solve-from-target'),
            style: kSimpleText.copyWith(color: AraColors.textSecondary),
          ),
      ],
    );
  }
}
