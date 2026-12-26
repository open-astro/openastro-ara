import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../state/equipment/device_command_state.dart';
import '../../state/sequencer/sequence_list_state.dart';

/// The moves that would disturb a running plan (record 0013).
enum GearMove {
  rotate,
  syncRotator,
  changeFilter,
  changeDome,
  changeFlatPanel,
  parkMount,
  homeMount;

  /// The question and its "anyway", the same words in both looks.
  (String, String) words(AppLocalizations l10n) => switch (this) {
    rotate => (l10n.devicePlanRunningRotate, l10n.deviceRotateAnyway),
    syncRotator => (l10n.devicePlanRunningSync, l10n.deviceSyncAnyway),
    changeFilter => (
      l10n.devicePlanRunningChangeFilter,
      l10n.deviceChangeAnyway,
    ),
    changeDome => (l10n.devicePlanRunningChangeDome, l10n.deviceChangeAnyway),
    changeFlatPanel => (
      l10n.devicePlanRunningChangeFlatPanel,
      l10n.deviceChangeAnyway,
    ),
    parkMount => (l10n.devicePlanRunningParkAnyway, l10n.deviceParkAnyway),
    homeMount => (l10n.devicePlanRunningHomeAnyway, l10n.deviceHomeAnyway),
  };
}

/// Full's question, a dialog; Simple asks in the window itself. True: move
/// anyway.
Future<bool> askToMoveGear(BuildContext context, GearMove move) async {
  final (question, anyway) = move.words(context.l10n);
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      content: Text(question),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(ctx.l10n.planCancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(anyway),
        ),
      ],
    ),
  );
  return go ?? false;
}

/// Whether Full may send [move] now: yes with no plan on the rig, else the
/// user's answer. A stop never asks and never comes through here.
Future<bool> mayMoveGear(BuildContext context, GearMove move) async {
  if (!await planRunsOnRig(ProviderScope.containerOf(context, listen: false))) {
    return true;
  }
  return context.mounted && await askToMoveGear(context, move);
}

/// Full's way to put the question of a shared [command] (record 0013), called
/// in a panel's build: what [by] asked for opens the dialog, and the answer
/// goes back while the question is still [by]'s.
void listenForGearQuestion<T>(
  BuildContext context,
  WidgetRef ref,
  NotifierProvider<DeviceCommandNotifier<T, Object?>, DeviceCommand<T>> command,
  GearMove move, {
  required Object by,
}) => ref.listen(command, (prev, next) async {
  if (!next.asks(by) || (prev?.asks(by) ?? false)) return;
  final go = await askToMoveGear(context, move);
  if (!context.mounted || !ref.read(command).asks(by)) return;
  final answered = ref.read(command.notifier);
  go ? answered.confirm() : answered.cancel();
});
