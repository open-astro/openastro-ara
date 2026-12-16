import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/widgets/sequencer/sequencer_toolbar.dart';

void main() {
  test('the status line says a run with a failed step completed with errors, and why', () {
    // 2026-12-03: a refused go-to skipped the only target and the toolbar
    // read a clean "Completed" once the run sheet was closed.
    const why = 'A step failed in M51: Mount position unverified. Press Home.';
    const failed = SequenceRunStateInfo(
      sequenceId: 'seq-1',
      runId: 'r1',
      state: SequenceRunState.completed,
      instructionsTotal: 4,
      instructionsCompleted: 4,
      reasonCode: 'instruction_failed',
      reasonText: why,
    );
    expect(sequencerStatusLine(true, 'seq-1', 'M51 night', failed), (
      'M51 night — Completed with errors — 4/4 instructions: $why',
      true,
    ));
    const clean = SequenceRunStateInfo(
      sequenceId: 'seq-1',
      runId: 'r2',
      state: SequenceRunState.completed,
      instructionsTotal: 4,
      instructionsCompleted: 4,
    );
    expect(sequencerStatusLine(true, 'seq-1', 'M51 night', clean), (
      'M51 night — Completed — 4/4 instructions',
      false,
    ));
  });
}
