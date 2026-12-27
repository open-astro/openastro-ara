import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/plan_edit_lost_state.dart';
import '../../state/simple_live_stack_state.dart';
import '../../state/simple_plan_frame_state.dart';
import '../../state/simple_preflight_state.dart';
import '../../state/simple_messages_state.dart';
import '../../l10n/l10n.dart';
import '../../state/sequencer/sequence_list_state.dart';
import 'companion_portrait_shell.dart' show simpleSideways;
import 'simple_live_stack_row.dart';
import 'simple_plan_panel.dart';
import 'simple_screen.dart';

/// Queue: the plan's targets, the run shutter, the plan on the chip.
class SimpleQueueScreen extends SimpleScreen {
  const SimpleQueueScreen();

  @override
  SimpleModeScreen get id => SimpleModeScreen.plan;

  @override
  SimpleStatusOrigin get origin => SimpleStatusOrigin.plan;

  @override
  Widget panel(SimpleScreenHost host) => SimpleRunPanel(
    onAdd: host.onAddTarget,
    onEdit: host.onEditTarget,
    onMonitor: host.onMonitor,
  );

  /// Upright the panel says the state itself.
  @override
  Widget? phoneAbout(BuildContext context, WidgetRef ref) =>
      simpleSideways(context, ref) ? const SimplePlanAbout() : null;

  /// Sideways the running plan takes the whole row: its picture and progress
  /// beside what can be done about it.
  @override
  int phoneColumns(WidgetRef ref) =>
      ref.watch(
        sequenceRunStateProvider.select(
          (s) => s.value?.state?.isActive ?? false,
        ),
      )
      ? 2
      : 1;

  @override
  Widget overlay(SimpleScreenHost host) => SimpleRunSheet(
    editing: host.editing,
    onShowSky: host.onShowSky ?? () {},
    onPickInSky: host.onPickInSky ?? () {},
    onCreated: host.onSheetDone ?? () {},
    onSeeAll: host.onSeeAll,
    onEdit: host.onEditTarget,
  );

  /// The Live Stack's picture while it is on, chosen and has a frame; null
  /// otherwise, so the shell shows the last light.
  @override
  Widget? frame(WidgetRef ref) {
    final s = ref.watch(simpleLiveStackProvider);
    return simpleStackShown(s)
        ? Image.memory(
            s.frame!.image,
            key: const Key('simple-live-stack-frame'),
            fit: BoxFit.contain,
            gaplessPlayback: true,
            // A frame that does not decode leaves the sky, not an error box.
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          )
        : null;
  }

  @override
  Widget? frameCaption(WidgetRef ref) =>
      simpleStackShown(ref.watch(simpleLiveStackProvider))
      ? const SimpleLiveStackReadout()
      : null;

  @override
  Widget get shutter => const SimpleRunShutter();

  @override
  String? hint(BuildContext context, WidgetRef ref) =>
      simplePlanHint(context, ref);

  @override
  String caption(BuildContext context, WidgetRef ref) {
    final run = ref.watch(simpleRunProvider);
    final rows = ref.watch(simpleRunPlanProvider);
    if (!simpleSideways(context, ref)) return simpleRunChip(run, rows);
    // Sideways there are no plan squares: the chip says how far the plan is.
    return switch (simpleRunPhase(run, ref.watch(sequenceRunStateProvider).value)) {
      SimpleRunPhase.none ||
      SimpleRunPhase.ready => simpleRunChip(run, rows).replaceFirst('\n0 min', ''),
      _ => _progress(context, ref),
    };
  }

  /// "43 of 90", over two lines past what the button holds in one.
  String _progress(BuildContext context, WidgetRef ref) {
    final at = ref.watch(simpleRunAtProvider);
    final target = at.target;
    if (target == null) return context.l10n.planFrameCount(at.done);
    final words = context.l10n.planCountOf(
      at.done,
      simplePlanTotal(target.steps),
    );
    return words.length > 9 ? words.replaceFirst(' ', '\n') : words;
  }

  /// The first ⌘. / Ctrl+. asks; a second within 3 s stops (the keyboard's
  /// stand-in for Stop plan… in Plan's panel, #1911).
  @override
  void onStopShortcut(BuildContext context, WidgetRef ref) {
    final phase = simpleRunPhase(
      ref.read(simpleRunProvider),
      ref.read(sequenceRunStateProvider).value,
    );
    if (phase != SimpleRunPhase.imaging &&
        phase != SimpleRunPhase.pausing &&
        phase != SimpleRunPhase.paused) {
      return;
    }
    final mac = const {
      TargetPlatform.macOS,
      TargetPlatform.iOS,
    }.contains(Theme.of(context).platform);
    ref
        .read(_stopAskProvider.notifier)
        .press(context.l10n.shellStopAgain(mac ? '⌘.' : 'Ctrl+.'));
  }
}

/// The ⌘. question while it waits for the second press.
final _stopAskProvider = NotifierProvider<_StopAsk, int?>(_StopAsk.new);

class _StopAsk extends Notifier<int?> {
  Timer? _disarm;

  @override
  int? build() {
    ref.onDispose(() => _disarm?.cancel());
    return null;
  }

  void press(String question) {
    final messages = ref.read(simpleMessagesProvider.notifier);
    _disarm?.cancel();
    if (state case final asked?) {
      messages.dismiss(asked);
      state = null;
      ref.read(simpleRunProvider.notifier).stop();
      return;
    }
    state = messages.show(
      SimpleMessageKind.question,
      question,
      urgent: true,
    );
    _disarm = Timer(const Duration(seconds: 3), () {
      if (state case final asked?) messages.dismiss(asked);
      state = null;
    });
  }
}

/// Queue's sheet, opened from the queue panel: to add a target (also over a
/// run in progress), or on the rows of the queued target named [editing]: its
/// place moves when another device changes the list (one name is one block,
/// record 0010).
typedef SimpleQueueSheet = ({bool adding, String? editing});

final simpleQueueSheetProvider =
    NotifierProvider<SimpleQueueSheetNotifier, SimpleQueueSheet>(
      SimpleQueueSheetNotifier.new,
    );

class SimpleQueueSheetNotifier extends Notifier<SimpleQueueSheet> {
  @override
  SimpleQueueSheet build() {
    ref.listen(simpleRunProvider, (was, run) {
      bool listed(String name) => run.targets.any((t) => t.name == name);
      final lost = ref.read(planEditLostProvider.notifier);
      if (ref.read(planEditLostProvider) case final gone? when listed(gone)) {
        lost.clear();
      }
      final name = state.editing;
      if (name == null || listed(name)) return;
      close();
      // An edit of ours that failed halfway says so itself.
      if (was?.busy ?? false) return;
      lost.lost(name);
    });
    return (adding: false, editing: null);
  }

  /// Add target, or edit row [edit]: its rows load into the sheet.
  void open({int? edit}) {
    final target = edit == null
        ? null
        : ref.read(simpleRunProvider).targets[edit];
    if (target != null) {
      ref.read(simpleRunPlanProvider.notifier).load(target.steps);
    }
    ref.read(planEditLostProvider.notifier).clear();
    state = (adding: true, editing: target?.name);
  }

  /// Leaving an edit drops its rows: the sheet plans the next target afresh.
  void close() {
    if (state.editing != null) ref.invalidate(simpleRunPlanProvider);
    state = (adding: false, editing: null);
  }

  /// Image this: over a run the sheet adds to its queue.
  void pick({required bool overRun}) => state = (adding: overRun, editing: null);
}
