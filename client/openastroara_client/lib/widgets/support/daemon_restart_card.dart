import 'package:material_ui/material_ui.dart';
import '../../util/friendly_error.dart';
import '../../l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/server_maintenance_api.dart';
import '../../state/support/pending_restart_state.dart';
import '../../theme/ara_colors.dart';

/// §33/§34 — restart the daemon from the app. Without this, recovering a wedged
/// server means finding a laptop and an SSH session, in the dark, at the rig.
///
/// Two verbs, deliberately distinct: **Restart now** interrupts whatever is
/// running (confirmed first), **Restart when idle** waits for the daemon to be
/// doing nothing, so it is safe to press mid-evening. While one waits, the card
/// says so and offers Cancel, whichever device asked for it (#1951).
class DaemonRestartCard extends ConsumerStatefulWidget {
  const DaemonRestartCard({super.key});

  @override
  ConsumerState<DaemonRestartCard> createState() => _DaemonRestartCardState();
}

class _DaemonRestartCardState extends ConsumerState<DaemonRestartCard> {
  bool _busy = false;

  /// Sends [action] and shows the message it returns, if any; a failure reads
  /// "Couldn't [what]".
  Future<void> _run(String what, Future<String?> Function() action) async {
    setState(() => _busy = true);
    String? message;
    try {
      message = await action();
    } on Exception catch (e) {
      if (mounted) message = friendlyError(context.l10n, e, action: what);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
    if (mounted && message != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _restartNow() async {
    final l10n = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.serverRestartNowTitle),
        content: Text(l10n.serverRestartNowBody),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(l10n.deviceCancel)),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AraColors.accentBusy),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.serverRestartNowConfirm),
          ),
        ],
      ),
    );
    if (!(confirmed ?? false) || !mounted) return;
    final api = ref.read(serverMaintenanceApiProvider);
    if (api == null) return;
    await _run(l10n.actionRestartRig, () async {
      await api.restart();
      return l10n.serverRestartRequested;
    });
  }

  Future<void> _restartOnIdle() {
    final l10n = context.l10n;
    return _run(l10n.actionRestartRig, () async {
      final waits =
          await ref.read(pendingRestartProvider.notifier).restartOnIdle();
      return waits ? l10n.serverRestartQueued : l10n.serverRestartRequested;
    });
  }

  /// The card itself shows that it worked.
  Future<void> _cancel() => _run(context.l10n.actionCancelRestart, () async {
    await ref.read(pendingRestartProvider.notifier).cancel();
    return null;
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final ready = ref.watch(serverMaintenanceApiProvider) != null && !_busy;
    final pending = ref.watch(pendingRestartProvider);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      // The buttons go under the words where they don't fit beside them.
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              const Icon(
                Icons.restart_alt,
                size: 18,
                color: AraColors.textSecondary,
              ),
              Flexible(
                child: Text(
                  l10n.serverRestartHeading,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              // Until the rig has answered, and when it can't, both buttons
              // work: the answer to Restart when idle says whether it waits.
              if (pending.value ?? false)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 8,
                  children: [
                    Flexible(child: Text(l10n.serverRestartWaits)),
                    OutlinedButton(
                      onPressed: ready ? _cancel : null,
                      child: Text(l10n.deviceCancel),
                    ),
                  ],
                )
              else
                OutlinedButton(
                  onPressed: ready ? _restartOnIdle : null,
                  child: Text(l10n.serverRestartWhenIdle),
                ),
              OutlinedButton(
                onPressed: ready ? _restartNow : null,
                child: Text(l10n.serverRestartNow),
              ),
            ],
          ),
          if (pending.error case final error?)
            Text(
              friendlyError(
                l10n,
                error,
                action: l10n.actionReadPendingRestart,
              ),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: AraColors.textSecondary,
              ),
            ),
        ],
      ),
    );
  }
}
