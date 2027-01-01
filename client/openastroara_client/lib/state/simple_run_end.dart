import '../l10n/l10n.dart';
import '../models/sequence/sequence_summary.dart';

/// The run ended: finished, stopped or failed.
bool simpleRunOver(SequenceRunState? s) => const {
  SequenceRunState.completed,
  SequenceRunState.stopped,
  SequenceRunState.failed,
}.contains(s);

/// A run that gave up before its first step, because the run before it did not
/// let go of the rig in time (`rig_not_free`, #1185): its plan did not begin.
bool simpleRunNeverBegan(SequenceRunStateInfo? info) =>
    info?.state == SequenceRunState.failed &&
    info?.reasonCode == 'rig_not_free';

/// The list of this run is over. One that never began is not: it stays ready.
bool simpleListOver(SequenceRunStateInfo? info) =>
    simpleRunOver(info?.state) && !simpleRunNeverBegan(info);

/// A finished run in which a step failed (`instruction_failed`) or that
/// stopped on an error (`run_failed`): the daemon's reason text says why.
bool simpleRunHadErrors(String? reasonCode) =>
    reasonCode == 'instruction_failed' || reasonCode == 'run_failed';

/// A run that is over and did not end cleanly: a step failed, or the run
/// itself failed. Plan's squares and Monitor's top line say so until the
/// next run.
bool simpleRunEndedWithErrors(SequenceRunStateInfo? info) =>
    info != null &&
    !(info.state?.isActive ?? false) &&
    (info.state == SequenceRunState.failed ||
        simpleRunHadErrors(info.reasonCode));

/// The short line for a run that [simpleRunEndedWithErrors].
String simpleRunErrorWords(AppLocalizations l, SequenceRunStateInfo? info) =>
    simpleRunNeverBegan(info) ? l.planNeverBegan : l.planSomeStepsFailed;
