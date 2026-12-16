import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import '../state/launch_gate_state.dart';
import 'ask_before_losing_work.dart';

/// Confirm, then re-arm the session gates so the root router drops back to
/// the launchpad. Shared by the status-bar button and its overflow menu.
/// Unsaved changes are the question when there are any: the next rig or
/// profile would not have them.
Future<void> backToLaunchpad(BuildContext context, WidgetRef ref) async {
  final container = ProviderScope.containerOf(context, listen: false);
  if (hasUnsavedSequence(container) || hasUnsavedSettings(container)) {
    if (!await mayLoseUnsavedWork(context)) return;
  } else {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.l10n.launchpadAsk),
        content: Text(ctx.l10n.launchpadAskHint),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(ctx.l10n.planCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(ctx.l10n.appShellLauncherLaunchpad),
          ),
        ],
      ),
    );
    if (ok != true) return;
  }
  container.read(offlineModeProvider.notifier).exit();
  container.read(profileGatePassedProvider.notifier).reset();
  // All the way back to screen one: the server chooser, not the
  // profile box (with servers saved the router would otherwise
  // resume the flow one step in).
  container.read(serverChooserRequestedProvider.notifier).request();
}
