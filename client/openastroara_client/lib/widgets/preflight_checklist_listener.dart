import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/alarm/local_emergency_stop_state.dart';
import '../state/app_shell_state.dart';
import '../l10n/l10n.dart';
import '../models/preflight_checklist.dart';
import '../state/preflight/preflight_state.dart';
import '../state/simple_messages_state.dart';
import '../state/settings/settings_nav.dart';
import 'own_dialog.dart';
import 'preflight/preflight_checklist_card.dart';

/// §58.14 / #1138 — the bedtime card. Once per night, when a sequence is
/// running after dark and this device has not answered yet, the daemon's
/// pre-sleep checklist is read fresh and shown whatever tab is showing.
/// "All good" answers for tonight; "Adjust" answers too and opens Setup →
/// Before you sleep, where the card stays reachable with a Refresh.
class PreflightChecklistListener extends ConsumerStatefulWidget {
  final Widget child;

  /// Simple Mode: a message pill with one answer instead of the dialog, and
  /// no Adjust into the full UI (no popups, nothing links to it).
  final bool quiet;
  const PreflightChecklistListener({
    super.key,
    required this.child,
    this.quiet = false,
  });

  @override
  ConsumerState<PreflightChecklistListener> createState() =>
      _PreflightChecklistListenerState();
}

class _PreflightChecklistListenerState
    extends ConsumerState<PreflightChecklistListener> {
  bool _showing = false;

  final _dialog = OwnDialog();

  /// Simple Mode's pill, while it is not answered: one at a time.
  int? _pillUp;
  late final SimpleMessagesNotifier _messages;

  @override
  void initState() {
    super.initState();
    _messages = ref.read(simpleMessagesProvider.notifier);
    ref.listenManual(preflightPromptProvider, (_, _) => _ask());
    // Not answered yet in the other look.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (mounted) _ask();
      })
      ..ensureVisualUpdate();
  }

  void _ask() {
    if (ref.read(preflightPromptProvider).asData?.value.shouldPrompt != true) {
      return;
    }
    if (_showing || _pillUp != null) return;
    _showing = true;
    unawaited(_show());
  }

  @override
  void dispose() {
    // It stays unanswered for the other look.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _dialog.close();
      if (_pillUp case final id?) _messages.dismiss(id);
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;

  Future<void> _show() async {
    try {
      // Fresh, not cached: the user is about to go to bed on this answer.
      final checklist = await ref
          .read(preflightChecklistProvider.notifier)
          .refresh();
      // No checklist (older daemon) or the read failed: nothing to show. The
      // prompt stays armed and the next sky tick retries.
      if (checklist == null || !mounted) return;
      if (widget.quiet) {
        _pill(checklist);
        return; // answered from the pill
      }
      await ref.read(emergencyStopHeldProvider.notifier).released();
      if (!mounted) return;
      await _dialog.show(
        context,
        barrierDismissible: false,
        builder: (dialogContext) => PreflightChecklistDialog(
          checklist: checklist,
          onAllGood: () => Navigator.of(dialogContext).pop(),
          onAdjust: () {
            Navigator.of(dialogContext).pop();
            ref.read(selectedTabIndexProvider.notifier).select(kSetupTabIndex);
            ref.read(setupPreSleepRequestProvider.notifier).request();
          },
        ),
      );
      if (!mounted) return;
      // Either way out answers tonight: the card is a once-per-night surface.
      unawaited(
        ref.read(preflightPromptProvider.notifier).acknowledgeTonight(),
      );
    } catch (_) {
      // An unreachable daemon is not a bedtime card; the pane shows the error.
    } finally {
      _showing = false;
    }
  }

  /// What needs a look (or that nothing does), and the one answer.
  void _pill(PreflightChecklist checklist) {
    final l10n = context.l10n;
    final needs = [
      for (final i in checklist.items)
        if (i.status != 'ok') '${i.title}: ${i.detail}',
    ];
    final prompt = ref.read(preflightPromptProvider.notifier);
    _pillUp = _messages.show(
      SimpleMessageKind.question,
      l10n.shellBedtimeTitle,
      detail: needs.isEmpty ? l10n.shellBedtimeAllGood : needs.join('\n'),
      actions: [
        SimpleMessageAction(l10n.shellBedtimeAnswer, () {
          _pillUp = null;
          unawaited(prompt.acknowledgeTonight());
        }),
      ],
    );
  }
}
