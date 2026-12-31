import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import '../services/ws_event_stream.dart';
import '../state/alarm/local_emergency_stop_state.dart';
import '../state/simple_messages_state.dart';
import '../state/simple_mode_state.dart';
import '../state/ws/connection_policy_state.dart';
import '../state/ws/ws_providers.dart';
import 'own_dialog.dart';

/// §27 single-client policy surfacing. Wraps the app shell's body and shows
/// the two daemon-initiated moments that need an answer, as a dialog in
/// Standard Mode and as a message in Simple Mode:
///
///  1. `connection.request` — another client asked to connect while THIS client
///     holds the control slot → "X wants to connect. [Allow] [Keep me
///     connected]" ([takeoverRequestProvider]). Unanswered, the daemon times the
///     request out at 30 s, so it goes just before that.
///  2. WS close 4004 — the takeover happened (this client lost the slot) →
///     "Session transferred" with an explicit Reconnect action
///     (reconnecting silently would fight the new holder for the slot).
///
/// Both are kept in providers: the shell of the other look shows what is open.
class ConnectionPolicyListener extends ConsumerStatefulWidget {
  final Widget child;

  const ConnectionPolicyListener({super.key, required this.child});

  @override
  ConsumerState<ConnectionPolicyListener> createState() =>
      _ConnectionPolicyListenerState();
}

class _ConnectionPolicyListenerState
    extends ConsumerState<ConnectionPolicyListener> {
  late final SimpleMessagesNotifier _messages;

  final _takeoverDialog = OwnDialog();
  final _transferredDialog = OwnDialog();
  int? _takeoverPill;
  int? _transferredPill;

  /// What shows now.
  WsConnectionRequest? _request;
  var _transferred = false;

  @override
  void initState() {
    super.initState();
    _messages = ref.read(simpleMessagesProvider.notifier);
    ref.listenManual(wsTakeoverRequestsProvider, (_, next) {
      if (next.asData?.value case final request?) {
        ref.read(takeoverRequestProvider.notifier).ask(request);
      }
    });
    ref.listenManual(wsConnectionStateProvider, (previous, next) {
      final became = next.asData?.value;
      if (became == null || became == previous?.asData?.value) return;
      final transferred = became == WsConnectionState.takenOver;
      ref.read(sessionTransferredProvider.notifier).set(transferred);
      // Nobody asks this device any more.
      if (transferred) {
        ref
            .read(takeoverRequestProvider.notifier)
            .putAway(ref.read(takeoverRequestProvider));
      }
    });
    ref.listenManual(takeoverRequestProvider, (_, _) => _soon());
    ref.listenManual(sessionTransferredProvider, (_, _) => _soon());
    // Still open from the other look.
    _afterFrame();
  }

  void _afterFrame() {
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (mounted) _show();
      })
      ..ensureVisualUpdate();
  }

  /// Now, or a frame late while the tree builds.
  void _soon() =>
      SchedulerBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks
      ? _afterFrame()
      : _show();

  void _show() {
    final request = ref.read(takeoverRequestProvider);
    if (request != _request) {
      _closeTakeover();
      _request = request;
      if (request != null) unawaited(_askTakeover(request));
    }
    final transferred = ref.read(sessionTransferredProvider);
    if (transferred != _transferred) {
      _closeTransferred();
      _transferred = transferred;
      if (transferred) unawaited(_askTransferred());
    }
  }

  void _closeTakeover() {
    _takeoverDialog.close();
    if (_takeoverPill case final id?) _messages.dismiss(id);
    _takeoverPill = null;
  }

  void _closeTransferred() {
    _transferredDialog.close();
    if (_transferredPill case final id?) _messages.dismiss(id);
    _transferredPill = null;
  }

  @override
  void dispose() {
    // It stays open for the other look.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _closeTakeover();
      _closeTransferred();
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;

  Future<void> _askTakeover(WsConnectionRequest request) async {
    final requests = ref.read(takeoverRequestProvider.notifier);
    final l10n = context.l10n;
    if (ref.read(simpleModeActiveProvider)) {
      _takeoverPill = _messages.show(
        SimpleMessageKind.question,
        l10n.takeoverWants(request.from),
        detail: l10n.takeoverDetail,
        // Withdrawn after a while: it cannot wait to be opened.
        urgent: true,
        actions: [
          SimpleMessageAction(
            l10n.takeoverKeep,
            () => requests.answer(request, allow: false),
          ),
          SimpleMessageAction(
            l10n.takeoverAllow,
            () => requests.answer(request, allow: true),
          ),
        ],
      );
      return;
    }
    await ref.read(emergencyStopHeldProvider.notifier).released();
    if (!mounted || ref.read(takeoverRequestProvider) != request) return;
    await _takeoverDialog.show(
      context,
      builder: (_) => _TakeoverRequestDialog(
        from: request.from,
        onAnswer: (allow) => requests.answer(request, allow: allow),
      ),
    );
    // A tap beside it must NOT silently allow or reject: it closes the window
    // and the daemon's own 30 s timeout answers "unresponsive".
    if (mounted) requests.putAway(request);
  }

  Future<void> _askTransferred() async {
    final transferred = ref.read(sessionTransferredProvider.notifier);
    // Explicit user action: re-claim the slot. The other client gets the Allow /
    // Keep-me-connected question in turn.
    void reconnect() {
      final link = ref.read(wsEventStreamProvider);
      transferred.set(false);
      link?.connect();
    }

    final l10n = context.l10n;
    if (ref.read(simpleModeActiveProvider)) {
      _transferredPill = _messages.show(
        SimpleMessageKind.question,
        l10n.sessionTransferredTitle,
        detail: l10n.sessionTransferredDetail,
        actions: [
          SimpleMessageAction(l10n.shellOk, () => transferred.set(false)),
          SimpleMessageAction(l10n.shellReconnect, reconnect),
        ],
      );
      return;
    }
    await ref.read(emergencyStopHeldProvider.notifier).released();
    if (!mounted || !ref.read(sessionTransferredProvider)) return;
    await _transferredDialog.show(
      context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.sessionTransferredTitle),
        content: Text(context.l10n.sessionTransferredDetail),
        actions: [
          TextButton(
            onPressed: () => transferred.set(false),
            child: Text(context.l10n.shellOk),
          ),
          FilledButton(
            onPressed: reconnect,
            child: Text(context.l10n.shellReconnect),
          ),
        ],
      ),
    );
    if (mounted) transferred.set(false);
  }
}

/// The holder-side §27.1 modal. Its time limit is the request's own
/// ([TakeoverRequestNotifier.limit]).
class _TakeoverRequestDialog extends StatelessWidget {
  final String from;
  final void Function(bool allow) onAnswer;

  const _TakeoverRequestDialog({required this.from, required this.onAnswer});

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.l10n.takeoverWants(from)),
    content: Text(context.l10n.takeoverDetail),
    actions: [
      TextButton(
        onPressed: () => onAnswer(false),
        child: Text(context.l10n.takeoverKeep),
      ),
      FilledButton(
        onPressed: () => onAnswer(true),
        child: Text(context.l10n.takeoverAllow),
      ),
    ],
  );
}
