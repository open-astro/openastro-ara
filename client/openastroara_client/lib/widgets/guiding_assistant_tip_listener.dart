import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../models/guiding_assistant.dart';
import '../state/guider/guiding_assistant_state.dart';
import '../state/polar_align/polar_align_state.dart';
import '../state/simple_messages_state.dart';
import '../state/ws/ws_providers.dart';

/// A Guiding Assistant tip in the user's language. The polar alignment tip gives
/// the error of [status], and with [alignArcmin] (Polar Align's own last check)
/// says so when guiding measured over twice as much (#2519). Pure — unit-tested.
String guidingAssistantTipText(
  AppLocalizations l10n,
  GuidingAssistantTip tip, {
  GuidingAssistantStatus? status,
  double? alignArcmin,
}) => switch (tip) {
  GuidingAssistantTip.focusGuideCamera => l10n.guideTipFocusGuideCamera,
  GuidingAssistantTip.brighterStar => l10n.guideTipBrighterStar,
  GuidingAssistantTip.polarAlign => _polarTip(l10n, status, alignArcmin),
  GuidingAssistantTip.recalibrate => l10n.guideTipRecalibrate,
  GuidingAssistantTip.binGuideCamera => l10n.guideTipBinGuideCamera,
};

String _polarTip(AppLocalizations l10n, GuidingAssistantStatus? status, double? alignArcmin) {
  final error = status?.polarAlignErrorArcmin?.abs();
  if (error == null) return l10n.guideTipPolarAlign;
  String arcmin(double v) => '${l10n.decimal(v, 1)}′';
  final measured = status!.polarAlignErrorIsLowerBound == true
      ? l10n.guideTipPolarAtLeast(arcmin(error))
      : l10n.guideTipPolarAbout(arcmin(error));
  return alignArcmin != null && error > 2 * alignArcmin.abs()
      ? l10n.guideTipPolarAlignMuchMore(measured, arcmin(alignArcmin.abs()))
      : l10n.guideTipPolarAlignMeasured(measured);
}

/// How long the full UI's tip stays: as long as a Simple Mode result pill.
const kGuidingAssistantTipLife = kSimpleResultLife;

/// The Guiding Assistant's advice Ara cannot apply (focus the guide scope,
/// polar align, recalibrate…), told once per run whatever is showing: a pill
/// in Simple Mode, a snackbar in the full UI. A tip, not an alert: nothing
/// pauses. Driven by the guider's `guiding_assistant_done` event, so a run
/// that finished before the app opened says nothing here (its tips stay on the
/// assistant's own row and dialog).
class GuidingAssistantTipListener extends ConsumerStatefulWidget {
  const GuidingAssistantTipListener({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<GuidingAssistantTipListener> createState() =>
      _GuidingAssistantTipListenerState();
}

class _GuidingAssistantTipListenerState
    extends ConsumerState<GuidingAssistantTipListener> {
  @override
  void initState() {
    super.initState();
    ref.listenManual(wsEventsProvider, (_, next) {
      final event = next.asData?.value;
      if (event == null || event.type != 'guider.event') return;
      final p = event.payload;
      if (p['kind'] != 'guiding_assistant_done' || p['state'] != 'done') return;
      unawaited(_tell());
    });
  }

  Future<void> _tell() async {
    final api = ref.read(guidingAssistantApiProvider);
    if (api == null) return;
    // Captured before the await: the context may be gone by the answer.
    final notify = userNotifier(context, origin: SimpleStatusOrigin.guide);
    final l10n = context.l10n;
    final GuidingAssistantStatus status;
    try {
      status = await api.getStatus();
    } catch (_) {
      // The tips stay on the assistant's row and dialog.
      return;
    }
    if (!mounted || !status.isDone) return;
    final tips = status.recommendations?.tips ?? const <GuidingAssistantTip>[];
    if (tips.isEmpty) return;
    final align = tips.contains(GuidingAssistantTip.polarAlign) ? await _lastPolarCheck() : null;
    if (!mounted) return;
    // One notice for the run, however many tips: a queue of snackbars would
    // take a minute to get through.
    notify(
      [
        for (final tip in tips)
          guidingAssistantTipText(
            l10n,
            tip,
            status: status,
            alignArcmin: align,
          ),
      ].join(' '),
      snackBarDuration: kGuidingAssistantTipLife,
    );
  }

  /// Held open until it is known: nothing else may be reading it.
  Future<double?> _lastPolarCheck() async {
    final held = ref.listenManual(lastPolarCheckProvider.future, (_, _) {});
    try {
      return await held.read();
    } finally {
      held.close();
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
