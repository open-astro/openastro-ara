import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/plate_solve_result.dart';
import '../../services/plate_solve_api.dart';
import '../../state/imaging/last_frame_state.dart';
import '../../state/imaging/solve_state.dart';
import '../../state/saved_server_state.dart';
import '../../theme/ara_colors.dart';
import '../../util/coord_format.dart';
import '../../util/friendly_error.dart';
import '../../l10n/l10n.dart';
import '../adaptive_controls.dart';

/// §18.I — plate-solve the last captured frame and show its astrometric
/// solution (RA / Dec / rotation / scale). Sits under the frame viewer on the
/// Imaging tab; the Solve button is enabled once a frame has been captured.
class SolvePanel extends ConsumerWidget {
  const SolvePanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final frameId = ref.watch(lastCapturedFrameIdProvider);
    final result = ref.watch(solveResultProvider);
    final solving = result.isLoading;
    final canSolve = frameId != null && !solving;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: const BoxDecoration(
        color: AraColors.bgPanel,
        border: Border(top: BorderSide(color: AraColors.border)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          FilledButton.icon(
            onPressed: canSolve ? () => _solve(context, ref, frameId) : null,
            icon: solving
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: AdaptiveProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.my_location, size: 16),
            label: Text(solving ? context.l10n.solveFrameSolving : context.l10n.solveFrameButton),
          ),
          const SizedBox(width: 12),
          Expanded(child: _resultText(context, result, frameId != null)),
        ],
      ),
    );
  }

  Future<void> _solve(
      BuildContext context, WidgetRef ref, String frameId) async {
    final server = ref.read(activeServerProvider);
    if (server == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.captureNoServer)),
      );
      return;
    }
    await ref.read(solveResultProvider.notifier).solve(server, frameId);
  }

  Widget _resultText(
      BuildContext context, AsyncValue<PlateSolveResult?> result, bool hasFrame) {
    final mono = Theme.of(context)
        .textTheme
        .bodySmall
        ?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);

    return result.when(
      loading: () => Text(context.l10n.solvePanelSolving, style: mono),
      error: (e, _) => Text(
        e is PlateSolveException ? e.message : friendlyError(context.l10n, e, action: context.l10n.actionSolveFrame),
        style: mono?.copyWith(color: AraColors.accentError),
      ),
      data: (r) {
        if (r == null) {
          return Text(
            hasFrame ? context.l10n.solvePanelReady
                : context.l10n.solvePanelNoFrame,
            style: mono?.copyWith(color: AraColors.textSecondary),
          );
        }
        if (!r.success) {
          return Text(
            context.l10n.solvePanelNoSolution,
            style: mono?.copyWith(color: AraColors.accentBusy),
          );
        }
        return Text(
          context.l10n.solvePanelResult(
            r.ra == null ? '—' : formatRaHms(r.ra!),
            r.dec == null ? '—' : formatDecDms(r.dec!),
            _deg(context.l10n, r.orientation),
            _scale(context.l10n, r.pixelScale),
          ),
          style: mono,
        );
      },
    );
  }

  static String _deg(AppLocalizations l10n, double? d) => d == null ? '—' : '${l10n.decimal(d, 1)}°';
  static String _scale(AppLocalizations l10n, double? s) =>
      s == null ? '—' : '${l10n.decimal(s, 2)}"/px';
}
