import 'dart:async';

import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../models/sequence/sequence_summary.dart';
import '../../state/sequencer/sequence_list_state.dart';
import '../../theme/ara_colors.dart';

/// The Live tab's meridian flip timer, under the exposure timer. It counts to
/// two different moments, and says which: first to when imaging stops for the
/// flip (the daemon's `expected_utc`), then, with the mount standing still, to
/// when the mount moves (its meridian wait). Hidden with no run and with no
/// flip to come.
class FlipTimerBanner extends ConsumerStatefulWidget {
  const FlipTimerBanner({super.key});

  @override
  ConsumerState<FlipTimerBanner> createState() => _FlipTimerBannerState();
}

class _FlipTimerBannerState extends ConsumerState<FlipTimerBanner> {
  Timer? _tick;

  // The daemon sends the meridian wait as seconds left, so each new number is
  // pinned to this device's clock and counted down from there between reports.
  int? _waitLeft;
  DateTime? _waitEnds;

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  /// One rebuild a second while a countdown shows; no timer otherwise.
  void _syncTick(bool counting) {
    if (counting && _tick == null) {
      _tick = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else if (!counting && _tick != null) {
      _tick!.cancel();
      _tick = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final run = ref.watch(sequenceRunStateProvider).value;
    final now = clock.now();
    final state = run?.state;
    // A run being aborted, or stopped by a failed flip, is not flipping.
    final live = state == SequenceRunState.starting ||
        state == SequenceRunState.running ||
        state == SequenceRunState.paused;
    // A pause never holds back a flip that has begun (another branch of the plan
    // can pause the run meanwhile), so the count to the mount's move shows in
    // every paused state (#1589).
    final waitLeft = live || state == SequenceRunState.pausedAwaitingUser ? run?.meridianWaitLeft : null;
    if (waitLeft != _waitLeft) {
      _waitLeft = waitLeft;
      _waitEnds = waitLeft == null ? null : now.add(Duration(seconds: waitLeft));
    }

    final flip = live ? run?.meridianFlip : null;
    final due = flip?.state == 'due_at' ? flip?.expectedUtc : null;
    // A paused run flips only after Resume, so there is nothing to count to.
    final imaging = state != SequenceRunState.paused;
    String? text;
    String? step;
    var counting = false;
    if (_waitEnds case final ends?) {
      text = l10n.liveFlipMountMoves(formatFlipClock(ends.difference(now)));
      counting = true;
    } else if (flip?.state == 'flipping') {
      text = l10n.liveFlipInProgress;
      step = run?.currentInstructionDescription;
    } else if (imaging && due != null && due.isAfter(now)) {
      text = l10n.liveFlipImagingStops(formatFlipClock(due.difference(now)));
      counting = true;
    } else if (imaging && (due != null || flip?.state == 'waiting_for_exposure')) {
      // Past due with no newer report yet is the same wait: the daemon starts
      // the flip when the frame in hand ends.
      text = l10n.monitorFlipWaitsForFrame;
    }
    _syncTick(counting);
    if (text == null) return const SizedBox.shrink();

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AraColors.bgPanel.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AraColors.border),
      ),
      child: Row(
        children: [
          const Icon(Icons.swap_horiz, size: 16, color: AraColors.textSecondary),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  text,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                if (step != null && step.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      step,
                      style: const TextStyle(fontSize: 12, color: AraColors.textSecondary),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// `m:ss`, or `h:mm:ss` from an hour up. Part of a second counts as a whole
/// one, so 0:00 shows only when the time is up, and it never goes below that.
String formatFlipClock(Duration left) {
  final total = left.isNegative ? 0 : (left.inMilliseconds / 1000).ceil();
  final s = (total % 60).toString().padLeft(2, '0');
  final m = total ~/ 60;
  if (m < 60) return '$m:$s';
  return '${m ~/ 60}:${(m % 60).toString().padLeft(2, '0')}:$s';
}
